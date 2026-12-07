import 'package:material_ui/material_ui.dart';

import '../store/vault.dart';
import '../theme.dart';

typedef CambioLibreta = ({String nombre, String color, bool papelera});

/// Editar nombre y color de una libreta, o mandarla a la papelera (con confirmación). null si se canceló.
Future<CambioLibreta?> editarLibreta(BuildContext context, Notebook b) {
  final ctrl = TextEditingController(text: b.name);
  var color = b.color;
  return showDialog<CambioLibreta>(
    context: context,
    builder: (c) => StatefulBuilder(
      builder: (c, set) => AlertDialog(
        title: const Text('Libreta'),
        content: Column(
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
              spacing: 8,
              children: [
                for (final (valor, nombre) in const [
                  ('fotocopia', 'Fotocopia'),
                  ('sangre', 'Sangre'),
                  ('negro', 'Negro'),
                ])
                  ChoiceChip(
                    label: Text(nombre),
                    selected: color == valor,
                    onSelected: (_) => set(() => color = valor),
                  ),
              ],
            ),
          ],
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
            )),
            child: const Text('Guardar'),
          ),
        ],
      ),
    ),
  );
}
