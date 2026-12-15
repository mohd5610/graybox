#!/usr/bin/env bash
# Open the project in the Godot editor (the "Roblox Studio" equivalent).
# Note: the arena/people are built by code, so the 3D viewport only shows the
# root node. Use play.sh and press V to fly around the live game instead.
set -euo pipefail
cd "$(dirname "$0")"
GODOT="${GODOT:-$HOME/.local/bin/godot}"
exec "$GODOT" --editor --path . "$@"
