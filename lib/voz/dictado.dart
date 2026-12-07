import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../store/note.dart';
import '../store/vault.dart';
import '../theme.dart';
import 'whisper.dart';

const _voz = MethodChannel('chispa/voz');

/// El dictado solo existe en Android (grabación y reconocedor nativos en Voz.kt).
bool get dictadoDisponible => Platform.isAndroid;

/// ¿Se abrió la app desde el widget, el tile o el atajo "Dictar"? Se consume una sola vez.
Future<bool> takeDictarLaunch() async =>
    dictadoDisponible && (await _voz.invokeMethod<bool>('takeDictar') ?? false);

/// Lo compartido a Chispa desde otra app ({audio: ruta local?, text: texto?}), o null. Se consume una sola vez.
Future<Map<Object?, Object?>?> takeShare() async => dictadoDisponible
    ? _voz.invokeMethod<Map<Object?, Object?>>('takeShare')
    : null;

/// Guarda en la Bandeja lo compartido. Audio sin transcripción (p. ej. de la Grabadora) se transcribe aquí.
Future<Note> guardarCompartido(
  Vault vault,
  Map<Object?, Object?> share, {
  VoidCallback? onTranscribed,
}) async {
  final book = await vault.inboxBook();
  final base = await vault.freeStamp(book.dir);
  final local = share['audio'] as String?;
  final text = (share['text'] as String? ?? '').trim();
  if (local == null) {
    final n = await vault.createNote(book, base: base);
    n.body = text;
    await vault.save(n);
    return n;
  }
  final audio = '$base${local.substring(local.lastIndexOf('.'))}';
  try {
    await vault.fs.importFile(local, '${book.dir}/$audio');
  } finally {
    File(local).delete().ignore();
  }
  final n = await vault.createNote(
    book,
    tipo: 'dictado',
    base: base,
    meta: {
      'audio': audio,
      'transcripcion': text.isEmpty ? 'pendiente' : 'lista',
    },
  );
  if (text.isNotEmpty) {
    n.body = text;
    await vault.save(n);
    return n;
  }
  unawaited(
    reintentar(vault, n)
        .catchError((Object e) async {
          // Formato que el decodificador no abre: el audio queda guardado y se puede reintentar.
          n.meta['transcripcion'] = 'error';
          n.meta['error'] = '$e';
          await vault.save(n);
          transcritas.add(n);
        })
        .whenComplete(() => onTranscribed?.call()),
  );
  return n;
}

/// Hoja de grabación. Devuelve la nota creada en la Bandeja, o null si se canceló.
///
/// Orden: grabar → guardar audio y nota (`transcripcion: pendiente`) → transcribir → actualizar nota.
/// Si la transcripción falla, la nota y el audio ya están a salvo.
Future<Note?> dictar(
  BuildContext context,
  Vault vault, {
  VoidCallback? onTranscribed,
}) async {
  if (!await (_voz.invokeMethod<bool>('requestMic')).then((v) => v ?? false)) {
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Chispa necesita el micrófono para dictar.'),
        ),
      );
    }
    return null;
  }
  if (!context.mounted) return null;
  final wav = await showModalBottomSheet<Map<Object?, Object?>>(
    context: context,
    isDismissible: false,
    enableDrag: false,
    backgroundColor: Ruido.negro,
    builder: (_) => const _Grabando(),
  );
  if (wav == null) return null;

  final book = await vault.inboxBook();
  final base = await vault.freeStamp(book.dir);
  final segundos = ((wav['ms'] as int? ?? 0) / 1000).round();
  final local = wav['path']! as String;
  // Se guarda comprimido (.m4a, ~240 KB/min). Si falla el codificador, el WAV original: el audio nunca se pierde.
  var src = local;
  try {
    src = await _voz.invokeMethod<String>('encode', {'path': local}) ?? local;
  } on PlatformException catch (_) {}
  final audio = '$base${src.substring(src.lastIndexOf('.'))}';
  await vault.fs.importFile(src, '${book.dir}/$audio');
  if (src != local) File(src).delete().ignore();
  final note = await vault.createNote(
    book,
    tipo: 'dictado',
    base: base,
    meta: {
      'audio': audio,
      'duracion': '$segundos',
      'transcripcion': 'pendiente',
    },
  );
  unawaited(
    transcribir(vault, note, local).whenComplete(() {
      File(local).delete().ignore();
      onTranscribed?.call();
    }),
  );
  return note;
}

/// Transcribe y guarda. Se llama sin esperar: la nota aparece en la Bandeja como "pendiente".
/// El reconocedor del dispositivo atiende una sesión a la vez (ERROR_RECOGNIZER_BUSY si no): cola.
Future<void> _cola = Future.value();

Future<void> transcribir(Vault vault, Note note, String wavPath) => _encolar(
  vault,
  note,
  () => _voz.invokeMethod<String>('transcribe', {
    'path': wavPath,
    'lang': 'es-MX',
  }),
);

/// Escritorio: whisper.cpp también se usa de a uno (cada corrida ocupa todos los núcleos).
Future<void> _encolar(
  Vault vault,
  Note note,
  Future<String?> Function() fuente, {
  bool reemplazar = false,
}) {
  final turno = _cola.then(
    (_) => _transcribir(vault, note, fuente, reemplazar: reemplazar),
  );
  _cola = turno.catchError((_) {});
  return turno;
}

Future<void> _transcribir(
  Vault vault,
  Note note,
  Future<String?> Function() fuente, {
  bool reemplazar = false,
}) async {
  try {
    final text = await fuente();
    final t = (text ?? '').trim();
    // El usuario pudo escribir mientras esperaba, o reintentar sobre una nota editada.
    note.body = reemplazar && t.isNotEmpty
        ? '$t\n'
        : Note.mergeTranscript(note.body, t);
    note.meta['transcripcion'] = t.isEmpty ? 'vacia' : 'lista';
    note.meta.remove('error');
  } on PlatformException catch (e) {
    note.meta['transcripcion'] = 'error';
    note.meta['error'] = e.message ?? e.code;
  } on ProcessException catch (e) {
    note.meta['transcripcion'] = 'error';
    note.meta['error'] = e.message.trim().split('\n').last;
  }
  await vault.save(note);
  transcritas.add(note);
}

/// Avisa a un editor abierto que su nota recibió transcripción.
final transcritas = StreamController<Note>.broadcast();

/// Vuelve a transcribir una nota desde el audio guardado en la carpeta.
/// `reemplazar`: el texto nuevo sustituye al cuerpo (p. ej. Whisper sobre un dictado de Android);
/// si no, se agrega al final sin borrar nada.
Future<void> reintentar(
  Vault vault,
  Note note, {
  bool reemplazar = false,
}) async {
  final audio = note.meta['audio'];
  if (audio == null) return;
  final dir = note.path.contains('/')
      ? note.path.substring(0, note.path.lastIndexOf('/'))
      : '';
  if (!dictadoDisponible) {
    // Escritorio: whisper.cpp lee el audio directo de la carpeta.
    final w = await Whisper.detectar();
    final local = vault.fs.localPath(dir.isEmpty ? audio : '$dir/$audio');
    if (w == null || local == null) {
      throw StateError('Falta whisper.cpp, ffmpeg o el modelo');
    }
    note.meta['transcripcion'] = 'pendiente';
    note.meta.remove('error');
    note.meta['motor'] = 'whisper';
    return _encolar(
      vault,
      note,
      () => w.transcribir(local),
      reemplazar: reemplazar,
    );
  }
  final cache = await _voz.invokeMethod<String>('cacheDir');
  final ext = audio.substring(audio.lastIndexOf('.'));
  final local = '$cache/reintento-${DateTime.now().millisecondsSinceEpoch}$ext';
  await vault.fs.exportFile(dir.isEmpty ? audio : '$dir/$audio', local);
  note.meta['transcripcion'] = 'pendiente';
  note.meta.remove('error');
  String? wav;
  try {
    wav = await _voz.invokeMethod<String>('toWav', {'path': local});
    await transcribir(vault, note, wav!);
  } finally {
    File(local).delete().ignore();
    if (wav != null && wav != local) File(wav).delete().ignore();
  }
}

class _Grabando extends StatefulWidget {
  const _Grabando();

  @override
  State<_Grabando> createState() => _GrabandoState();
}

class _GrabandoState extends State<_Grabando> {
  final _clock = Stopwatch();
  Timer? _tick;
  String? _error;

  @override
  void initState() {
    super.initState();
    _voz.invokeMethod<String>('start').then((_) {
      _clock.start();
      _tick = Timer.periodic(
        const Duration(milliseconds: 250),
        (_) => setState(() {}),
      );
    }, onError: (Object e) => setState(() => _error = '$e'));
  }

  @override
  void dispose() {
    _tick?.cancel();
    super.dispose();
  }

  Future<void> _stop() async {
    _tick?.cancel();
    final r = await _voz.invokeMethod<Map<Object?, Object?>>('stop');
    if (mounted) Navigator.pop(context, r);
  }

  Future<void> _cancel() async {
    _tick?.cancel();
    await _voz.invokeMethod('cancel');
    if (mounted) Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) {
    final s = _clock.elapsed.inSeconds;
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(24, 28, 24, 24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              _error ??
                  'grabando… ${s ~/ 60}:${(s % 60).toString().padLeft(2, '0')}',
              style: elite(
                size: 20,
                color: _error == null ? Ruido.fotocopia : Ruido.sangre,
              ),
            ),
            const SizedBox(height: 28),
            Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                TextButton(onPressed: _cancel, child: const Text('Descartar')),
                const SizedBox(width: 24),
                if (_error == null)
                  Semantics(
                    button: true,
                    label: 'Detener y guardar',
                    child: Material(
                      color: Ruido.sangre,
                      borderRadius: BorderRadius.circular(32),
                      child: InkWell(
                        borderRadius: BorderRadius.circular(32),
                        onTap: _stop,
                        child: const SizedBox(
                          width: 112,
                          height: 112,
                          child: Icon(
                            Icons.stop_rounded,
                            size: 56,
                            color: Ruido.negro,
                          ),
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
