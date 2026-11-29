#!/usr/bin/env bash
# Builds the launcher pack and the install kit players unzip once:
#   VoxelForest/VoxelForest.exe (stock Godot for Windows, renamed) + VoxelForest.pck (this launcher) + README.txt
# Godot loads VoxelForest.pck automatically because it sits next to VoxelForest.exe with the same name.
#   tools/make_kit.sh <godot-linux> <out dir> [godot version, default 4.7.2]
set -euo pipefail
G="$1"; OUT="$(mkdir -p "$2" && cd "$2" && pwd)"; V="${3:-4.7.2}"
SRC="$(cd "$(dirname "$0")/.." && pwd)"
TMP="$(mktemp -d)"; trap 'rm -rf -- "$TMP"' EXIT
"$G" --headless --path "$SRC" --import >/dev/null 2>&1 || true
"$G" --headless --path "$SRC" --export-pack Launcher "$OUT/launcher.pck" >/dev/null 2>&1
test -s "$OUT/launcher.pck"
mkdir -p "$TMP/VoxelForest"
cp "$OUT/launcher.pck" "$TMP/VoxelForest/VoxelForest.pck"
curl -sSLo "$TMP/w.zip" "https://github.com/godotengine/godot-builds/releases/download/$V-stable/Godot_v$V-stable_win64.exe.zip"
unzip -q -o "$TMP/w.zip" -d "$TMP/w"
mv "$TMP"/w/Godot_v*_win64.exe "$TMP/VoxelForest/VoxelForest.exe"
cp "$SRC/tools/kit_readme.txt" "$TMP/VoxelForest/README.txt"
rm -f "$OUT/VoxelForest-Launcher.zip"
(cd "$TMP" && zip -q -r -9 "$OUT/VoxelForest-Launcher.zip" VoxelForest)
echo "kit: $OUT/VoxelForest-Launcher.zip, pack: $OUT/launcher.pck"
