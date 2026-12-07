import 'dart:math';

import 'package:material_ui/material_ui.dart';

import '../theme.dart';

/// Estilo de portada de libreta: fondo dibujado en código (no pesa ni se sincroniza) y colores de la cinta.
/// El `id` se guarda en `_libreta.json` como `color`.
class Portada {
  const Portada(
    this.id,
    this.nombre,
    this.fondo,
    this.cintaFondo,
    this.cintaTexto, {
    this.clara = false,
  });
  final String id, nombre;
  final Color fondo, cintaFondo, cintaTexto;

  /// Fondo claro: el texto encima va en negro.
  final bool clara;
}

const _amarillo = Color(0xFFF2C200);
const _acero = Color(0xFF6E7378);
const _laton = Color(0xFFB08D57);

const portadas = [
  Portada(
    'fotocopia',
    'Fotocopia',
    Ruido.fotocopia,
    Ruido.sangre,
    Ruido.negro,
    clara: true,
  ),
  Portada(
    'sangre',
    'Sangre',
    Ruido.sangre,
    Ruido.negro,
    Ruido.fotocopia,
    clara: true,
  ),
  Portada('negro', 'Negro', Ruido.superficie, Ruido.sangre, Ruido.negro),
  Portada('cromo', 'Cromo', _acero, Ruido.negro, Ruido.fotocopia, clara: true),
  Portada('placa', 'Placa', Color(0xFF3A3D40), Ruido.sangre, Ruido.negro),
  Portada('oxido', 'Óxido', Color(0xFF7A2E12), Ruido.negro, Ruido.fotocopia),
  Portada('cuero', 'Cuero', Color(0xFF17120F), Ruido.sangre, Ruido.negro),
  Portada('tachas', 'Tachas', Ruido.negro, Ruido.sangre, Ruido.negro),
  Portada('llamas', 'Llamas', Ruido.negro, Ruido.fotocopia, Ruido.negro),
  Portada(
    'carreras',
    'Carreras',
    Color(0xFF111111),
    Ruido.fotocopia,
    Ruido.negro,
  ),
  Portada('peligro', 'Peligro', _amarillo, Ruido.negro, _amarillo, clara: true),
];

/// Estilo por id; uno desconocido (p. ej. de una versión más nueva) cae en Fotocopia.
Portada portadaDe(String id) =>
    portadas.firstWhere((p) => p.id == id, orElse: () => portadas.first);

/// Fondo de una portada a cualquier tamaño: de la miniatura del panel (28×36) a la portada completa.
class FondoPortada extends StatelessWidget {
  const FondoPortada(this.id, {super.key});
  final String id;

  @override
  Widget build(BuildContext context) => CustomPaint(
    painter: _Pintor(portadaDe(id)),
    child: const SizedBox.expand(),
  );
}

class _Pintor extends CustomPainter {
  _Pintor(this.p);
  final Portada p;

  @override
  void paint(Canvas c, Size s) {
    final r = Offset.zero & s;
    c.clipRect(r);
    c.drawRect(r, Paint()..color = p.fondo);
    // Semilla fija: la textura no cambia entre repintados.
    final azar = Random(p.id.hashCode);
    switch (p.id) {
      case 'cromo':
        c.drawRect(
          r,
          Paint()
            ..shader = const LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: [
                Color(0xFF3A3D40),
                Color(0xFFC9CDD1),
                Color(0xFF6E7378),
                Color(0xFFE6E8EA),
                Color(0xFF4A4D50),
              ],
              stops: [0, .3, .5, .7, 1],
            ).createShader(r),
        );
        final linea = Paint()..strokeWidth = max(.5, s.width / 300);
        for (var y = 0.0; y < s.height; y += s.height / 90) {
          linea.color = Colors.white.withValues(alpha: azar.nextDouble() * .12);
          c.drawLine(Offset(0, y), Offset(s.width, y), linea);
        }
        _remaches(c, s);
      case 'placa':
        final paso = s.width / 6;
        final luz = Paint()..color = const Color(0xFF8E9398);
        final sombra = Paint()..color = const Color(0xFF1E2022);
        for (var y = 0, fila = 0; y * paso < s.height + paso; y++, fila++) {
          for (var x = 0; x * paso < s.width + paso; x++) {
            final centro = Offset(
              x * paso + (fila.isOdd ? paso / 2 : 0),
              y * paso * .9,
            );
            final angulo = (x + fila).isEven ? pi / 4 : -pi / 4;
            void lente(Offset o, Paint pa) {
              c.save();
              c.translate(o.dx, o.dy);
              c.rotate(angulo);
              c.drawRRect(
                RRect.fromRectAndRadius(
                  Rect.fromCenter(
                    center: Offset.zero,
                    width: paso * .62,
                    height: paso * .24,
                  ),
                  Radius.circular(paso * .12),
                ),
                pa,
              );
              c.restore();
            }

            lente(centro + Offset(paso * .03, paso * .03), sombra);
            lente(centro, luz);
          }
        }
        _remaches(c, s);
      case 'oxido':
        const tonos = [
          Color(0xFFA2471B),
          Color(0xFF5C2410),
          Color(0xFFC4622D),
          Color(0xFF3B1A0C),
        ];
        final mancha = Paint()
          ..maskFilter = MaskFilter.blur(BlurStyle.normal, s.width / 40);
        for (var i = 0; i < 70; i++) {
          mancha.color = tonos[azar.nextInt(tonos.length)].withValues(
            alpha: .35 + azar.nextDouble() * .5,
          );
          c.drawCircle(
            Offset(azar.nextDouble() * s.width, azar.nextDouble() * s.height),
            s.width * (.02 + azar.nextDouble() * .12),
            mancha,
          );
        }
        _puntos(c, s, azar, 220, Colors.black.withValues(alpha: .4));
      case 'cuero':
        _puntos(c, s, azar, 400, Colors.white.withValues(alpha: .05));
        final m = s.width * .07;
        _punteado(
          c,
          r.deflate(m),
          Paint()
            ..color = _laton
            ..strokeWidth = max(.6, s.width / 120)
            ..style = PaintingStyle.stroke,
          s.width / 25,
        );
      case 'tachas':
        final cols = 4;
        final paso = s.width / cols;
        for (var y = paso / 2; y < s.height; y += paso) {
          for (var x = paso / 2; x < s.width; x += paso) {
            final o = Offset(x, y);
            final rad = paso * .28;
            c.drawCircle(
              o + Offset(rad * .25, rad * .3),
              rad,
              Paint()..color = Colors.black.withValues(alpha: .6),
            );
            c.drawCircle(
              o,
              rad,
              Paint()
                ..shader = RadialGradient(
                  center: const Alignment(-.4, -.4),
                  colors: const [
                    Colors.white,
                    Color(0xFFB5BABF),
                    Color(0xFF3A3D40),
                  ],
                  stops: const [0, .35, 1],
                ).createShader(Rect.fromCircle(center: o, radius: rad)),
            );
          }
        }
      case 'llamas':
        _llamas(c, s, Ruido.sangre, 1);
        _llamas(c, s, const Color(0xFFFF8A1F), .72);
        _llamas(c, s, _amarillo, .45);
      case 'carreras':
        final w = s.width;
        c.drawRect(
          Rect.fromLTWH(w * .34, 0, w * .32, s.height),
          Paint()..color = Ruido.fotocopia,
        );
        c.drawRect(
          Rect.fromLTWH(w * .39, 0, w * .22, s.height),
          Paint()..color = Ruido.sangre,
        );
      case 'peligro':
        final ancho = s.width / 4;
        final negro = Paint()..color = Ruido.negro;
        for (var x = -s.height; x < s.width + s.height; x += ancho * 2) {
          c.drawPath(
            Path()
              ..moveTo(x, s.height)
              ..lineTo(x + ancho, s.height)
              ..lineTo(x + ancho + s.height, 0)
              ..lineTo(x + s.height, 0)
              ..close(),
            negro,
          );
        }
      case 'negro':
        _puntos(c, s, azar, 160, Colors.white.withValues(alpha: .04));
      default:
        // Fotocopia y Sangre: grano de copiadora.
        _puntos(c, s, azar, 160, Colors.black.withValues(alpha: .08));
    }
  }

  /// Cuatro remaches en las esquinas.
  static void _remaches(Canvas c, Size s) {
    final m = s.width * .09, rad = s.width * .035;
    for (final o in [
      Offset(m, m),
      Offset(s.width - m, m),
      Offset(m, s.height - m),
      Offset(s.width - m, s.height - m),
    ]) {
      c.drawCircle(o, rad, Paint()..color = const Color(0xFF2A2C2E));
      c.drawCircle(
        o - Offset(rad * .25, rad * .25),
        rad * .6,
        Paint()..color = const Color(0xFFD8DBDE),
      );
    }
  }

  static void _puntos(Canvas c, Size s, Random azar, int n, Color color) {
    final pa = Paint()..color = color;
    for (var i = 0; i < n; i++) {
      c.drawCircle(
        Offset(azar.nextDouble() * s.width, azar.nextDouble() * s.height),
        max(.4, s.width / 250) * (1 + azar.nextDouble()),
        pa,
      );
    }
  }

  static void _punteado(Canvas c, Rect r, Paint pa, double largo) {
    void linea(Offset a, Offset b) {
      final d = (b - a).distance;
      final dir = (b - a) / d;
      for (var t = 0.0; t < d; t += largo * 2) {
        c.drawLine(a + dir * t, a + dir * min(t + largo, d), pa);
      }
    }

    linea(r.topLeft, r.topRight);
    linea(r.topRight, r.bottomRight);
    linea(r.bottomRight, r.bottomLeft);
    linea(r.bottomLeft, r.topLeft);
  }

  /// Lenguas de fuego desde abajo; `escala` < 1 dibuja la capa interior, más baja.
  static void _llamas(Canvas c, Size s, Color color, double escala) {
    const alturas = [.55, .8, .45, .95, .6, .75, .5];
    final w = s.width / alturas.length;
    final path = Path()..moveTo(0, s.height);
    for (var i = 0; i < alturas.length; i++) {
      final x = i * w;
      final pico = s.height - s.height * .62 * alturas[i] * escala;
      path
        ..quadraticBezierTo(
          x + w * .1,
          pico + (s.height - pico) * .4,
          x + w * .55,
          pico,
        )
        ..quadraticBezierTo(
          x + w * .45,
          s.height - (s.height - pico) * .3,
          x + w,
          s.height - (s.height - pico) * .15,
        );
    }
    path
      ..lineTo(s.width, s.height)
      ..close();
    c.drawPath(path, Paint()..color = color);
  }

  @override
  bool shouldRepaint(_Pintor old) => old.p.id != p.id;
}
