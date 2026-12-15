#!/usr/bin/env bash
# Play GRAYBOX from source.
set -euo pipefail
cd "$(dirname "$0")"
GODOT="${GODOT:-$HOME/.local/bin/godot}"
exec "$GODOT" --path . "$@"
