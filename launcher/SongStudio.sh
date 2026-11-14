#!/usr/bin/env bash
# Song Studio launcher (Linux). Double-click, or run from a terminal.
# Needs Julia (https://github.com/JuliaLang/juliaup). First run installs packages (a few minutes).
set -euo pipefail
ROOT="$(cd "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")/.." && pwd)"
cd "$ROOT"

pause() { if [ -t 0 ]; then read -rp "Press Enter to close…" _; else sleep 8; fi; }

if ! command -v julia >/dev/null 2>&1; then
  for c in "$HOME/.juliaup/bin/julia" "$HOME/.local/bin/julia" /usr/local/bin/julia; do
    [ -x "$c" ] && export PATH="$(dirname "$c"):$PATH" && break
  done
fi
if ! command -v julia >/dev/null 2>&1; then
  echo "Julia was not found. Install it with:  curl -fsSL https://install.julialang.org | sh"
  pause; exit 1
fi
if ! command -v claude >/dev/null 2>&1; then
  echo "Note: the 'claude' CLI was not found; AI generation needs it (or a local LLM, see Settings in the app)."
fi

STAMP="$ROOT/gui/.instantiated"
if [ ! -f "$STAMP" ] || [ "$ROOT/gui/Manifest.toml" -nt "$STAMP" ]; then
  echo "First run: installing packages — this takes a few minutes…"
  julia --project=gui -e 'using Pkg; Pkg.instantiate(); Pkg.precompile()'
  touch "$STAMP"
fi

echo "Starting Song Studio…"
julia --project=gui -t auto gui/studio.jl "$@" || { echo "Song Studio exited with an error."; pause; exit 1; }
