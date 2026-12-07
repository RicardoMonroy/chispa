#!/usr/bin/env python3
"""Genera el isotipo y los íconos de Chispa para cada plataforma.

Fuente única: los trazos de la tilde (mockup de identidad, "A · Ruido").
Requiere rsvg-convert y ImageMagick (magick). Uso: python3 tool/marca.py [Anton-Regular.ttf]
Con la fuente Anton (OFL, Google Fonts) también genera los logotipos, con el texto convertido a trazos.
"""
import subprocess
import sys
from pathlib import Path

RAIZ = Path(__file__).resolve().parent.parent
MARCA = RAIZ / "assets/marca"
RES = RAIZ / "android/app/src/main/res"

NEGRO, SANGRE, BORDE = "#0B0B0B", "#FF4A3D", "#2A2A28"
TILDE = "M14 46 C 26 16, 46 14, 62 34 S 96 52, 108 24"
DESTELLO = "M116 16 L 126 6 M 120 28 L 134 26 M 104 10 L 106 0"
# Caja visible de los trazos (con grosor), en coordenadas del dibujo.
CX, CY, ANCHO = 72.25, 24.75, 129.5


def trazos(color, destellos=True, grosor=13):
    t = f'<path d="{TILDE}" fill="none" stroke="{color}" stroke-width="{grosor}" stroke-linecap="round"/>'
    if destellos:
        t += f'<path d="{DESTELLO}" stroke="{color}" stroke-width="6" stroke-linecap="round"/>'
    return t


def colocado(cx, cy, ancho, color, **kw):
    """Los trazos centrados en (cx, cy) con el ancho visible dado."""
    s = ancho / ANCHO
    return f'<g transform="translate({cx - CX * s:.2f} {cy - CY * s:.2f}) scale({s:.4f})">{trazos(color, **kw)}</g>'


def svg(cuerpo, vb="0 0 1024 1024", w=1024, h=1024):
    return f'<svg xmlns="http://www.w3.org/2000/svg" viewBox="{vb}" width="{w}" height="{h}">{cuerpo}</svg>\n'


def icono(lado, radio, destellos=True, grosor=13):
    """Cuadro Negro redondeado de `lado` px centrado en 1024; la tilde ocupa ~64 % del ancho, como en el mockup."""
    o = (1024 - lado) / 2
    caja = f'<rect x="{o}" y="{o}" width="{lado}" height="{lado}" rx="{radio}" fill="{NEGRO}" stroke="{BORDE}" stroke-width="{lado / 170:.1f}"/>'
    return svg(caja + colocado(512, 512, lado * 0.64, SANGRE, destellos=destellos, grosor=grosor))


def png(src, dst, px):
    dst.parent.mkdir(parents=True, exist_ok=True)
    subprocess.run(["rsvg-convert", "-w", str(px), "-h", str(px), str(src), "-o", str(dst)], check=True)


def texto(fuente, cadena, alto, espacio=0.01):
    """`cadena` en Anton como un solo path; `alto` = altura de mayúscula en px. Devuelve (d, ancho)."""
    from fontTools.pens.svgPathPen import SVGPathPen
    from fontTools.pens.transformPen import TransformPen
    from fontTools.ttLib import TTFont

    f = TTFont(fuente)
    glifos, cmap = f.getGlyphSet(), f.getBestCmap()
    k = alto / f["OS/2"].sCapHeight
    pen, x = SVGPathPen(glifos), 0.0
    for c in cadena:
        g = glifos[cmap[ord(c)]]
        g.draw(TransformPen(pen, (k, 0, 0, -k, x, alto)))  # invierte y: la base queda en y = alto
        x += g.width * k + alto * espacio
    return pen.getCommands(), x - alto * espacio


def logotipos(fuente):
    d, w = texto(fuente, "CHISPA", 100)
    # Cinta: CHISPA en Negro sobre Sangre, girada -2°. Se lee en fondo claro y oscuro.
    pw, ph = 34, 26
    cw, ch = w + 2 * pw, 100 + 2 * ph
    cinta = (f'<g transform="rotate(-2 {cw / 2 + 10:.1f} {ch / 2 + 14:.1f})">'
             f'<rect x="10" y="14" width="{cw:.1f}" height="{ch}" fill="{SANGRE}"/>'
             f'<path transform="translate({10 + pw} {14 + ph})" fill="{NEGRO}" d="{d}"/></g>')
    (MARCA / "logo.svg").write_text(svg(cinta, vb=f"0 0 {cw + 20:.0f} {ch + 28:.0f}", w=round(cw + 20), h=ch + 28))
    # Para fondo oscuro: isotipo + CHISPA en Fotocopia, como la portada del mockup.
    iso_w = 150
    cuerpo = colocado(iso_w / 2 + 6, 62, iso_w, SANGRE) + f'<path transform="translate({iso_w + 40} 12)" fill="#F1EDE4" d="{d}"/>'
    ancho = iso_w + 40 + w + 6
    (MARCA / "logo-oscuro.svg").write_text(svg(cuerpo, vb=f"0 0 {ancho:.0f} 124", w=round(ancho), h=124))


def main():
    MARCA.mkdir(parents=True, exist_ok=True)
    (MARCA / "isotipo.svg").write_text(svg(trazos(SANGRE), vb="0 -6 144 66", w=288, h=132))
    (MARCA / "icono.svg").write_text(icono(1024, 228))
    (MARCA / "icono-macos.svg").write_text(icono(824, 185))  # guía de Apple: cuadro de 824 en lienzo de 1024
    png(MARCA / "icono.svg", MARCA / "icono-512.png", 512)  # para empaquetar en Linux (.desktop, Flathub)

    # Android antiguo (< 8.0): PNG por densidad.
    for carpeta, px in {"mdpi": 48, "hdpi": 72, "xhdpi": 96, "xxhdpi": 144, "xxxhdpi": 192}.items():
        png(MARCA / "icono.svg", RES / f"mipmap-{carpeta}/ic_launcher.png", px)

    # Android 8+: ícono adaptable vectorial (capa de 108 dp; zona segura: círculo de 66 dp).
    s = 46 / ANCHO
    grupo = (f'<group android:translateX="{54 - CX * s:.2f}" android:translateY="{54 - CY * s:.2f}" '
             f'android:scaleX="{s:.4f}" android:scaleY="{s:.4f}">\n'
             f'        <path android:pathData="{TILDE}" android:strokeColor="{SANGRE}" android:strokeWidth="13" android:strokeLineCap="round"/>\n'
             f'        <path android:pathData="{DESTELLO}" android:strokeColor="{SANGRE}" android:strokeWidth="6" android:strokeLineCap="round"/>\n'
             '    </group>')
    (RES / "drawable/ic_launcher_foreground.xml").write_text(
        '<?xml version="1.0" encoding="utf-8"?>\n<!-- Generado por tool/marca.py -->\n'
        '<vector xmlns:android="http://schemas.android.com/apk/res/android"\n'
        '    android:width="108dp" android:height="108dp" android:viewportWidth="108" android:viewportHeight="108">\n'
        f'    {grupo}\n</vector>\n')
    (RES / "mipmap-anydpi-v26").mkdir(exist_ok=True)
    (RES / "mipmap-anydpi-v26/ic_launcher.xml").write_text(
        '<?xml version="1.0" encoding="utf-8"?>\n<!-- Generado por tool/marca.py -->\n'
        '<adaptive-icon xmlns:android="http://schemas.android.com/apk/res/android">\n'
        '    <background android:drawable="@color/negro"/>\n'
        '    <foreground android:drawable="@drawable/ic_launcher_foreground"/>\n'
        '    <monochrome android:drawable="@drawable/ic_launcher_foreground"/>\n'
        '</adaptive-icon>\n')

    # macOS
    for px in (16, 32, 64, 128, 256, 512, 1024):
        png(MARCA / "icono-macos.svg", RAIZ / f"macos/Runner/Assets.xcassets/AppIcon.appiconset/app_icon_{px}.png", px)

    # Windows: .ico con varios tamaños; los chicos sin destellos (regla del mockup: < 48 px).
    tmp = MARCA / ".tmp"
    tmp.mkdir(exist_ok=True)
    (tmp / "chico.svg").write_text(icono(1024, 228, destellos=False, grosor=18))
    capas = []
    for px in (16, 24, 32, 48, 64, 128, 256):
        dst = tmp / f"{px}.png"
        png(tmp / ("chico.svg" if px < 48 else "../icono.svg"), dst, px)
        capas.append(str(dst))
    subprocess.run(["magick", *capas, str(RAIZ / "windows/runner/resources/app_icon.ico")], check=True)
    for f in tmp.iterdir():
        f.unlink()
    tmp.rmdir()

    if len(sys.argv) > 1:
        logotipos(sys.argv[1])


if __name__ == "__main__":
    main()
