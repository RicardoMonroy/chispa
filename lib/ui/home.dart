import 'dart:async';
import 'dart:io';

import 'package:file_picker/file_picker.dart';

import 'package:flutter/services.dart';
import 'package:flutter_markdown_plus/flutter_markdown_plus.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';

import '../store/note.dart';
import '../store/vault.dart';
import '../theme.dart';
import '../ink/ink_editor.dart';
import '../voz/audio_bar.dart';
import '../voz/dictado.dart';
import '../voz/whisper.dart';
import 'ajustes.dart';
import 'barra_md.dart';
import 'buscar.dart';
import 'cover.dart';
import 'libreta_dialogo.dart';
import 'portadas.dart';
import 'titulo.dart';

/// Escritorio (≥900 px): tres columnas, libretas · notas · editor.
/// Teléfono: portadas → lista → editor, con navegación.
class Home extends StatefulWidget {
  const Home({super.key, required this.vault, required this.onChangeFolder});
  final Vault vault;
  final VoidCallback onChangeFolder;

  @override
  State<Home> createState() => _HomeState();
}

class _HomeState extends State<Home> {
  List<Notebook> _books = [];

  /// Imagen de portada por carpeta de libreta (archivo local listo para mostrar).
  Map<String, File> _portadas = {};
  Notebook? _book;
  List<Note> _notes = [];

  /// Subcarpetas (subproyectos) de la libreta abierta.
  List<String> _subs = [];

  /// Panel de libretas en pantalla ancha. Se recuerda entre sesiones.
  _Panel _panel = _Panel.completo;
  Note? _note;
  String? _error;

  /// Android: reconocedor del sistema. Escritorio: solo si hay whisper.cpp instalado.
  bool _transcribe = dictadoDisponible;

  Vault get vault => widget.vault;

  static const _app = MethodChannel('chispa/app');

  /// Al volver a la app (o al enfocar la ventana) se relee la carpeta: el sincronizador pudo cambiarla.
  late final _vida = AppLifecycleListener(onResume: _refresh);

  /// Escritorio: el foco de la ventana no siempre avisa y montajes como rclone no notifican cambios
  /// remotos, así que mientras la app está activa se relee cada 30 s.
  Timer? _sondeo;

  @override
  void initState() {
    super.initState();
    _vida;
    SharedPreferences.getInstance().then((p) {
      final i = p.getInt('panel');
      if (i != null && mounted) {
        setState(() => _panel = _Panel.values[i.clamp(0, 2)]);
      }
    });
    if (!Platform.isAndroid) {
      _sondeo = Timer.periodic(const Duration(seconds: 30), (_) {
        if (WidgetsBinding.instance.lifecycleState ==
            AppLifecycleState.resumed) {
          _refresh(silencioso: true);
        }
      });
    }
    _loadBooks().then((_) async {
      if (await takeDictarLaunch()) _dictar();
      await _compartido();
    });
    if (!dictadoDisponible) {
      Whisper.detectar().then((w) {
        if (w != null && mounted) setState(() => _transcribe = true);
      });
    }
    if (dictadoDisponible) {
      // Widget, tile o atajo con la app ya abierta.
      _app.setMethodCallHandler((call) async {
        if (call.method == 'dictar') _dictar();
        if (call.method == 'compartir') _compartido();
      });
    }
  }

  bool _recording = false;

  /// Notas transcribiéndose ahora: un segundo toque no lanza otra corrida.
  final _enCurso = <String>{};

  /// Completo → solo portadas → oculto → completo.
  void _cyclePanel() {
    setState(() => _panel = _Panel.values[(_panel.index + 1) % 3]);
    SharedPreferences.getInstance().then(
      (p) => p.setInt('panel', _panel.index),
    );
  }

  Future<void> _retry(Note n, {bool reemplazar = false}) async {
    if (!_enCurso.add(n.path)) return;
    setState(() => n.meta['transcripcion'] = 'pendiente');
    try {
      await reintentar(vault, n, reemplazar: reemplazar);
    } catch (e) {
      n.meta['transcripcion'] = 'error';
      if (mounted) _snack('No se pudo reintentar: $e');
    } finally {
      _enCurso.remove(n.path);
    }
    if (mounted) setState(() {});
  }

  Future<void> _dictar() async {
    if (_recording || !mounted) return;
    _recording = true;
    try {
      final inbox = _books.firstWhere((b) => b.isInbox);
      final n = await dictar(
        context,
        vault,
        onTranscribed: () {
          if (mounted) setState(() {});
        },
      );
      if (n == null || !mounted) return;
      if (_book?.dir != inbox.dir) await _openBook(inbox);
      if (!mounted) return;
      setState(() {
        _notes.removeWhere((x) => x.path == n.path);
        _notes.insert(0, n);
      });
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Guardado. La transcripción llega en un momento.'),
        ),
      );
    } catch (e) {
      if (mounted) _snack('No se pudo guardar el dictado: $e');
    } finally {
      _recording = false;
    }
  }

  /// Audio o texto compartido desde otra app: va a la Bandeja.
  Future<void> _compartido() async {
    try {
      final share = await takeShare();
      if (share == null || !mounted) return;
      if (share.isEmpty) {
        _snack('Chispa solo guarda audio o texto compartido.');
        return;
      }
      final n = await guardarCompartido(
        vault,
        share,
        onTranscribed: () {
          if (mounted) setState(() {});
        },
      );
      final inbox = _books.firstWhere((b) => b.isInbox);
      if (_book?.dir != inbox.dir) await _openBook(inbox);
      if (!mounted) return;
      setState(() {
        _notes.removeWhere((x) => x.path == n.path);
        _notes.insert(0, n);
      });
      _snack(
        n.meta['transcripcion'] == 'pendiente'
            ? 'Audio guardado en la Bandeja. La transcripción llega en un momento.'
            : 'Guardado en la Bandeja',
      );
    } catch (e) {
      if (mounted) _snack('No se pudo guardar lo compartido: $e');
    }
  }

  @override
  void dispose() {
    _vida.dispose();
    _sondeo?.cancel();
    super.dispose();
  }

  /// Relee libretas y notas. La nota abierta conserva su objeto: el editor puede tener texto sin guardar.
  Future<void> _refresh({bool silencioso = false}) async {
    if (_book == null) return _loadBooks();
    try {
      final books = await vault.notebooks(previas: _books);
      final portadas = await _cargarPortadas(books);
      final b = books.firstWhere(
        (x) => x.dir == _book!.dir,
        orElse: () => books.first,
      );
      final notes = [
        for (final n in await vault.notes(b, previas: _notes))
          n.path == _note?.path ? _note! : n,
      ];
      final subs = await vault.subfolders(b);
      if (!mounted) return;
      setState(() {
        _books = books;
        _portadas = portadas;
        _book = b;
        _notes = notes;
        _subs = subs;
        if (_note != null && !notes.contains(_note)) {
          _note = notes.isEmpty ? null : notes.first;
        }
      });
    } catch (e) {
      if (mounted && !silencioso) _snack('No se pudo releer la carpeta: $e');
    }
  }

  /// Una portada que no se puede leer (p. ej. a medio sincronizar) se omite: queda el color.
  Future<Map<String, File>> _cargarPortadas(List<Notebook> books) async {
    final out = <String, File>{};
    for (final b in books) {
      try {
        final f = await vault.coverFile(b);
        if (f != null) out[b.dir] = f;
      } catch (_) {}
    }
    return out;
  }

  Future<void> _loadBooks() async {
    try {
      final books = await vault.notebooks(previas: _books);
      final portadas = await _cargarPortadas(books);
      if (!mounted) return;
      setState(() {
        _books = books;
        _portadas = portadas;
        _error = null;
      });
      if (_book == null && books.isNotEmpty) await _openBook(books.first);
    } catch (e) {
      if (mounted) setState(() => _error = '$e');
    }
  }

  Future<void> _openBook(Notebook b) async {
    final notes = await vault.notes(b);
    final subs = await vault.subfolders(b);
    setState(() {
      _book = b;
      _notes = notes;
      _subs = subs;
      _note = notes.isEmpty ? null : notes.first;
    });
  }

  Future<Note> _newNote(Notebook b, {bool mano = false, String? dir}) async {
    final n = await vault.createNote(
      b,
      tipo: mano ? 'mano' : 'texto',
      dir: dir,
    );
    if (mano) {
      // El cuerpo enlaza la vista SVG: se ve en Obsidian, GitHub o cualquier visor de markdown.
      final svg = inkFiles(n).svg;
      n.body = '![trazo](${svg.substring(svg.lastIndexOf('/') + 1)})\n';
      await vault.save(n);
    } else {
      n.body = '';
    }
    if (_book?.dir == b.dir) setState(() => _notes.insert(0, n));
    return n;
  }

  /// Pide un nombre en un diálogo. null si se canceló o quedó vacío.
  Future<String?> _pedirNombre(
    String titulo, {
    String inicial = '',
    String accion = 'Crear',
  }) async {
    final ctrl = TextEditingController(text: inicial);
    final name = await showDialog<String>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text(titulo),
        content: TextField(
          controller: ctrl,
          autofocus: true,
          decoration: const InputDecoration(labelText: 'Nombre'),
          onSubmitted: (v) => Navigator.pop(c, v),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(c),
            child: const Text('Cancelar'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(c, ctrl.text),
            child: Text(accion),
          ),
        ],
      ),
    );
    final t = name?.trim();
    return t == null || t.isEmpty ? null : t;
  }

  Future<void> _newNotebook() async {
    final name = await _pedirNombre('Nueva libreta');
    if (name == null) return;
    try {
      final b = await vault.createNotebook(name);
      await _loadBooks();
      await _openBook(_books.firstWhere((x) => x.dir == b.dir));
    } catch (e) {
      _snack('$e');
    }
  }

  Future<void> _newSubfolder() async {
    final b = _book;
    if (b == null) return;
    final name = await _pedirNombre('Nueva subcarpeta en ${b.name}');
    if (name == null) return;
    try {
      await vault.createSubfolder(b, name);
      await _openBook(b);
    } catch (e) {
      _snack('$e');
    }
  }

  Future<void> _renameSub(String dir) async {
    final name = await _pedirNombre(
      'Renombrar subcarpeta',
      inicial: p.posix.basename(dir),
      accion: 'Guardar',
    );
    if (name == null) return;
    try {
      await vault.renameSubfolder(dir, name);
    } catch (e) {
      _snack('No se pudo renombrar: $e');
      return;
    }
    if (_note != null && _note!.path.startsWith('$dir/')) _note = null;
    await _openBook(_book!);
  }

  Future<void> _trashSub(String dir) async {
    final nombre = p.posix.basename(dir);
    final n = _notes.where((x) => p.posix.dirname(x.path) == dir).length;
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text('¿Mandar "$nombre" a la papelera?'),
        content: Text(
          '${n == 1 ? 'Su nota se mueve' : 'Sus $n notas se mueven'} con ella a _papelera. No se borra nada.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(c, false),
            child: const Text('Cancelar'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(c, true),
            child: const Text('Mandar a la papelera'),
          ),
        ],
      ),
    );
    if (ok != true) return;
    try {
      await vault.trashSubfolder(dir);
    } catch (e) {
      _snack('No se pudo mover a la papelera: $e');
      return;
    }
    if (_note != null && _note!.path.startsWith('$dir/')) _note = null;
    await _openBook(_book!);
    _snack('Subcarpeta movida a _papelera');
  }

  /// Escritorio: Whisper sobre un audio ya transcrito (p. ej. por el teléfono), para mejor puntuación.
  Future<void> _whisper(Note n) async {
    final reemplazar = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('Transcribir de nuevo con Whisper'),
        content: const Text(
          'Whisper vuelve a escuchar el audio, con mejor puntuación. ¿Qué hago con el texto actual?',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(c),
            child: const Text('Cancelar'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(c, false),
            child: const Text('Agregar al final'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(c, true),
            child: const Text('Reemplazarlo'),
          ),
        ],
      ),
    );
    if (reemplazar != null) await _retry(n, reemplazar: reemplazar);
  }

  Future<void> _ajustes() => Navigator.push(
    context,
    MaterialPageRoute(
      builder: (_) =>
          AjustesPage(vault: vault, onChangeFolder: widget.onChangeFolder),
    ),
  );

  Future<void> _trash(Note n) async {
    try {
      await vault.trashNote(n);
    } catch (e) {
      _snack('No se pudo mover a la papelera: $e');
      return;
    }
    setState(() {
      _notes.remove(n);
      if (_note == n) _note = _notes.isEmpty ? null : _notes.first;
    });
    _snack('Nota movida a _papelera');
  }

  Future<void> _keep(Note copy) async {
    try {
      await vault.keepConflict(copy);
    } catch (e) {
      _snack('No se pudo resolver el conflicto: $e');
      return;
    }
    await _openBook(_book!);
    _snack('Versión conservada. La otra quedó en _papelera');
  }

  Future<void> _buscar() async {
    final r = await Navigator.push<(Notebook, Note)>(
      context,
      MaterialPageRoute(builder: (_) => BuscarPage(vault: vault)),
    );
    if (r == null || !mounted) return;
    await _openBook(
      _books.firstWhere((b) => b.dir == r.$1.dir, orElse: () => r.$1),
    );
    final n = _notes.firstWhere((x) => x.path == r.$2.path, orElse: () => r.$2);
    if (!mounted) return;
    if (MediaQuery.sizeOf(context).width >= 900) {
      setState(() => _note = n);
    } else {
      await _push(n);
      if (mounted) setState(() {});
    }
  }

  Future<void> _move(Note n) async {
    final actual = p.posix.dirname(n.path);
    // (carpeta, nombre, es subcarpeta)
    final destinos = <(String, String, bool)>[
      for (final b in _books) ...[
        if (b.dir != actual) (b.dir, b.name, false),
        for (final sub
            in b.dir == _book?.dir ? _subs : await vault.subfolders(b))
          if (sub != actual) (sub, p.posix.basename(sub), true),
      ],
    ];
    if (!mounted) return;
    if (destinos.isEmpty) {
      _snack('Crea otra libreta o subcarpeta para mover la nota');
      return;
    }
    final to = await showDialog<(String, String, bool)>(
      context: context,
      builder: (c) => SimpleDialog(
        title: const Text('Mover a'),
        children: [
          for (final d in destinos)
            SimpleDialogOption(
              onPressed: () => Navigator.pop(c, d),
              child: d.$3
                  ? Padding(
                      padding: const EdgeInsets.only(left: 20),
                      child: Row(
                        children: [
                          const Icon(Icons.subdirectory_arrow_right, size: 18),
                          const SizedBox(width: 8),
                          Expanded(child: Text(d.$2)),
                        ],
                      ),
                    )
                  : Text(d.$2.toUpperCase(), style: anton(size: 18)),
            ),
        ],
      ),
    );
    if (to == null) return;
    try {
      await vault.moveNote(n, to.$1);
    } catch (e) {
      _snack('No se pudo mover: $e');
      return;
    }
    if (_note == n) _note = null;
    await _openBook(_book!);
    _snack('Movida a ${to.$2}');
  }

  /// Nombre y color, o a la papelera. La Bandeja no se edita.
  Future<void> _editBook(Notebook b) async {
    if (b.isInbox) return;
    final r = await editarLibreta(context, b);
    if (r == null) return;
    try {
      if (r.papelera) {
        await vault.trashNotebook(b);
      } else {
        final b2 = await vault.updateNotebook(
          b,
          name: r.nombre,
          color: r.color,
        );
        if (r.imagen != null || r.quitarImagen) {
          await vault.setCover(b2, r.imagen);
        }
      }
    } catch (e) {
      _snack('No se pudo cambiar la libreta: $e');
      return;
    }
    final abierta = _book?.dir == b.dir;
    if (r.papelera && abierta) _book = null; // _loadBooks abre la Bandeja
    await _loadBooks();
    if (!r.papelera && abierta && mounted) {
      // Nombre nuevo en el título; las notas no cambian.
      setState(() => _book = _books.firstWhere((x) => x.dir == b.dir));
    }
    if (r.papelera) _snack('Libreta movida a _papelera');
  }

  void _snack(String msg) =>
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));

  @override
  Widget build(BuildContext context) {
    if (_error != null) {
      return Scaffold(
        body: Center(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text('No se pudo leer la carpeta', style: anton(size: 24)),
                const SizedBox(height: 12),
                ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 480),
                  child: const Text(
                    'Si está en Google Drive, OneDrive u otro servicio, revisa '
                    'que su aplicación esté abierta. Si ya lo está, ciérrala y '
                    'vuelve a abrirla.',
                    textAlign: TextAlign.center,
                  ),
                ),
                const SizedBox(height: 16),
                FilledButton(
                  onPressed: _loadBooks,
                  child: const Text('Reintentar'),
                ),
                const SizedBox(height: 8),
                TextButton(
                  onPressed: widget.onChangeFolder,
                  child: const Text('Elegir otra carpeta'),
                ),
                const SizedBox(height: 16),
                SelectableText(
                  _error!,
                  textAlign: TextAlign.center,
                  style: mono(size: 11, color: Ruido.toner),
                ),
              ],
            ),
          ),
        ),
      );
    }
    return LayoutBuilder(
      builder: (context, c) => c.maxWidth >= 900 ? _wide() : _narrow(),
    );
  }

  PreferredSizeWidget _appBar({bool panel = false}) => AppBar(
    leading: panel
        ? IconButton(
            tooltip: switch (_panel) {
              _Panel.completo => 'Achicar panel (Ctrl+\\)',
              _Panel.compacto => 'Ocultar panel (Ctrl+\\)',
              _Panel.oculto => 'Mostrar panel (Ctrl+\\)',
            },
            onPressed: _cyclePanel,
            icon: Icon(_panel == _Panel.oculto ? Icons.menu : Icons.menu_open),
          )
        : null,
    title: const Text('CHISPA'),
    actions: [
      IconButton(
        tooltip: 'Actualizar',
        onPressed: _refresh,
        icon: const Icon(Icons.refresh),
      ),
      IconButton(
        tooltip: 'Buscar (Ctrl+F)',
        onPressed: _buscar,
        icon: const Icon(Icons.search),
      ),
      IconButton(
        tooltip: 'Ajustes',
        onPressed: _ajustes,
        icon: const Icon(Icons.settings_outlined),
      ),
    ],
  );

  /// Nota nueva en la libreta abierta y se abre al lado.
  Future<void> _nuevaAqui({bool mano = false, String? dir}) async {
    if (_book == null) return;
    final n = await _newNote(_book!, mano: mano, dir: dir);
    if (!mounted) return;
    if (dir != null) {
      await _openBook(_book!);
    }
    setState(
      () => _note = _notes.firstWhere((x) => x.path == n.path, orElse: () => n),
    );
  }

  Widget _panelLibretas() {
    final compacto = _panel == _Panel.compacto;
    return SizedBox(
      width: compacto ? 72 : 230,
      child: Column(
        children: [
          Expanded(
            child: ListView(
              padding: EdgeInsets.all(compacto ? 8 : 12),
              children: [
                for (final b in _books)
                  _BookTile(
                    book: b,
                    imagen: _portadas[b.dir],
                    selected: b.dir == _book?.dir,
                    compacto: compacto,
                    onTap: () => _openBook(b),
                    onEdit: () => _editBook(b),
                  ),
              ],
            ),
          ),
          const Divider(height: 1),
          Padding(
            padding: const EdgeInsets.all(8),
            child: compacto
                ? IconButton(
                    tooltip: 'Nueva libreta',
                    onPressed: _newNotebook,
                    icon: const Icon(Icons.create_new_folder_outlined),
                  )
                : SizedBox(
                    width: double.infinity,
                    child: TextButton.icon(
                      onPressed: _newNotebook,
                      icon: const Icon(Icons.create_new_folder_outlined),
                      label: const Text('Nueva libreta'),
                    ),
                  ),
          ),
        ],
      ),
    );
  }

  Widget _wide() {
    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.keyN, control: true): () =>
            _nuevaAqui(),
        const SingleActivator(LogicalKeyboardKey.keyF, control: true): _buscar,
        const SingleActivator(LogicalKeyboardKey.backslash, control: true):
            _cyclePanel,
      },
      child: Focus(
        autofocus: true,
        child: Scaffold(
          appBar: _appBar(panel: true),
          body: Row(
            children: [
              if (_panel != _Panel.oculto) ...[
                _panelLibretas(),
                const VerticalDivider(width: 1),
              ],
              SizedBox(
                width: 320,
                child: Scaffold(
                  body: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      if (_book != null)
                        Padding(
                          padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
                          child: Text(
                            _book!.name.toUpperCase(),
                            style: anton(size: 18),
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                      Expanded(child: _lista(selected: _note)),
                    ],
                  ),
                  floatingActionButton: _book == null
                      ? null
                      : _NewButtons(
                          onNew: (mano) => _nuevaAqui(mano: mano),
                          onSub: _newSubfolder,
                        ),
                ),
              ),
              const VerticalDivider(width: 1),
              Expanded(
                child: _note == null
                    ? Center(
                        child: Text(
                          _book == null
                              ? 'Elige una libreta'
                              : 'Elige una nota o crea una con + (Ctrl+N)',
                          style: elite(size: 16),
                        ),
                      )
                    : _editor(
                        _note!,
                        key: ValueKey(_note!.path),
                        onChanged: () => setState(() {}),
                      ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// Archivos sin leer que importan aquí: datos de libretas y, con `notas`, las de la abierta.
  int _sinLeer({required bool notas}) => vault.ilegibles
      .where(
        (x) =>
            p.posix.basename(x) == '_libreta.json' ||
            (notas && _book != null && p.posix.isWithin(_book!.dir, x)),
      )
      .length;

  /// `child` con un aviso arriba si hay archivos que no se pudieron leer.
  Widget _conAviso(
    Widget child, {
    required bool notas,
    VoidCallback? refrescar,
  }) {
    final n = _sinLeer(notas: notas);
    return Column(
      children: [
        if (n > 0)
          _AvisoSinLeer(
            cuantos: n,
            onRetry: () async {
              await _refresh();
              refrescar?.call();
            },
          ),
        Expanded(child: child),
      ],
    );
  }

  /// Lista de notas de la libreta abierta, con sus subcarpetas. `refrescar` repinta una página apilada.
  Widget _lista({
    Note? selected,
    VoidCallback? refrescar,
    bool empujar = false,
  }) {
    Future<void> luego(Future<void> f) async {
      await f;
      refrescar?.call();
    }

    final lista = _NotesList(
      sinLeer: vault.ilegibles.any(
        (x) =>
            p.posix.basename(x) != '_libreta.json' &&
            p.posix.isWithin(_book?.dir ?? '', x),
      ),
      bookDir: _book?.dir ?? '',
      notes: _notes,
      subs: _subs,
      selected: selected,
      onOpen: (n) async {
        if (!empujar) return setState(() => _note = n);
        await _push(n);
        refrescar?.call();
      },
      onTrash: (n) => luego(_trash(n)),
      onMove: (n) => luego(_move(n)),
      onKeep: (n) => luego(_keep(n)),
      onRetry: _transcribe
          ? (n) {
              final f = _retry(n);
              refrescar?.call();
              luego(f);
            }
          : null,
      onWhisper: _transcribe && !dictadoDisponible
          ? (n) => luego(_whisper(n))
          : null,
      onNewIn: (dir, mano) async {
        if (!empujar) return _nuevaAqui(mano: mano, dir: dir);
        final n = await _newNote(_book!, mano: mano, dir: dir);
        await _openBook(_book!);
        await _push(n);
        refrescar?.call();
      },
      onRenameSub: (d) => luego(_renameSub(d)),
      onTrashSub: (d) => luego(_trashSub(d)),
    );
    return _conAviso(lista, notas: true, refrescar: refrescar);
  }

  Widget _narrow() {
    return Scaffold(
      appBar: _appBar(),
      body: _conAviso(
        notas: false,
        GridView.builder(
          padding: const EdgeInsets.fromLTRB(20, 20, 20, 140),
          gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
            maxCrossAxisExtent: 160,
            childAspectRatio: 0.75,
            mainAxisSpacing: 20,
            crossAxisSpacing: 20,
          ),
          itemCount: _books.length,
          itemBuilder: (_, i) => NotebookCover(
            book: _books[i],
            imagen: _portadas[_books[i].dir],
            onLongPress: () => _editBook(_books[i]),
            onTap: () async {
              await _openBook(_books[i]);
              if (mounted) {
                await Navigator.push(
                  context,
                  MaterialPageRoute(builder: (_) => _notesPage()),
                );
              }
              setState(() {});
            },
          ),
        ),
      ),
      floatingActionButton: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          FloatingActionButton.small(
            heroTag: null,
            tooltip: 'Nueva libreta',
            backgroundColor: Ruido.fotocopia,
            foregroundColor: Ruido.negro,
            onPressed: _newNotebook,
            child: const Icon(Icons.create_new_folder_outlined),
          ),
          const SizedBox(height: 12),
          FloatingActionButton.large(
            heroTag: null,
            tooltip: dictadoDisponible
                ? 'Dictar una idea'
                : 'Nota rápida en la Bandeja',
            onPressed: dictadoDisponible
                ? _dictar
                : () async {
                    final inbox = _books.firstWhere((b) => b.isInbox);
                    await _openBook(inbox);
                    final n = await _newNote(inbox);
                    if (mounted) await _push(n);
                  },
            child: Icon(dictadoDisponible ? Icons.mic : Icons.bolt, size: 40),
          ),
        ],
      ),
    );
  }

  Widget _notesPage() => StatefulBuilder(
    builder: (context, setLocal) => Scaffold(
      appBar: AppBar(
        title: Text(_book!.name.toUpperCase()),
        actions: [
          if (!_book!.isInbox)
            IconButton(
              tooltip: 'Editar libreta',
              icon: const Icon(Icons.edit_outlined),
              onPressed: () async {
                final dir = _book!.dir;
                await _editBook(_book!);
                if (!context.mounted) return;
                if (_book?.dir != dir) {
                  Navigator.pop(context); // se fue a la papelera
                } else {
                  setLocal(() {});
                }
              },
            ),
        ],
      ),
      body: RefreshIndicator(
        onRefresh: () async {
          await _refresh();
          setLocal(() {});
        },
        child: _lista(refrescar: () => setLocal(() {}), empujar: true),
      ),
      floatingActionButton: _NewButtons(
        onNew: (mano) async {
          final n = await _newNote(_book!, mano: mano);
          await _push(n);
          setLocal(() {});
        },
        onSub: () async {
          await _newSubfolder();
          setLocal(() {});
        },
      ),
    ),
  );

  Future<void> _push(Note n) => Navigator.push(
    context,
    MaterialPageRoute(
      builder: (_) => Scaffold(
        appBar: AppBar(),
        body: _editor(n, onChanged: () {}),
      ),
    ),
  );

  Widget _editor(Note n, {Key? key, required VoidCallback onChanged}) =>
      n.tipo == 'mano'
      ? InkEditor(key: key, vault: vault, note: n, onChanged: onChanged)
      : NoteEditor(key: key, vault: vault, note: n, onChanged: onChanged);
}

enum _Panel { completo, compacto, oculto }

/// "hoy 19:45", "ayer", "6 dic", "6 dic 2025".
String fechaCorta(DateTime d, [DateTime? ahora]) {
  final hoy = ahora ?? DateTime.now();
  final dia = DateTime(d.year, d.month, d.day);
  final diff = DateTime(hoy.year, hoy.month, hoy.day).difference(dia).inDays;
  if (diff == 0) {
    return 'hoy ${d.hour}:${d.minute.toString().padLeft(2, '0')}';
  }
  if (diff == 1) return 'ayer';
  const meses = [
    'ene',
    'feb',
    'mar',
    'abr',
    'may',
    'jun',
    'jul',
    'ago',
    'sep',
    'oct',
    'nov',
    'dic',
  ];
  final m = '${d.day} ${meses[d.month - 1]}';
  return d.year == hoy.year ? m : '$m ${d.year}';
}

class _AvisoSinLeer extends StatelessWidget {
  const _AvisoSinLeer({required this.cuantos, required this.onRetry});
  final int cuantos;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) => Container(
    width: double.infinity,
    color: Ruido.superficie,
    padding: const EdgeInsets.fromLTRB(16, 8, 8, 8),
    child: Row(
      children: [
        const Icon(Icons.cloud_off, size: 18, color: Ruido.sangre),
        const SizedBox(width: 12),
        Expanded(
          child: Text(
            '${cuantos == 1 ? '1 archivo no se pudo leer' : '$cuantos archivos no se pudieron leer'}. '
            'Revisa que tu sincronizador (Drive, OneDrive…) funcione.',
            style: const TextStyle(fontSize: 12),
          ),
        ),
        TextButton(onPressed: onRetry, child: const Text('Reintentar')),
      ],
    ),
  );
}

class _NewButtons extends StatelessWidget {
  const _NewButtons({required this.onNew, required this.onSub});
  final ValueChanged<bool> onNew;
  final VoidCallback onSub;

  @override
  Widget build(BuildContext context) => Column(
    mainAxisSize: MainAxisSize.min,
    children: [
      FloatingActionButton.small(
        heroTag: null,
        tooltip: 'Nueva subcarpeta',
        backgroundColor: Ruido.superficie,
        foregroundColor: Ruido.fotocopia,
        onPressed: onSub,
        child: const Icon(Icons.create_new_folder_outlined),
      ),
      const SizedBox(height: 12),
      FloatingActionButton.small(
        heroTag: null,
        tooltip: 'Nueva nota a mano',
        backgroundColor: Ruido.fotocopia,
        foregroundColor: Ruido.negro,
        onPressed: () => onNew(true),
        child: const Icon(Icons.draw_outlined),
      ),
      const SizedBox(height: 12),
      FloatingActionButton(
        heroTag: null,
        tooltip: 'Nueva nota',
        onPressed: () => onNew(false),
        child: const Icon(Icons.add),
      ),
    ],
  );
}

class _BookTile extends StatelessWidget {
  const _BookTile({
    required this.book,
    required this.selected,
    required this.onTap,
    required this.onEdit,
    this.compacto = false,
    this.imagen,
  });
  final Notebook book;
  final File? imagen;
  final bool selected;

  /// Solo la portada, con el nombre como sugerencia.
  final bool compacto;
  final VoidCallback onTap;

  /// Mantener presionado o clic derecho.
  final VoidCallback onEdit;

  @override
  Widget build(BuildContext context) {
    final portada = SizedBox(
      width: 28,
      height: 36,
      child: imagen == null
          ? FondoPortada(book.color)
          : Image.file(imagen!, fit: BoxFit.cover),
    );
    final tile = Material(
      color: selected ? Ruido.superficie : Colors.transparent,
      child: InkWell(
        onTap: onTap,
        onLongPress: onEdit,
        onSecondaryTap: onEdit,
        child: Container(
          decoration: BoxDecoration(
            border: Border(
              left: BorderSide(
                color: selected ? Ruido.sangre : Colors.transparent,
                width: 3,
              ),
            ),
          ),
          padding: const EdgeInsets.all(8),
          child: compacto
              ? Center(child: portada)
              : Row(
                  children: [
                    portada,
                    const SizedBox(width: 12),
                    Expanded(
                      child: Text(
                        book.name.toUpperCase(),
                        style: anton(size: 16),
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ],
                ),
        ),
      ),
    );
    return compacto ? Tooltip(message: book.name, child: tile) : tile;
  }
}

class _NotesList extends StatefulWidget {
  const _NotesList({
    required this.sinLeer,
    required this.bookDir,
    required this.notes,
    required this.subs,
    required this.selected,
    required this.onOpen,
    required this.onTrash,
    required this.onKeep,
    required this.onMove,
    required this.onNewIn,
    required this.onRenameSub,
    required this.onTrashSub,
    this.onRetry,
    this.onWhisper,
  });

  /// Hay notas que no se pudieron leer: la lista no está vacía aunque lo parezca.
  final bool sinLeer;
  final String bookDir;
  final List<Note> notes;
  final List<String> subs;
  final Note? selected;
  final ValueChanged<Note> onOpen;
  final ValueChanged<Note> onTrash;
  final ValueChanged<Note> onKeep;
  final ValueChanged<Note> onMove;
  final ValueChanged<Note>? onRetry;
  final ValueChanged<Note>? onWhisper;

  /// Nota nueva (a mano si `true`) dentro de una subcarpeta.
  final void Function(String dir, bool mano) onNewIn;
  final ValueChanged<String> onRenameSub;
  final ValueChanged<String> onTrashSub;

  @override
  State<_NotesList> createState() => _NotesListState();
}

class _NotesListState extends State<_NotesList> {
  /// Subcarpetas plegadas (por ruta). Abiertas por omisión.
  final _plegadas = <String>{};

  static IconData _icono(Note n) => switch (n.tipo) {
    'dictado' => Icons.mic_none,
    'mano' => Icons.draw_outlined,
    _ => Icons.notes,
  };

  @override
  Widget build(BuildContext context) {
    final w = widget;
    if (w.notes.isEmpty && w.subs.isEmpty) {
      // Desplazable para que "deslizar para actualizar" funcione aunque esté vacía.
      return ListView(
        children: [
          const SizedBox(height: 160),
          Center(
            child: Text(
              w.sinLeer ? 'Notas sin leer' : 'Libreta vacía',
              style: elite(size: 15),
            ),
          ),
        ],
      );
    }
    final paths = {for (final n in w.notes) n.path};
    List<Note> en(String dir) => [
      for (final n in w.notes)
        if (p.posix.dirname(n.path) == dir) n,
    ];
    return ListView(
      padding: const EdgeInsets.only(
        bottom: 200,
      ), // los botones flotantes no tapan la última nota
      children: [
        // Subcarpetas primero; las notas ya vienen de la más nueva a la más vieja.
        for (final d in w.subs) ...[
          _carpeta(d, en(d).length),
          if (!_plegadas.contains(d))
            for (final n in en(d)) _tile(n, paths, 1),
        ],
        for (final n in en(w.bookDir)) _tile(n, paths, 0),
      ],
    );
  }

  Widget _carpeta(String dir, int cuantas) {
    final plegada = _plegadas.contains(dir);
    return Material(
      color: Ruido.superficie,
      child: InkWell(
        onTap: () => setState(
          () => plegada ? _plegadas.remove(dir) : _plegadas.add(dir),
        ),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 4, 4, 4),
          child: Row(
            children: [
              Icon(
                plegada ? Icons.chevron_right : Icons.expand_more,
                size: 20,
                color: Ruido.toner,
              ),
              const SizedBox(width: 4),
              const Icon(Icons.folder_outlined, size: 18, color: Ruido.sangre),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  p.posix.basename(dir),
                  style: anton(size: 15),
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              Text('$cuantas', style: elite()),
              PopupMenuButton<String>(
                tooltip: 'Acciones de la subcarpeta',
                icon: const Icon(Icons.more_vert, size: 20),
                onSelected: (v) => switch (v) {
                  'nota' => widget.onNewIn(dir, false),
                  'mano' => widget.onNewIn(dir, true),
                  'renombrar' => widget.onRenameSub(dir),
                  _ => widget.onTrashSub(dir),
                },
                itemBuilder: (_) => const [
                  PopupMenuItem(value: 'nota', child: Text('Nueva nota aquí')),
                  PopupMenuItem(
                    value: 'mano',
                    child: Text('Nueva nota a mano aquí'),
                  ),
                  PopupMenuItem(value: 'renombrar', child: Text('Renombrar…')),
                  PopupMenuItem(
                    value: 'papelera',
                    child: Text('Mandar a la papelera'),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _tile(Note n, Set<String> paths, int nivel) {
    final w = widget;
    final d = n.editada;
    final original = Vault.conflictOf(n.path);
    final conflict = original != null && paths.contains(original);
    final whisper =
        w.onWhisper != null &&
        n.meta['audio'] != null &&
        n.meta['transcripcion'] != 'pendiente';
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        ListTile(
          contentPadding: EdgeInsets.only(left: 16.0 + 20 * nivel, right: 4),
          selected: n == w.selected,
          selectedTileColor: Ruido.superficie,
          selectedColor: Ruido.fotocopia,
          leading: Icon(_icono(n), size: 20),
          minLeadingWidth: 20,
          title: Text(
            n.title.isEmpty ? 'Sin título' : n.title,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
          subtitle: conflict
              ? Text(
                  'conflicto · otra versión de ${original.split('/').last}',
                  style: elite(color: Ruido.sangre),
                )
              : Text(
                  '${d == null ? '' : fechaCorta(d)}'
                  '${switch (n.meta['transcripcion']) {
                    'pendiente' => ' · transcribiendo…',
                    'error' => ' · sin transcripción',
                    'vacia' => ' · sin voz detectada',
                    _ => '',
                  }}',
                  style: elite(),
                ),
          onTap: () => w.onOpen(n),
          trailing: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (w.onRetry != null &&
                  (const ['error', 'vacia'].contains(n.meta['transcripcion']) ||
                      // En escritorio, "pendiente" es un audio que nadie transcribió (p. ej. llegó por sincronización).
                      (!dictadoDisponible &&
                          n.meta['transcripcion'] == 'pendiente')))
                IconButton(
                  tooltip: n.meta['transcripcion'] == 'pendiente'
                      ? 'Transcribir'
                      : 'Reintentar transcripción',
                  icon: const Icon(Icons.refresh, size: 20),
                  onPressed: () => w.onRetry!(n),
                ),
              if (conflict)
                IconButton(
                  tooltip: 'Quedarme con esta versión',
                  icon: const Icon(Icons.check, size: 20),
                  onPressed: () => w.onKeep(n),
                ),
              PopupMenuButton<String>(
                tooltip: 'Más acciones',
                icon: const Icon(Icons.more_vert, size: 20),
                onSelected: (v) => switch (v) {
                  'mover' => w.onMove(n),
                  'whisper' => w.onWhisper!(n),
                  _ => w.onTrash(n),
                },
                itemBuilder: (_) => [
                  if (!conflict)
                    const PopupMenuItem(
                      value: 'mover',
                      child: Text('Mover a…'),
                    ),
                  if (whisper)
                    const PopupMenuItem(
                      value: 'whisper',
                      child: Text('Transcribir de nuevo con Whisper…'),
                    ),
                  PopupMenuItem(
                    value: 'papelera',
                    child: Text(
                      conflict
                          ? 'Descartar esta versión'
                          : 'Mover a la papelera',
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
        const Divider(height: 1),
      ],
    );
  }
}

/// Editor de markdown plano con guardado automático.
class NoteEditor extends StatefulWidget {
  const NoteEditor({
    super.key,
    required this.vault,
    required this.note,
    required this.onChanged,
  });
  final Vault vault;
  final Note note;
  final VoidCallback onChanged;

  @override
  State<NoteEditor> createState() => _NoteEditorState();
}

class _NoteEditorState extends State<NoteEditor> {
  late final _ctrl = TextEditingController(text: widget.note.body);
  final _focus = FocusNode();

  /// Las notas con texto abren en vista previa; las nuevas, en edición.
  late bool _preview = !const ['', '#'].contains(widget.note.body.trim());

  void _modo(bool preview) {
    setState(() => _preview = preview);
    if (!preview) _focus.requestFocus();
  }

  /// Imágenes ya buscadas, para no copiarlas de nuevo en cada repintado.
  final Map<String, Future<File?>> _imagenes = {};

  /// Imágenes de la carpeta de la nota (`![](foto.jpg)`, `![](../otra/foto.png)`).
  /// SVG y enlaces web se quedan como texto: la app no tiene internet ni visor SVG.
  Widget _imagen(Uri uri, String? _, String? alt) {
    final texto = Text('[${alt ?? uri}]', style: elite());
    final ruta = Uri.decodeComponent(uri.path);
    if (uri.hasScheme || ruta.toLowerCase().endsWith('.svg')) return texto;
    final path = p.posix.normalize(
      p.posix.join(p.posix.dirname(widget.note.path), ruta),
    );
    return FutureBuilder(
      future: _imagenes[path] ??= widget.vault.localFile(path),
      builder: (_, s) {
        final f = s.data;
        if (f == null) {
          return s.connectionState == ConnectionState.done
              ? texto
              : const SizedBox(height: 48);
        }
        return Padding(
          padding: const EdgeInsets.symmetric(vertical: 8),
          child: Image.file(f, errorBuilder: (_, _, _) => texto),
        );
      },
    );
  }

  Timer? _debounce;
  bool _dirty = false;
  late final StreamSubscription<Note> _sub = transcritas.stream.listen((n) {
    if (n.path != widget.note.path || !mounted) return;
    widget.note
      ..body = n.body
      ..meta.addAll(n.meta);
    final sel = _ctrl.selection;
    _ctrl.text = n.body;
    _largo = n.body.length;
    if (sel.isValid && sel.end <= n.body.length) _ctrl.selection = sel;
    setState(() {});
  });

  @override
  void initState() {
    super.initState();
    _sub; // suscribir desde que se abre
  }

  late int _largo = _ctrl.text.length;

  void _onEdit(String _) {
    final lista = continuarLista(_ctrl.value, _largo);
    if (lista != null) _ctrl.value = lista;
    _largo = _ctrl.text.length;
    widget.note.body = _ctrl.text;
    _changed();
  }

  bool _subiendo = false;

  /// Elige una imagen, la reduce a 1600 px y la enlaza en su propia línea donde está el cursor.
  Future<void> _insertarImagen() async {
    final f = await FilePicker.pickFiles(type: FileType.image);
    if (f.isEmpty) return;
    setState(() => _subiendo = true);
    try {
      final jpg = await portadaJpg(
        await f.first.readAsBytes(),
        ancho: 1600,
        calidad: 85,
      );
      final enlace = await widget.vault.addImage(widget.note, jpg);
      final v = _ctrl.value;
      final c = v.selection.isValid ? v.selection.start : v.text.length;
      final antes = c == 0 || v.text[c - 1] == '\n' ? '' : '\n';
      _ctrl.value = envolver(
        TextEditingValue(
          text: v.text,
          selection: TextSelection.collapsed(offset: c),
        ),
        '$antes$enlace\n',
        '',
      );
      _onEdit(_ctrl.text);
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('No se pudo insertar la imagen: $e')),
        );
      }
    } finally {
      if (mounted) setState(() => _subiendo = false);
    }
  }

  /// Cuerpo o título cambiaron: guardar en un momento.
  void _changed() {
    _dirty = true;
    widget.onChanged();
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 600), _save);
  }

  Future<void> _save() async {
    if (!_dirty) return;
    _dirty = false;
    try {
      await widget.vault.save(widget.note);
    } catch (e) {
      _dirty = true;
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('No se pudo guardar: $e')));
      }
    }
  }

  @override
  void dispose() {
    _sub.cancel();
    _debounce?.cancel();
    _save();
    _ctrl.dispose();
    _focus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final editor = Padding(
      padding: const EdgeInsets.fromLTRB(28, 16, 28, 0),
      child: TextField(
        controller: _ctrl,
        focusNode: _focus,
        onChanged: _onEdit,
        maxLines: null,
        expands: true,
        textAlignVertical: TextAlignVertical.top,
        style: const TextStyle(fontSize: 16, height: 1.6),
        decoration: const InputDecoration(
          border: InputBorder.none,
          hintText: 'Escribe la idea…',
        ),
      ),
    );
    final cuerpo = Stack(
      children: [
        Positioned.fill(
          child: _preview
              ? GestureDetector(
                  // Tocar el texto pasa a edición.
                  behavior: HitTestBehavior.opaque,
                  onTap: () => _modo(false),
                  child: Markdown(
                    data: widget.note.body,
                    padding: const EdgeInsets.fromLTRB(28, 16, 56, 32),
                    styleSheet: _estiloMd,
                    imageBuilder: _imagen,
                  ),
                )
              : editor,
        ),
        Positioned(
          top: 4,
          right: 4,
          child: IconButton(
            tooltip: _preview ? 'Editar' : 'Vista previa',
            onPressed: () => _modo(!_preview),
            icon: Icon(
              _preview ? Icons.edit_outlined : Icons.visibility_outlined,
            ),
          ),
        ),
      ],
    );
    final n = widget.note;
    return Column(
      children: [
        if (n.meta['audio'] != null) AudioBar(fs: widget.vault.fs, note: n),
        TituloNota(
          note: n,
          onChanged: _changed,
          // Nota nueva y vacía: se empieza por el título.
          autofocus:
              n.tipo == 'texto' &&
              n.body.trim().isEmpty &&
              n.meta['titulo'] == null,
        ),
        Expanded(child: cuerpo),
        if (!_preview)
          BarraMd(
            ctrl: _ctrl,
            onEdit: () => _onEdit(_ctrl.text),
            onImagen: _subiendo ? null : _insertarImagen,
          ),
      ],
    );
  }
}

const _texto = TextStyle(fontSize: 16, height: 1.6, color: Ruido.fotocopia);

/// Markdown con la identidad: Inter para leer, Anton en títulos, JetBrains Mono en código, Sangre en enlaces y citas.
/// Todo estilo con color va aquí: el paquete rellena lo que falte con el tema claro de flutter/material, que no es el de la app.
final _estiloMd = MarkdownStyleSheet(
  p: _texto,
  h4: _texto.copyWith(fontWeight: FontWeight.w700),
  h5: _texto.copyWith(fontWeight: FontWeight.w700),
  h6: _texto.copyWith(fontWeight: FontWeight.w700, color: Ruido.toner),
  del: _texto.copyWith(
    decoration: TextDecoration.lineThrough,
    decorationColor: Ruido.fotocopia,
  ),
  tableHead: _texto.copyWith(fontWeight: FontWeight.w700),
  tableBody: _texto,
  tableBorder: TableBorder.all(color: Ruido.borde),
  checkbox: _texto.copyWith(color: Ruido.sangre),
  h1: anton(size: 30),
  h2: anton(size: 24),
  h3: const TextStyle(
    fontSize: 18,
    fontWeight: FontWeight.w700,
    color: Ruido.fotocopia,
  ),
  a: const TextStyle(
    color: Ruido.sangre,
    decoration: TextDecoration.underline,
    decorationColor: Ruido.sangre,
  ),
  strong: const TextStyle(fontWeight: FontWeight.w700),
  em: const TextStyle(fontStyle: FontStyle.italic),
  listBullet: _texto.copyWith(color: Ruido.sangre),
  code: mono(size: 14).copyWith(backgroundColor: Ruido.superficie),
  codeblockPadding: const EdgeInsets.all(12),
  codeblockDecoration: BoxDecoration(
    color: Ruido.superficie,
    borderRadius: BorderRadius.circular(4),
  ),
  blockquote: _texto.copyWith(color: Ruido.toner),
  blockquotePadding: const EdgeInsets.only(left: 14),
  blockquoteDecoration: const BoxDecoration(
    border: Border(left: BorderSide(color: Ruido.sangre, width: 3)),
  ),
  horizontalRuleDecoration: const BoxDecoration(
    border: Border(top: BorderSide(color: Ruido.borde)),
  ),
  pPadding: const EdgeInsets.only(bottom: 8),
  h1Padding: const EdgeInsets.only(bottom: 8),
  h2Padding: const EdgeInsets.only(top: 8, bottom: 4),
);
