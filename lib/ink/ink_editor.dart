import 'dart:async';
import 'dart:convert';

import 'package:flutter/gestures.dart';
import 'package:material_ui/material_ui.dart';

import '../store/note.dart';
import '../store/vault.dart';
import '../theme.dart';
import '../ui/titulo.dart';
import 'stroke.dart';

/// Rutas de los archivos de una nota a mano: `x.md` → `x.ink.json` (trazos) y `x.svg` (vista previa).
({String ink, String svg}) inkFiles(Note n) {
  final base = n.path.substring(0, n.path.length - 3);
  return (ink: '$base.ink.json', svg: '$base.svg');
}

/// Lienzo a mano alzada. Guarda trazos en JSON y una vista SVG que cualquier visor de markdown muestra.
// shortcut: lienzo fijo sin zoom ni desplazamiento; agregarlos si las notas a mano crecen más que la pantalla.
class InkEditor extends StatefulWidget {
  const InkEditor({
    super.key,
    required this.vault,
    required this.note,
    required this.onChanged,
  });
  final Vault vault;
  final Note note;
  final VoidCallback onChanged;

  @override
  State<InkEditor> createState() => _InkEditorState();
}

enum _Tool { pen, eraser }

class _InkEditorState extends State<InkEditor> {
  static const _colors = [Ruido.fotocopia, Ruido.sangre, Ruido.toner];
  final List<Stroke> _strokes = [];
  final List<List<Stroke>> _undo = [];
  Stroke? _current;
  Color _color = Ruido.fotocopia;
  _Tool _tool = _Tool.pen;
  bool _dirty = false;
  Timer? _debounce;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final f = inkFiles(widget.note);
    if (!await widget.vault.fs.exists(f.ink)) return;
    try {
      final j =
          jsonDecode(await widget.vault.fs.read(f.ink)) as Map<String, dynamic>;
      final list = (j['trazos'] as List).cast<Map<String, dynamic>>();
      if (mounted) setState(() => _strokes.addAll(list.map(Stroke.fromJson)));
    } on FormatException {
      // JSON dañado (p. ej. a medio sincronizar): se abre vacío y no se sobrescribe hasta que el usuario dibuje.
    }
  }

  void _snapshot() {
    _undo.add(List.of(_strokes));
    if (_undo.length > 50) _undo.removeAt(0);
  }

  void _down(PointerDownEvent e) {
    if (_tool == _Tool.eraser) {
      _snapshot();
      _erase(e.localPosition);
      return;
    }
    final stylus = e.kind == PointerDeviceKind.stylus;
    _current = Stroke(
      color: _color,
      size: 4,
      kind: StrokeKind.pen,
      hasPressure: stylus,
    )..add(e.localPosition, stylus ? e.pressure : 0.5);
    setState(() {});
  }

  void _move(PointerMoveEvent e) {
    if (_tool == _Tool.eraser) return _erase(e.localPosition);
    _current?.add(
      e.localPosition,
      e.kind == PointerDeviceKind.stylus ? e.pressure : 0.5,
    );
    setState(() {});
  }

  void _up(PointerEvent _) {
    final s = _current;
    _current = null;
    if (s != null) {
      _snapshot();
      _strokes.add(s..finish());
    }
    _changed();
  }

  void _erase(Offset p) {
    final before = _strokes.length;
    _strokes.removeWhere((s) => s.hitTest(p, 12));
    if (_strokes.length != before) setState(() {});
  }

  void _changed() {
    _dirty = true;
    setState(() {});
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 800), _save);
  }

  Future<void> _save() async {
    if (!_dirty) return;
    _dirty = false;
    final f = inkFiles(widget.note);
    try {
      await widget.vault.fs.write(
        f.ink,
        jsonEncode({
          'v': 1,
          'trazos': [for (final s in _strokes) s.toJson()],
        }),
      );
      await widget.vault.fs.write(f.svg, toSvg(_strokes));
      await widget.vault.save(widget.note);
      widget.onChanged();
    } catch (e) {
      _dirty = true;
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('No se pudo guardar el trazo: $e')),
        );
      }
    }
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _save();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        TituloNota(note: widget.note, onChanged: _changed),
        Container(
          color: Ruido.superficie,
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
          child: Row(
            children: [
              for (final c in _colors)
                IconButton(
                  tooltip: 'Pluma',
                  isSelected: _tool == _Tool.pen && _color == c,
                  onPressed: () => setState(() {
                    _tool = _Tool.pen;
                    _color = c;
                  }),
                  icon: Icon(Icons.circle, color: c),
                  selectedIcon: Icon(Icons.radio_button_checked, color: c),
                ),
              IconButton(
                tooltip: 'Borrador',
                isSelected: _tool == _Tool.eraser,
                onPressed: () => setState(() => _tool = _Tool.eraser),
                icon: const Icon(Icons.auto_fix_normal_outlined),
                selectedIcon: const Icon(
                  Icons.auto_fix_high,
                  color: Ruido.sangre,
                ),
              ),
              const Spacer(),
              IconButton(
                tooltip: 'Deshacer',
                onPressed: _undo.isEmpty
                    ? null
                    : () {
                        _strokes
                          ..clear()
                          ..addAll(_undo.removeLast());
                        _changed();
                      },
                icon: const Icon(Icons.undo),
              ),
            ],
          ),
        ),
        Expanded(
          child: ClipRect(
            child: Listener(
              behavior: HitTestBehavior.opaque,
              onPointerDown: _down,
              onPointerMove: _move,
              onPointerUp: _up,
              onPointerCancel: _up,
              child: CustomPaint(
                painter: _InkPainter(_strokes, _current),
                child: const SizedBox.expand(),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

class _InkPainter extends CustomPainter {
  _InkPainter(this.strokes, this.current);
  final List<Stroke> strokes;
  final Stroke? current;

  @override
  void paint(Canvas canvas, Size size) {
    for (final s in [...strokes, ?current]) {
      canvas.drawPath(s.path, Paint()..color = s.color);
    }
  }

  @override
  bool shouldRepaint(_InkPainter old) => true;
}

/// SVG con fondo Negro (los trazos claros no se verían sobre blanco en otros visores).
String toSvg(List<Stroke> strokes) {
  var box = strokes.isEmpty
      ? const Rect.fromLTWH(0, 0, 100, 100)
      : strokes.first.bounds;
  for (final s in strokes) {
    box = box.expandToInclude(s.bounds);
  }
  box = box.inflate(16);
  String n(double v) => v.toStringAsFixed(1);
  String hex(Color c) =>
      '#${(c.toARGB32() & 0xFFFFFF).toRadixString(16).padLeft(6, '0')}';
  final b = StringBuffer(
    '<svg xmlns="http://www.w3.org/2000/svg" viewBox="${n(box.left)} ${n(box.top)} ${n(box.width)} ${n(box.height)}">'
    '<rect x="${n(box.left)}" y="${n(box.top)}" width="${n(box.width)}" height="${n(box.height)}" fill="#0b0b0b"/>',
  );
  for (final s in strokes) {
    final o = s.outline;
    if (o.isEmpty) continue;
    b.write(
      '<path fill="${hex(s.color)}" d="M${o.map((p) => '${n(p.dx)} ${n(p.dy)}').join('L')}Z"/>',
    );
  }
  b.write('</svg>\n');
  return b.toString();
}
