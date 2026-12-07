#!/usr/bin/env bash
# Instala Chispa para el usuario actual, sin sudo: la app en ~/.local/share/chispa-app,
# el lanzador (.desktop), el ícono y el comando `chispa` en ~/.local/bin.
# Desinstalar: tool/instalar-linux.sh --quitar
set -euo pipefail
cd "$(dirname "$0")/.."

datos="${XDG_DATA_HOME:-$HOME/.local/share}"
app="$datos/chispa-app" # no confundir con $datos/chispa, donde viven los modelos de Whisper
id=mx.tildea.chispa
lanzador="$datos/applications/$id.desktop"

if [[ "${1:-}" == "--quitar" ]]; then
  rm -rf "$app"
  rm -f "$lanzador" "$HOME/.local/bin/chispa" \
    "$datos/icons/hicolor/512x512/apps/$id.png" \
    "$datos/icons/hicolor/scalable/apps/$id.svg"
  echo "Chispa desinstalada (tus notas no se tocan)."
  exit 0
fi

flutter build linux --release
rm -rf "$app"
mkdir -p "$app" "$HOME/.local/bin" "$datos/applications"
cp -r build/linux/x64/release/bundle/. "$app/"
install -Dm644 assets/marca/icono-512.png "$datos/icons/hicolor/512x512/apps/$id.png"
install -Dm644 assets/marca/icono.svg "$datos/icons/hicolor/scalable/apps/$id.svg"
ln -sf "$app/chispa" "$HOME/.local/bin/chispa"

# StartupWMClass = APPLICATION_ID de linux/CMakeLists.txt: así la ventana toma el ícono del lanzador.
cat > "$lanzador" <<DESKTOP
[Desktop Entry]
Type=Application
Name=Chispa
GenericName=Notas e ideas
Comment=Captura ideas con voz, texto o a mano
Exec=$app/chispa
Icon=$id
Terminal=false
Categories=Office;
Keywords=notas;ideas;markdown;dictado;
StartupWMClass=$id
DESKTOP

update-desktop-database "$datos/applications" 2>/dev/null || true
gtk-update-icon-cache -q -t "$datos/icons/hicolor" 2>/dev/null || true
echo "Chispa instalada: búscala en el lanzador o ejecuta 'chispa'."
