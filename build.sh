#!/usr/bin/env bash
# Build the Linux and Web releases into build/.
set -euo pipefail
cd "$(dirname "$0")"
GODOT="${GODOT:-$HOME/.local/bin/godot}"
mkdir -p build/linux build/web
"$GODOT" --headless --path . --export-release "Linux" build/linux/graybox.x86_64
"$GODOT" --headless --path . --export-release "Web" build/web/index.html
echo "Linux: build/linux/graybox.x86_64"
echo "Web:   build/web/ (serve with any static server, e.g. python3 -m http.server -d build/web)"
