import 'dart:async';
import 'dart:convert';

import 'dart:math';

import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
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
/// Un dedo o el lápiz dibujan; dos dedos mueven y hacen zoom. En escritorio: rueda para desplazar,
/// Ctrl+rueda para zoom y gestos del trackpad.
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

  // Vista: pantalla = lienzo * _scale + _origin. Los trazos se guardan en coordenadas del lienzo.
  double _scale = 1;
  Offset _origin = Offset.zero;
  static const _minScale = 0.3, _maxScale = 5.0;

  /// Dedos/lápiz sobre el lienzo y si hay un gesto de dos dedos en curso (dura hasta levantar todos).
  final Map<int, Offset> _pointers = {};
  bool _gesture = false;
  double _gScale = 1, _gDist = 1;
  Offset _gFocal = Offset.zero, _gOrigin = Offset.zero;

  Offset _toCanvas(Offset screen) => (screen - _origin) / _scale;

  /// Zoom alrededor de [focal] (en pantalla): el punto bajo el foco no se mueve.
  void _zoomAt(Offset focal, double scale) {
    final s = scale.clamp(_minScale, _maxScale);
    final c = _toCanvas(focal);
    setState(() {
      _scale = s;
      _origin = focal - c * s;
    });
  }

  (Offset, double) _focalAndDist() {
    final ps = _pointers.values.take(2).toList();
    return ((ps[0] + ps[1]) / 2, max((ps[0] - ps[1]).distance, 1));
  }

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
    _pointers[e.pointer] = e.localPosition;
    if (_pointers.length >= 2) {
      // Segundo dedo: era un gesto, no un trazo.
      if (_current != null || _erasing) _cancelStroke();
      _gesture = true;
      final (f, d) = _focalAndDist();
      _gFocal = f;
      _gDist = d;
      _gScale = _scale;
      _gOrigin = _origin;
      return;
    }
    if (_gesture) return;
    final p = _toCanvas(e.localPosition);
    if (_tool == _Tool.eraser) {
      _snapshot();
      _erasing = true;
      _erase(p);
      return;
    }
    final stylus = e.kind == PointerDeviceKind.stylus;
    _current = Stroke(
      color: _color,
      size: 4,
      kind: StrokeKind.pen,
      hasPressure: stylus,
    )..add(p, stylus ? e.pressure : 0.5);
    setState(() {});
  }

  void _move(PointerMoveEvent e) {
    _pointers[e.pointer] = e.localPosition;
    if (_gesture) {
      if (_pointers.length < 2) return;
      final (f, d) = _focalAndDist();
      final s = (_gScale * d / _gDist).clamp(_minScale, _maxScale);
      setState(() {
        _scale = s;
        _origin = f - (_gFocal - _gOrigin) * (s / _gScale);
      });
      return;
    }
    final p = _toCanvas(e.localPosition);
    if (_tool == _Tool.eraser) return _erase(p);
    _current?.add(p, e.kind == PointerDeviceKind.stylus ? e.pressure : 0.5);
    setState(() {});
  }

  void _up(PointerEvent e) {
    _pointers.remove(e.pointer);
    if (_gesture) {
      if (_pointers.isEmpty) _gesture = false;
      return;
    }
    final s = _current;
    _current = null;
    if (s != null) {
      _snapshot();
      _strokes.add(s..finish());
    }
    if (s != null || _erasing) _changed();
    _erasing = false;
  }

  /// Un trazo o borrado que resultó ser el inicio de un gesto de dos dedos: se deshace.
  void _cancelStroke() {
    if (_erasing && _undo.isNotEmpty) {
      _strokes
        ..clear()
        ..addAll(_undo.removeLast());
    }
    _current = null;
    _erasing = false;
    setState(() {});
  }

  bool _erasing = false;

  /// Radio de 12 px en pantalla, sea cual sea el zoom.
  void _erase(Offset p) {
    var changed = false;
    final out = <Stroke>[];
    for (final s in _strokes) {
      final rest = s.erase(p, 12 / _scale);
      if (rest == null) {
        out.add(s);
      } else {
        out.addAll(rest);
        changed = true;
      }
    }
    if (changed) {
      setState(
        () => _strokes
          ..clear()
          ..addAll(out),
      );
    }
  }

  /// Rueda: desplaza; Ctrl+rueda: zoom.
  void _signal(PointerSignalEvent e) {
    if (e is! PointerScrollEvent) return;
    if (HardwareKeyboard.instance.isControlPressed) {
      _zoomAt(e.localPosition, _scale * exp(-e.scrollDelta.dy / 300));
    } else {
      setState(() => _origin -= e.scrollDelta);
    }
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
              if (_scale != 1 || _origin != Offset.zero)
                TextButton(
                  onPressed: () => setState(() {
                    _scale = 1;
                    _origin = Offset.zero;
                  }),
                  child: Text('${(_scale * 100).round()} %'),
                ),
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
              onPointerSignal: _signal,
              // Trackpad: dos dedos desplazan, pellizco hace zoom.
              onPointerPanZoomStart: (_) {
                _gScale = _scale;
                _gOrigin = _origin;
              },
              onPointerPanZoomUpdate: (e) {
                final s = (_gScale * e.scale).clamp(_minScale, _maxScale);
                // position es donde empezó el gesto; el foco actual es position + pan.
                final c = (e.localPosition - _gOrigin) / _gScale;
                setState(() {
                  _scale = s;
                  _origin = e.localPosition + e.localPan - c * s;
                });
              },
              child: CustomPaint(
                painter: _InkPainter(_strokes, _current, _scale, _origin),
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
  _InkPainter(this.strokes, this.current, this.scale, this.origin);
  final List<Stroke> strokes;
  final Stroke? current;
  final double scale;
  final Offset origin;

  @override
  void paint(Canvas canvas, Size size) {
    canvas
      ..save()
      ..translate(origin.dx, origin.dy)
      ..scale(scale);
    for (final s in [...strokes, ?current]) {
      canvas.drawPath(s.path, Paint()..color = s.color);
    }
    canvas.restore();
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
