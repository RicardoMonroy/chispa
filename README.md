<p align="center"><img src="assets/marca/logo.svg" alt="" width="360"></p>

# Chispa

Notas para capturar ideas al vuelo, sobre todo por voz desde Android, y tenerlas en todos tus dispositivos.

Chispa no tiene servidor ni cuenta. Guarda todo como archivos abiertos (markdown, audio, SVG) en una carpeta que tú eliges. La sincroniza la herramienta que ya uses: Google Drive, Box, Dropbox, Syncthing, rclone…

Hecho por [Tildea](https://tildea.mx).

## Qué hace

- **Dictado** (Android): graba, guarda el audio en `.m4a` y lo transcribe en el dispositivo. Graba con la pantalla apagada. Si la transcripción falla, el audio queda a salvo y se puede reintentar.
- **Accesos rápidos** (Android): widget, tile de Ajustes rápidos y atajo "Dictar" del ícono.
- **Notas en markdown** con guardado automático.
- **Notas a mano alzada**, con presión del lápiz. Se guardan como trazos (`.ink.json`) y como vista `.svg` legible sin Chispa.
- **Libretas con portada** y una **Bandeja** para lo que aún no clasificas.
- **Tres columnas** en escritorio (libretas · notas · editor).
- **Papelera**: Chispa nunca borra; mueve a `_papelera/`.

Chispa no está hecha para datos sensibles: no cifra nada. No guardes contraseñas ni datos de cuentas.

## Formato en disco

```
Chispa/                         ← la carpeta que eliges
  _bandeja/                     ← dictados sin clasificar
    2026-12-06-1432.md
    2026-12-06-1432.m4a
  _papelera/
  Ideas/                        ← una libreta = una carpeta
    _libreta.json               ← nombre y color
    mi-idea.md
    diagrama.ink.json
    diagrama.svg
```

Cada nota es un `.md` con frontmatter YAML:

```yaml
---
id: mxc8ow93c6tqavss
creada: 2026-12-06T14:32:00-06:00
editada: 2026-12-06T14:35:10-06:00
tipo: dictado          # texto | dictado | mano
audio: 2026-12-06-1432.m4a
transcripcion: lista   # pendiente | lista | vacia | error
---
El texto de la nota.
```

Puedes abrir y editar las notas con cualquier editor de texto u Obsidian.

## Sincronización

| Plataforma | Cómo llega la carpeta |
|---|---|
| Linux | rclone o un frontend (p. ej. DriveX) montando Drive, Box, etc. |
| Windows / macOS | Google Drive para escritorio, Box Drive, Dropbox, Syncthing |
| Android | Un sincronizador de carpetas (FolderSync, Autosync, Syncthing-Fork) y Chispa abre la carpeta con el selector del sistema |

La app oficial de Google Drive para Android no sirve: no mantiene una carpeta local sincronizada.

## Requisitos

- **Android 13 o superior** para transcribir. Antes de esa versión el sistema no deja transcribir un audio ya grabado.
- La transcripción sin conexión usa el reconocedor del sistema. Para español sin conexión solo está `es-US`; Chispa lo descarga si falta.
- En escritorio (Linux, Windows, macOS) no hay dictado. El audio se reproduce con el reproductor del sistema.
- **Transcribir en escritorio** (opcional): instala [whisper.cpp](https://github.com/ggml-org/whisper.cpp) (`whisper-cli`) y `ffmpeg`, y deja un modelo multilingüe en `~/.local/share/chispa/` (Windows: `%APPDATA%\chispa\`) o en la variable `CHISPA_WHISPER_MODEL`. Con `ggml-base.bin` (~150 MB) basta; `ggml-small.bin` (~500 MB) entiende mejor el español. Los modelos `.en` no sirven. Aparece el botón "Transcribir" en los audios sin texto.

## Compilar

Requiere [Flutter](https://docs.flutter.dev/get-started/install) con Dart 3.14 o superior.

```bash
flutter pub get
flutter test
flutter run                 # escritorio o dispositivo conectado
flutter build apk --release # Android
flutter build linux --release
```

Para instalarla en Linux como cualquier otra aplicación (lanzador, ícono y comando `chispa`, sin sudo):

```bash
tool/instalar-linux.sh          # compila e instala en ~/.local
tool/instalar-linux.sh --quitar # desinstala; las notas no se tocan
```

Los íconos y logotipos salen de `assets/marca/` y se regeneran con `python3 tool/marca.py [Anton-Regular.ttf]` (requiere `rsvg-convert` y ImageMagick; la fuente [Anton](https://fonts.google.com/specimen/Anton) solo hace falta para los logotipos).

## Estado

Versión 0.1, en pruebas. Límites conocidos:

- La transcripción sin conexión en Android casi no pone puntuación; desde el escritorio se puede transcribir de nuevo con Whisper.
- Las subcarpetas de una libreta son de un solo nivel.
- Las imágenes que se quitan del texto de una nota se quedan en la carpeta.

El diseño completo y las decisiones están en [docs/concepto.md](docs/concepto.md).

## Licencia

[MIT](LICENSE) © 2026 Ricardo Monroy

Las fuentes de `assets/google_fonts/` conservan su propia licencia, incluida junto a cada una: Anton, Inter y JetBrains Mono (SIL OFL 1.1) y Special Elite (Apache 2.0).
