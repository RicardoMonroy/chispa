import 'dart:io';

import 'package:path/path.dart' as p;

/// Transcripción en escritorio con whisper.cpp instalado por el usuario (no se empaqueta: pesa cientos de MB).
///
/// Requiere en el PATH `whisper-cli` (whisper.cpp) y `ffmpeg`, y un modelo `ggml-*.bin` en
/// [carpetaModelos] o en la variable `CHISPA_WHISPER_MODEL`.
class Whisper {
  Whisper._(this.cli, this.ffmpeg, this.modelo);
  final String cli, ffmpeg, modelo;

  /// `~/.local/share/chispa` (Linux, macOS) o `%APPDATA%\chispa` (Windows).
  static String get carpetaModelos {
    final env = Platform.environment;
    if (Platform.isWindows) return p.join(env['APPDATA'] ?? '', 'chispa');
    return p.join(
      env['XDG_DATA_HOME'] ?? p.join(env['HOME'] ?? '', '.local', 'share'),
      'chispa',
    );
  }

  static Future<Whisper?>? _cache;

  /// null si falta algo: entonces la app no ofrece transcribir en escritorio.
  static Future<Whisper?> detectar() => _cache ??= _detectar();

  static Future<Whisper?> _detectar() async {
    if (Platform.isAndroid || Platform.isIOS) return null;
    // El nombre cambia según el paquete (whisper.cpp oficial, AUR, Homebrew…).
    String? cli;
    for (final n in const ['whisper-cli', 'whisper-cpp', 'whisper.cpp']) {
      cli ??= await _which(n);
    }
    final ffmpeg = await _which('ffmpeg');
    final modelo = _modelo();
    if (cli == null || ffmpeg == null || modelo == null) return null;
    return Whisper._(cli, ffmpeg, modelo);
  }

  /// El modelo más preciso disponible: small antes que base antes que tiny. Los `.en` no sirven para español.
  static String? _modelo() {
    final env = Platform.environment['CHISPA_WHISPER_MODEL'];
    if (env != null && File(env).existsSync()) return env;
    final dir = Directory(carpetaModelos);
    if (!dir.existsSync()) return null;
    final bins = [
      for (final f in dir.listSync())
        if (f is File &&
            p.basename(f.path).startsWith('ggml-') &&
            f.path.endsWith('.bin') &&
            !f.path.endsWith('.en.bin'))
          f.path,
    ];
    int rango(String f) {
      final i = const [
        'large',
        'medium',
        'small',
        'base',
        'tiny',
      ].indexWhere((m) => p.basename(f).contains(m));
      return i < 0 ? 99 : i;
    }

    bins.sort((a, b) => rango(a).compareTo(rango(b)));
    return bins.firstOrNull;
  }

  static Future<String?> _which(String cmd) async {
    final r = await Process.run(Platform.isWindows ? 'where' : 'which', [cmd]);
    if (r.exitCode != 0) return null;
    return (r.stdout as String).split('\n').first.trim();
  }

  /// Transcribe un audio local (m4a, wav…) en español.
  Future<String> transcribir(String audio) async {
    final tmp = await Directory.systemTemp.createTemp('chispa-whisper');
    try {
      final wav = p.join(tmp.path, 'audio.wav');
      final conv = await Process.run(ffmpeg, [
        ...['-y', '-v', 'error', '-i', audio, '-ar', '16000', '-ac', '1', wav],
      ]);
      if (conv.exitCode != 0) {
        throw ProcessException(ffmpeg, [], '${conv.stderr}', conv.exitCode);
      }
      final salida = p.join(tmp.path, 'texto');
      final r = await Process.run(cli, [
        ...['-m', modelo, '-f', wav, '-l', 'es', '-nt', '-np', '-otxt'],
        ...['-of', salida],
      ]);
      if (r.exitCode != 0) {
        throw ProcessException(cli, [], '${r.stderr}', r.exitCode);
      }
      return (await File('$salida.txt').readAsString())
          .split('\n')
          .map((l) => l.trim())
          .where((l) => l.isNotEmpty && l != '[BLANK_AUDIO]')
          .join(' ');
    } finally {
      tmp.delete(recursive: true).ignore();
    }
  }
}
