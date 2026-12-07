import 'dart:math';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:file_picker/file_picker.dart';
import 'package:image/image.dart' as img;
import 'package:material_ui/material_ui.dart';

import '../store/vault.dart';
import '../theme.dart';
import 'portadas.dart';

typedef CambioLibreta = ({
  String nombre,
  String color,
  bool papelera,

  /// JPEG nuevo de portada, o null si no se eligió imagen.
  Uint8List? imagen,
  bool quitarImagen,
});

/// Foto → JPEG de `ancho` px como máximo, para no cargar la carpeta sincronizada.
/// La portada mide ~160 px: 600 basta.
Future<Uint8List> portadaJpg(
  Uint8List bytes, {
  int ancho = 600,
  int calidad = 82,
}) async {
  final desc = await ui.ImageDescriptor.encoded(
    await ui.ImmutableBuffer.fromUint8List(bytes),
  );
  final codec = await desc.instantiateCodec(
    targetWidth: min(desc.width, ancho),
  );
  final frame = (await codec.getNextFrame()).image;
  final rgba = await frame.toByteData(format: ui.ImageByteFormat.rawRgba);
  final im = img.Image.fromBytes(
    width: frame.width,
    height: frame.height,
    bytes: rgba!.buffer,
    numChannels: 4,
  );
  return img.encodeJpg(im, quality: calidad);
}

/// Editar nombre y color de una libreta, o mandarla a la papelera (con confirmación). null si se canceló.
Future<CambioLibreta?> editarLibreta(BuildContext context, Notebook b) {
  final ctrl = TextEditingController(text: b.name);
  var color = b.color;
  Uint8List? nueva;
  var quitar = false;
  var procesando = false;
  return showDialog<CambioLibreta>(
    context: context,
    builder: (c) => StatefulBuilder(
      builder: (c, set) => AlertDialog(
        title: const Text('Libreta'),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              TextField(
                controller: ctrl,
                decoration: const InputDecoration(labelText: 'Nombre'),
              ),
              const SizedBox(height: 20),
              Text('Portada', style: elite()),
              const SizedBox(height: 8),
              Wrap(
                spacing: 10,
                runSpacing: 10,
                children: [
                  for (final p in portadas)
                    _Muestra(
                      portada: p,
                      nombre: ctrl.text.trim().isEmpty ? b.name : ctrl.text,
                      elegida: color == p.id,
                      onTap: () => set(() {
                        color = p.id;
                        // Elegir un estilo quita la foto: si no, no se vería.
                        nueva = null;
                        quitar = b.cover != null;
                      }),
                    ),
                ],
              ),
              const SizedBox(height: 12),
              Wrap(
                spacing: 8,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  TextButton.icon(
                    onPressed: procesando
                        ? null
                        : () async {
                            final f = await FilePicker.pickFiles(
                              type: FileType.image,
                            );
                            if (f.isEmpty) return;
                            set(() => procesando = true);
                            try {
                              final jpg = await portadaJpg(
                                await f.first.readAsBytes(),
                              );
                              set(() => nueva = jpg);
                            } catch (e) {
                              if (c.mounted) {
                                ScaffoldMessenger.of(c).showSnackBar(
                                  SnackBar(
                                    content: Text(
                                      'No se pudo abrir la imagen: $e',
                                    ),
                                  ),
                                );
                              }
                            } finally {
                              set(() => procesando = false);
                            }
                          },
                    icon: procesando
                        ? const SizedBox.square(
                            dimension: 16,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Icon(Icons.image_outlined),
                    label: Text(
                      nueva != null ? 'Imagen elegida' : 'Elegir imagen…',
                    ),
                  ),
                  if (nueva != null || (b.cover != null && !quitar))
                    TextButton(
                      onPressed: () => set(() {
                        nueva = null;
                        quitar = true;
                      }),
                      child: const Text('Quitar imagen'),
                    ),
                ],
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () async {
              final ok = await showDialog<bool>(
                context: c,
                builder: (c2) => AlertDialog(
                  title: Text('¿Mandar "${b.name}" a la papelera?'),
                  content: const Text(
                    'La libreta y todas sus notas se mueven a _papelera. No se borra nada: puedes recuperarla desde la carpeta.',
                  ),
                  actions: [
                    TextButton(
                      onPressed: () => Navigator.pop(c2, false),
                      child: const Text('Cancelar'),
                    ),
                    FilledButton(
                      onPressed: () => Navigator.pop(c2, true),
                      child: const Text('Mandar a la papelera'),
                    ),
                  ],
                ),
              );
              if (ok == true && c.mounted) {
                Navigator.pop(c, (
                  nombre: b.name,
                  color: b.color,
                  papelera: true,
                  imagen: null,
                  quitarImagen: false,
                ));
              }
            },
            style: TextButton.styleFrom(foregroundColor: Ruido.sangre),
            child: const Text('Papelera'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(c),
            child: const Text('Cancelar'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(c, (
              nombre: ctrl.text.trim().isEmpty ? b.name : ctrl.text.trim(),
              color: color,
              papelera: false,
              imagen: nueva,
              quitarImagen: quitar && nueva == null,
            )),
            child: const Text('Guardar'),
          ),
        ],
      ),
    ),
  );
}

/// Miniatura de un estilo de portada, con el nombre de la libreta en su cinta.
class _Muestra extends StatelessWidget {
  const _Muestra({
    required this.portada,
    required this.nombre,
    required this.elegida,
    required this.onTap,
  });
  final Portada portada;
  final String nombre;
  final bool elegida;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Semantics(
    button: true,
    selected: elegida,
    label: 'Portada ${portada.nombre}',
    child: GestureDetector(
      onTap: onTap,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 64,
            height: 84,
            decoration: BoxDecoration(
              border: Border.all(
                color: elegida ? Ruido.sangre : Ruido.borde,
                width: elegida ? 3 : 1,
              ),
            ),
            child: Stack(
              children: [
                FondoPortada(portada.id),
                Positioned(
                  left: 5,
                  top: 6,
                  right: 5,
                  child: Container(
                    color: portada.cintaFondo,
                    padding: const EdgeInsets.symmetric(horizontal: 3),
                    child: Text(
                      nombre.toUpperCase(),
                      maxLines: 1,
                      overflow: TextOverflow.clip,
                      style: anton(size: 9, color: portada.cintaTexto),
                    ),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 4),
          Text(
            portada.nombre,
            style: elite(
              size: 11,
              color: elegida ? Ruido.fotocopia : Ruido.toner,
            ),
          ),
        ],
      ),
    ),
  );
}
