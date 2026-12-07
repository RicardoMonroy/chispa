// Copiado de MisNotas (lib/ink/stroke.dart), sin lazo ni transformaciones.
import 'dart:ui';

import 'package:perfect_freehand/perfect_freehand.dart';

enum StrokeKind { pen, highlighter }

/// Un trazo: puntos crudos (x, y, presión) + estilo. El contorno se calcula
/// con perfect_freehand y se cachea al terminar el trazo.
/// Un trazo terminado no se modifica: mover/escalar crea uno nuevo, así el
/// historial de deshacer puede guardar listas de trazos sin copiarlos.
class Stroke {
  Stroke({
    required this.color,
    required this.size,
    required this.kind,
    required this.hasPressure,
  });

  final Color color;
  final double size;
  final StrokeKind kind;

  /// false con ratón o lápiz sin presión: se simula por velocidad.
  final bool hasPressure;
  final List<PointVector> points = [];

  List<Offset>? _outline;
  Path? _path;
  Rect _bounds = Rect.zero;

  /// Terminado: el contorno se calcula una vez (al dibujarlo) y se cachea.
  bool _done = false;

  Rect get bounds => _bounds.inflate(size / 2);

  void add(Offset p, double pressure) {
    points.add(PointVector(p.dx, p.dy, pressure));
    _bounds = points.length == 1
        ? Rect.fromLTWH(p.dx, p.dy, 0, 0)
        : _bounds.expandToInclude(Rect.fromLTWH(p.dx, p.dy, 0, 0));
    _outline = null;
    _path = null;
  }

  void finish() => _done = true;

  /// Polígono del contorno (también lo usa la exportación a PDF).
  /// Perezoso: cargar un cuaderno grande no calcula páginas que no se ven.
  List<Offset> get outline {
    if (_outline case final o?) return o;
    final o = _buildOutline(complete: _done);
    if (_done) _outline = o;
    return o;
  }

  Path get path {
    if (_path case final p?) return p;
    final p = _toPath(outline);
    if (_done) _path = p;
    return p;
  }

  List<Offset> _buildOutline({required bool complete}) {
    final isPen = kind == StrokeKind.pen;
    return getStroke(
      points,
      options: StrokeOptions(
        size: size,
        thinning: isPen ? 0.6 : 0,
        smoothing: 0.5,
        streamline: 0.4,
        simulatePressure: isPen && !hasPressure,
        isComplete: complete,
      ),
    );
  }

  static Path _toPath(List<Offset> outline) {
    final path = Path();
    if (outline.isNotEmpty) path.addPolygon(outline, true);
    return path;
  }

  /// ¿Pasa el trazo a menos de [radius] de [p]? Usado por el borrador.
  bool hitTest(Offset p, double radius) {
    final r = radius + size / 2;
    if (!_bounds.inflate(r).contains(p)) return false;
    if (points.length == 1) return (points.first - p).distance <= r;
    for (var i = 1; i < points.length; i++) {
      if (_distToSegment(p, points[i - 1], points[i]) <= r) return true;
    }
    return false;
  }

  /// Borrador parcial: lo que queda del trazo al borrar un círculo de [radius] en [p].
  /// null si no lo toca; si lo toca, los pedazos sobrantes (pueden ser cero, uno o varios).
  /// Un segmento que cruza el círculo sin tener puntos dentro también se corta.
  List<Stroke>? erase(Offset p, double radius) {
    final r = radius + size / 2;
    if (!_bounds.inflate(r).contains(p)) return null;
    final pieces = <List<PointVector>>[[]];
    var hit = false;
    for (var i = 0; i < points.length; i++) {
      final pt = points[i];
      final inside = (pt - p).distance <= r;
      final cruza =
          !inside && i > 0 && _distToSegment(p, points[i - 1], pt) <= r;
      if (inside || cruza) {
        hit = true;
        if (pieces.last.isNotEmpty) pieces.add([]);
        if (inside) continue;
      }
      pieces.last.add(pt);
    }
    if (!hit) return null;
    return [
      for (final ps in pieces)
        if (ps.length >= 2) // un punto suelto se vería como una mancha
          (Stroke(
            color: color,
            size: size,
            kind: kind,
            hasPressure: hasPressure,
          )..addAll(ps))..finish(),
    ];
  }

  void addAll(List<PointVector> ps) {
    for (final pt in ps) {
      add(pt, pt.pressure ?? 0.5);
    }
  }

  static double _distToSegment(Offset p, Offset a, Offset b) {
    final ab = b - a;
    final len2 = ab.distanceSquared;
    if (len2 == 0) return (p - a).distance;
    final t = (((p - a).dx * ab.dx + (p - a).dy * ab.dy) / len2).clamp(
      0.0,
      1.0,
    );
    return (p - (a + ab * t)).distance;
  }

  Map<String, dynamic> toJson() => {
    'c': color.toARGB32(),
    's': size,
    'k': kind.name,
    'p': hasPressure,
    // Plano: x, y, presión, x, y, presión… redondeado a 2 decimales.
    'pts': [
      for (final p in points) ...[_r(p.dx), _r(p.dy), _r(p.pressure ?? 0.5)],
    ],
  };

  factory Stroke.fromJson(Map<String, dynamic> j) {
    final s = Stroke(
      color: Color(j['c'] as int),
      size: (j['s'] as num).toDouble(),
      kind: StrokeKind.values.asNameMap()[j['k']] ?? StrokeKind.pen,
      hasPressure: j['p'] as bool? ?? true,
    );
    final pts = (j['pts'] as List).cast<num>();
    for (var i = 0; i + 2 < pts.length; i += 3) {
      s.add(
        Offset(pts[i].toDouble(), pts[i + 1].toDouble()),
        pts[i + 2].toDouble(),
      );
    }
    return s..finish();
  }

  static double _r(double v) => (v * 100).roundToDouble() / 100;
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
