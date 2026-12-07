import 'package:material_ui/material_ui.dart';

import '../store/note.dart';
import '../theme.dart';

/// Título editable de cualquier nota (texto, dictado o a mano), guardado como `titulo:` en el frontmatter.
/// Vacío: la nota usa su título automático, que aparece como sugerencia.
class TituloNota extends StatefulWidget {
  const TituloNota({
    super.key,
    required this.note,
    required this.onChanged,
    this.autofocus = false,
  });
  final Note note;
  final VoidCallback onChanged;
  final bool autofocus;

  @override
  State<TituloNota> createState() => _TituloNotaState();
}

class _TituloNotaState extends State<TituloNota> {
  late final _ctrl = TextEditingController(text: widget.note.meta['titulo']);

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final auto = widget.note.autoTitle;
    return Padding(
      padding: const EdgeInsets.fromLTRB(28, 8, 28, 0),
      child: TextField(
        controller: _ctrl,
        autofocus: widget.autofocus,
        maxLines: 1,
        textInputAction: TextInputAction.done,
        style: anton(size: 26),
        decoration: InputDecoration(
          border: InputBorder.none,
          hintText: auto.isEmpty ? 'Título' : auto,
          hintStyle: anton(size: 26, color: Ruido.toner),
        ),
        onChanged: (v) {
          final t = v.trim();
          if (t.isEmpty) {
            widget.note.meta.remove('titulo');
          } else {
            widget.note.meta['titulo'] = t;
          }
          widget.onChanged();
        },
      ),
    );
  }
}
