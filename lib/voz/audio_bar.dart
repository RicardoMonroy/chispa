import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../store/fs.dart';
import '../store/note.dart';
import '../theme.dart';

const _audio = MethodChannel('chispa/audio');

/// Barra del audio de un dictado. Android: MediaPlayer nativo. Escritorio: abre el reproductor del sistema.
class AudioBar extends StatefulWidget {
  const AudioBar({super.key, required this.fs, required this.note});
  final Fs fs;
  final Note note;

  @override
  State<AudioBar> createState() => _AudioBarState();
}

class _AudioBarState extends State<AudioBar> {
  Timer? _poll;
  int _pos = 0, _dur = 0;
  bool _playing = false;
  String? _error;

  String get _path {
    final p = widget.note.path;
    final dir = p.contains('/') ? p.substring(0, p.lastIndexOf('/') + 1) : '';
    return '$dir${widget.note.meta['audio']}';
  }

  Future<void> _toggle() async {
    try {
      final local = widget.fs.localPath(_path);
      if (local != null) {
        // shortcut: en escritorio se delega al reproductor del sistema; reproductor propio si hace falta.
        final cmd = Platform.isMacOS
            ? 'open'
            : Platform.isWindows
            ? 'explorer'
            : 'xdg-open';
        await Process.start(cmd, [local], mode: ProcessStartMode.detached);
        return;
      }
      if (_playing) {
        await _audio.invokeMethod('pause');
      } else {
        await _audio.invokeMethod('play', {
          'root': (widget.fs as SafFs).treeUri,
          'path': _path,
        });
        _poll ??= Timer.periodic(
          const Duration(milliseconds: 250),
          (_) => _refresh(),
        );
      }
      await _refresh();
    } on PlatformException catch (e) {
      setState(() => _error = e.message);
    }
  }

  Future<void> _refresh() async {
    final s = await _audio.invokeMethod<Map<Object?, Object?>>('state');
    if (!mounted || s == null) return;
    setState(() {
      _pos = s['pos']! as int;
      _dur = s['dur']! as int;
      _playing = s['playing']! as bool;
    });
  }

  @override
  void dispose() {
    _poll?.cancel();
    if (widget.fs.localPath(_path) == null) _audio.invokeMethod('stop');
    super.dispose();
  }

  static String _t(int ms) {
    final s = ms ~/ 1000;
    return '${s ~/ 60}:${(s % 60).toString().padLeft(2, '0')}';
  }

  @override
  Widget build(BuildContext context) {
    final estado = switch (widget.note.meta['transcripcion']) {
      'pendiente' => 'transcribiendo…',
      'error' => 'sin transcripción',
      'vacia' => 'sin voz detectada',
      _ => '',
    };
    final total = _dur > 0
        ? _dur
        : (int.tryParse(widget.note.meta['duracion'] ?? '') ?? 0) * 1000;
    return Container(
      color: Ruido.superficie,
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
      child: Row(
        children: [
          IconButton.filled(
            tooltip: _playing ? 'Pausa' : 'Reproducir audio',
            style: IconButton.styleFrom(
              backgroundColor: Ruido.fotocopia,
              foregroundColor: Ruido.negro,
            ),
            onPressed: _toggle,
            icon: Icon(_playing ? Icons.pause : Icons.play_arrow),
          ),
          const SizedBox(width: 12),
          if (_dur > 0)
            Expanded(
              child: LinearProgressIndicator(
                value: _pos / _dur,
                color: Ruido.sangre,
                backgroundColor: Ruido.borde,
              ),
            )
          else
            const Spacer(),
          const SizedBox(width: 12),
          Text(
            _error ??
                '${_dur > 0 ? '${_t(_pos)} / ' : ''}${_t(total)}  $estado'
                    .trim(),
            style: elite(),
          ),
        ],
      ),
    );
  }
}
