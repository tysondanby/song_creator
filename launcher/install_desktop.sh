#!/usr/bin/env bash
# Installs a "Song Studio" launcher into the applications menu (and the Desktop if present).
set -euo pipefail
ROOT="$(cd "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")/.." && pwd)"
chmod +x "$ROOT/launcher/SongStudio.sh"
out="${XDG_DATA_HOME:-$HOME/.local/share}/applications"
mkdir -p "$out"
sed "s|@ROOT@|$ROOT|g" "$ROOT/launcher/SongStudio.desktop.template" > "$out/song-studio.desktop"
chmod +x "$out/song-studio.desktop"
echo "Installed $out/song-studio.desktop"
DESK="$(xdg-user-dir DESKTOP 2>/dev/null || echo "$HOME/Desktop")"
if [ -d "$DESK" ]; then
  cp "$out/song-studio.desktop" "$DESK/Song Studio.desktop"; chmod +x "$DESK/Song Studio.desktop"
  command -v gio >/dev/null && gio set "$DESK/Song Studio.desktop" metadata::trusted true 2>/dev/null || true
  echo "Copied to $DESK (right-click → Allow Launching if the icon is greyed out)"
fi
