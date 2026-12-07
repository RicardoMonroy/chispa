import 'package:material_ui/material_ui.dart';

/// Envuelve la selección con `antes`/`despues` (`**negrita**`). Sin selección inserta `relleno` y lo deja seleccionado.
TextEditingValue envolver(
  TextEditingValue v,
  String antes,
  String despues, {
  String relleno = '',
}) {
  final sel = v.selection.isValid
      ? v.selection
      : TextSelection.collapsed(offset: v.text.length);
  final dentro = sel.isCollapsed ? relleno : sel.textInside(v.text);
  final ini = sel.start + antes.length;
  return TextEditingValue(
    text: v.text.replaceRange(sel.start, sel.end, '$antes$dentro$despues'),
    selection: TextSelection(
      baseOffset: ini,
      extentOffset: ini + dentro.length,
    ),
  );
}

/// Marcas de bloque al inicio de línea: título, tarea, lista, lista numerada o cita.
final _bloque = RegExp(r'^(#{1,6} |[-*+] \[[ xX]\] |[-*+] |\d+\. |> )');

/// Pone `prefijo` en las líneas seleccionadas (cambiando la marca que tuvieran) o lo quita si todas ya lo tienen.
TextEditingValue alternarLinea(TextEditingValue v, String prefijo) {
  final sel = v.selection.isValid
      ? v.selection
      : TextSelection.collapsed(offset: v.text.length);
  final ini = v.text.lastIndexOf('\n', sel.start - 1) + 1;
  var fin = v.text.indexOf('\n', sel.end);
  if (fin < 0) fin = v.text.length;
  final lineas = v.text.substring(ini, fin).split('\n');
  final quitar = lineas.every((l) => l.startsWith(prefijo));
  final nuevas = [
    for (final l in lineas)
      quitar
          ? l.substring(prefijo.length)
          : '$prefijo${l.replaceFirst(_bloque, '')}',
  ].join('\n');
  return TextEditingValue(
    text: v.text.replaceRange(ini, fin, nuevas),
    selection: TextSelection.collapsed(offset: ini + nuevas.length),
  );
}

final _item = RegExp(r'^(\s*)([-*+] \[[ xX]\] |[-*+] |(\d+)\. |> )(.*)$');

/// Tras un Enter dentro de una lista o cita, repite la marca en la línea nueva (`- [ ] `, `2. `…).
/// Enter sobre un elemento vacío termina la lista. null si no aplica.
TextEditingValue? continuarLista(TextEditingValue v, int largoAnterior) {
  final c = v.selection.baseOffset;
  if (v.text.length != largoAnterior + 1 ||
      !v.selection.isCollapsed ||
      c < 1 ||
      v.text[c - 1] != '\n') {
    return null;
  }
  final ini = v.text.lastIndexOf('\n', c - 2) + 1;
  final m = _item.firstMatch(v.text.substring(ini, c - 1));
  if (m == null) return null;
  if (m[4]!.trim().isEmpty) {
    // Elemento vacío: se borra la marca y el salto, y la lista termina ahí.
    return TextEditingValue(
      text: v.text.replaceRange(ini, c, ''),
      selection: TextSelection.collapsed(offset: ini),
    );
  }
  final marca = m[3] != null
      ? '${int.parse(m[3]!) + 1}. '
      : m[2]!.replaceFirst(RegExp(r'\[[xX]\]'), '[ ]');
  final insertar = '${m[1]}$marca';
  return TextEditingValue(
    text: v.text.replaceRange(c, c, insertar),
    selection: TextSelection.collapsed(offset: c + insertar.length),
  );
}

/// Barra de formato bajo el editor de una nota de texto.
class BarraMd extends StatelessWidget {
  const BarraMd({
    super.key,
    required this.ctrl,
    required this.onEdit,
    required this.onImagen,
  });
  final TextEditingController ctrl;

  /// El texto cambió desde la barra.
  final VoidCallback onEdit;
  final VoidCallback? onImagen;

  void _aplicar(TextEditingValue Function(TextEditingValue) f) {
    ctrl.value = f(ctrl.value);
    onEdit();
  }

  @override
  Widget build(BuildContext context) {
    Widget b(IconData i, String tip, VoidCallback? f) =>
        IconButton(tooltip: tip, icon: Icon(i), onPressed: f);
    // SafeArea: sin teclado, la barra quedaría bajo la barra de gestos de Android.
    return SafeArea(
      top: false,
      child: Material(
        color: Colors.transparent,
        child: SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: Row(
            children: [
              b(
                Icons.format_bold,
                'Negrita',
                () =>
                    _aplicar((v) => envolver(v, '**', '**', relleno: 'texto')),
              ),
              b(
                Icons.format_italic,
                'Cursiva',
                () => _aplicar((v) => envolver(v, '_', '_', relleno: 'texto')),
              ),
              b(
                Icons.title,
                'Título',
                () => _aplicar((v) => alternarLinea(v, '## ')),
              ),
              b(
                Icons.format_list_bulleted,
                'Lista',
                () => _aplicar((v) => alternarLinea(v, '- ')),
              ),
              b(
                Icons.checklist,
                'Tareas',
                () => _aplicar((v) => alternarLinea(v, '- [ ] ')),
              ),
              b(
                Icons.format_list_numbered,
                'Lista numerada',
                () => _aplicar((v) => alternarLinea(v, '1. ')),
              ),
              b(
                Icons.format_quote,
                'Cita',
                () => _aplicar((v) => alternarLinea(v, '> ')),
              ),
              b(
                Icons.code,
                'Código',
                () => _aplicar((v) => envolver(v, '`', '`', relleno: 'código')),
              ),
              b(
                Icons.link,
                'Enlace',
                () => _aplicar(
                  (v) => envolver(v, '[', '](https://)', relleno: 'texto'),
                ),
              ),
              b(Icons.image_outlined, 'Imagen', onImagen),
            ],
          ),
        ),
      ),
    );
  }
}
