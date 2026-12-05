#!/bin/sh
# Mock pictures of the TankList window, rendered without the WoW client (no agent starts it).
# Each state on a dark and a bright game background. Needs lua or luajit and ImageMagick 7.
# Usage from the repo root: TankList/tests/render_mock.sh [out_dir]  (default build/tanklist-mock)
set -eu
OUT=${1:-build/tanklist-mock}
LUA=$(command -v luajit || command -v lua)
mkdir -p "$OUT/mvg"
"$LUA" TankList/tests/render_mock.lua TankList "$OUT/mvg" deDE > "$OUT/mvg/sizes.txt"
while read -r name w h; do
  for bg in dunkel hell; do
    if [ "$bg" = dunkel ]; then colours='#262c33-#07090b'; else colours='#f4efe2-#bdb59c'; fi
    magick -seed 7 -size "${w%.*}x${h%.*}" "plasma:$colours" -blur 0x6 -modulate 100,18 \
      -draw "@$OUT/mvg/$name.mvg" "$OUT/$name-$bg.png"
  done
done < "$OUT/mvg/sizes.txt"
rm -r "$OUT/mvg"
ls "$OUT"
