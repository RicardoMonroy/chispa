# Chispa — concepto

App de notas para capturar ideas al vuelo (sobre todo por voz desde Android) y tenerlas en todos los dispositivos (Linux, Windows, macOS, Android). Gratuita, publicada en tildea. Cada usuario elige su propia carpeta sincronizada.

No es un gestor de información sensible: no guarda contraseñas ni datos de cuentas (para eso existe Armadillo). Por eso no lleva cifrado.

## Decisiones tomadas

| Tema | Decisión |
|---|---|
| Nombre | **Chispa** |
| Stack | Flutter (misma base que MisNotas; se reutiliza su mano alzada) |
| Almacenamiento | Archivos abiertos en una carpeta elegida por el usuario |
| Sincronización | La hace un tercero (Drive, Box, Syncthing, rclone…). Chispa solo lee y escribe la carpeta |
| Identidad | Derivada de la marca personal "A · Ruido" (ricardomonroy.mx), no de Tildea. Tildea solo firma: "hecho por Tildea" |

## Sincronización por plataforma

Modo único: **carpeta local**. Chispa no habla con ningún servicio en la nube.

| Plataforma | Cómo llega la carpeta |
|---|---|
| Linux | DriveX (frontend de rclone): Drive, Box, etc. |
| Windows / macOS | Google Drive para escritorio, Box Drive, Dropbox, Syncthing |
| Android | Un sincronizador de carpetas + Chispa abre la carpeta vía Storage Access Framework (SAF) |

### Android

La app oficial de Google Drive **no sirve**: no sincroniza carpetas al almacenamiento del teléfono, solo abre archivos sueltos. Opciones que sí mantienen una carpeta local sincronizada en dos sentidos:

- **FolderSync**: Drive, Box, OneDrive, Dropbox, WebDAV, SFTP… Programable, detecta cambios. Opción recomendada para quien usa Drive o Box.
- **Autosync for Google Drive** (MetaCtrl): solo Drive, más simple.
- **Syncthing-Fork**: sin nube, de dispositivo a dispositivo. Buena para quien no quiere Drive.

Requisito técnico: Chispa debe pedir la carpeta con `ACTION_OPEN_DOCUMENT_TREE` (SAF) y guardar el permiso persistente. Desde Android 11 una app no puede leer archivos que creó otra app (el sincronizador) en `Documents/` sin SAF, y `MANAGE_EXTERNAL_STORAGE` lo rechaza Play Store para una app de notas.

Futuro opcional: backend nativo de Google Drive (API con scope `drive.file`) para quien no quiera instalar un sincronizador. No entra en el MVP.

## Formato en disco

```
Chispa/                         ← carpeta elegida por el usuario
  _bandeja/                     ← dictados sin clasificar
    2026-12-06-1432.md
    2026-12-06-1432.m4a
  Tildea/                       ← libreta = carpeta
    _libreta.json               ← nombre, color, portada
    portada.webp
    closures-en-js.md           ← markdown con frontmatter YAML
    diagrama-eventos.ink.json   ← trazos a mano alzada
    diagrama-eventos.svg        ← vista previa legible sin Chispa
```

Frontmatter mínimo:

```yaml
---
id: 01JEX7…            # ULID, estable aunque se renombre el archivo
creada: 2026-12-06T14:32:00-06:00
editada: 2026-12-06T14:35:10-06:00
tipo: dictado          # texto | dictado | mano
audio: 2026-12-06-1432.m4a
transcripcion: pendiente   # pendiente | lista | error
---
```

Reglas:

- Un archivo por nota: dos dispositivos rara vez tocan el mismo archivo.
- Chispa nunca borra en caliente: mueve a `_papelera/`.
- Si el sincronizador genera copias en conflicto (`nota (1).md`, `nota.sync-conflict-…`), Chispa las muestra como conflicto en lugar de ignorarlas.

## Captura por voz

Principio: **grabar primero, transcribir después.** La idea nunca se pierde por falta de red o un fallo de transcripción.

Accesos en Android:

1. Quick Tap del Pixel (doble toque trasero) → abre Chispa grabando.
2. Tile de Ajustes rápidos (funciona desde la pantalla de bloqueo).
3. Widget de un botón.
4. Shortcut del ícono ("Dictar").
5. Compartir desde Grabadora del Pixel → Chispa recibe audio + transcripción.

Transcripción: el reconocedor de voz del sistema, en el dispositivo cuando existe (Pixel), alimentado con el WAV grabado (`EXTRA_AUDIO_SOURCE`, Android 13+). Ver `android/app/src/main/kotlin/mx/tildea/chispa/Voz.kt`. Si falla, la nota queda con `transcripcion: error` y el audio a salvo. En escritorio, whisper.cpp instalado por el usuario (`lib/voz/whisper.dart`) transcribe los audios que quedaron sin texto.

## Interfaz

- **Escritorio**: tres columnas (libretas · notas · editor), como Joplin. Las libretas se ven como portadas.
- **Android**: cuadrícula de portadas (como Zoho Notebook), botón grande de micrófono y la **Bandeja** arriba.
- Flujo tildea: "Convertir en borrador" exporta la nota al formato del blog.

## Identidad (propuesta, a partir de "A · Ruido")

La estética de fanzine fotocopiado encaja con las portadas de libreta: cada libreta es una **hoja recortada** con una **cinta**.

Color (mismos valores y reglas de contraste que la marca personal):

| Nombre | Hex | Uso en Chispa |
|---|---|---|
| Negro | `#0B0B0B` | Fondo de la app |
| Fotocopia | `#F1EDE4` | Texto principal; fondo de portadas y del editor en modo "hoja" |
| Sangre | `#FF4A3D` | La chispa del logo, botón de grabar, cintas, nota activa |
| Tóner | `#8A8A86` | Fechas y metadatos, solo sobre Negro |

Tipografía:

| Fuente | Uso en Chispa |
|---|---|
| Anton | Nombre de la app, nombres de libretas en las cintas, encabezados de sección. Mayúsculas |
| Special Elite | Solo detalles: fechas en portadas, estado de grabación. No en el editor |
| Inter | Texto de las notas y la interfaz (lectura larga) |
| JetBrains Mono | Bloques de código en markdown |

`UnifrakturCook` no se usa: es exclusiva del nombre "Ricardo Monroy".

Logo (concepto): una **tilde `~` que es a la vez chispa y onda de voz**, en Sangre sobre Negro, con grano de fotocopia. Isotipo para el ícono de app; "CHISPA" en Anton dentro de una cinta Sangre para el logotipo.

Tema: solo oscuro por ahora, igual que la marca personal. El editor puede usar una "hoja" Fotocopia para leer en claro sin cambiar de tema.

## MVP

1. Elegir carpeta (ruta en escritorio, SAF en Android), libretas con portada, notas markdown.
2. Dictado en Android: grabar → Bandeja → transcribir con Whisper. Tile y widget.
3. Mano alzada (desde MisNotas).
4. Vista de tres columnas en escritorio.
5. Exportar nota a borrador de tildea.

Fuera del MVP: backend nativo de Drive, etiquetas avanzadas, búsqueda semántica, colaboración.

## Pendientes

- Verificar que "Chispa" esté libre en Play Store, Flathub y como dominio/marca.
- Probar FolderSync + SAF en el Pixel con una carpeta de Drive real.
- Elegir paquete Flutter para Whisper en Android y medir el modelo (base vs small) en español.
- Formato del borrador de tildea (revisar cómo se escriben las entradas del blog).
