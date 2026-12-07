import 'dart:io';

import 'package:chispa/voz/whisper.dart';
import 'package:flutter_test/flutter_test.dart';

/// Integración con whisper.cpp real. Corre solo si se indica un audio en español:
/// CHISPA_WHISPER_AUDIO=/ruta/dictado.m4a flutter test test/whisper_test.dart
void main() {
  final audio = Platform.environment['CHISPA_WHISPER_AUDIO'];
  test(
    'whisper.cpp transcribe un audio en español',
    () async {
      final w = await Whisper.detectar();
      expect(w, isNotNull, reason: 'falta whisper-cli, ffmpeg o el modelo');
      final text = await w!.transcribir(audio!);
      // ignore: avoid_print
      print('modelo: ${w.modelo}\ntexto: $text');
      expect(text, isNotEmpty);
    },
    skip: audio == null ? 'define CHISPA_WHISPER_AUDIO' : false,
    timeout: const Timeout(Duration(minutes: 3)),
  );
}
