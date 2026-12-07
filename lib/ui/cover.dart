import 'dart:io';
import 'dart:math';

import 'package:material_ui/material_ui.dart';

import '../store/vault.dart';
import '../theme.dart';
import 'portadas.dart';

/// Portada de libreta: hoja fotocopiada con cinta, rotación leve (≤2°) estable por nombre.
class NotebookCover extends StatelessWidget {
  const NotebookCover({
    super.key,
    required this.book,
    this.count,
    this.onTap,
    this.onLongPress,
    this.imagen,
  });
  final Notebook book;

  /// Foto de portada; sin ella, la hoja del color de la libreta.
  final File? imagen;
  final int? count;
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;

  @override
  Widget build(BuildContext context) {
    final estilo = portadaDe(book.color);
    final (tapeBg, tapeFg) = (estilo.cintaFondo, estilo.cintaTexto);
    final angle = (book.name.hashCode % 5 - 2) * pi / 180;
    final reduceMotion = MediaQuery.of(context).disableAnimations;
    return Semantics(
      button: true,
      label: 'Libreta ${book.name}',
      child: Transform.rotate(
        angle: angle,
        child: Material(
          color: estilo.fondo,
          clipBehavior: Clip.antiAlias,
          child: Ink(
            decoration: BoxDecoration(
              image: imagen == null
                  ? null
                  : DecorationImage(
                      image: FileImage(imagen!),
                      fit: BoxFit.cover,
                    ),
            ),
            child: Stack(
              children: [
                if (imagen == null) FondoPortada(book.color),
                InkWell(
                  onTap: onTap,
                  onLongPress: onLongPress,
                  splashFactory: reduceMotion ? NoSplash.splashFactory : null,
                  child: Padding(
                    padding: const EdgeInsets.all(12),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Container(
                          color: tapeBg,
                          padding: const EdgeInsets.symmetric(
                            horizontal: 8,
                            vertical: 2,
                          ),
                          child: Text(
                            book.name.toUpperCase(),
                            style: anton(size: 18, color: tapeFg),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                        if (count != null)
                          Text(
                            '$count',
                            style: elite(
                              size: 13,
                              color: estilo.clara ? Ruido.negro : Ruido.toner,
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
