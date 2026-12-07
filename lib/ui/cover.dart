import 'dart:math';

import 'package:material_ui/material_ui.dart';

import '../store/vault.dart';
import '../theme.dart';

/// Portada de libreta: hoja fotocopiada con cinta, rotación leve (≤2°) estable por nombre.
class NotebookCover extends StatelessWidget {
  const NotebookCover({
    super.key,
    required this.book,
    this.count,
    this.onTap,
    this.onLongPress,
  });
  final Notebook book;
  final int? count;
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;

  @override
  Widget build(BuildContext context) {
    final (bg, tapeBg, tapeFg) = switch (book.color) {
      'sangre' => (Ruido.sangre, Ruido.negro, Ruido.fotocopia),
      'negro' => (Ruido.superficie, Ruido.sangre, Ruido.negro),
      _ => (Ruido.fotocopia, Ruido.sangre, Ruido.negro),
    };
    final angle = (book.name.hashCode % 5 - 2) * pi / 180;
    final reduceMotion = MediaQuery.of(context).disableAnimations;
    return Semantics(
      button: true,
      label: 'Libreta ${book.name}',
      child: Transform.rotate(
        angle: angle,
        child: Material(
          color: bg,
          child: InkWell(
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
                        color: bg == Ruido.superficie
                            ? Ruido.toner
                            : Ruido.negro,
                      ),
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
