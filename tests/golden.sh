#!/usr/bin/env bash
# Save every stage's output for every .pcd file into $1.
set -u
OUT=$1; P=build/pascade
mkdir -p "$OUT"
for f in examples/*.pcd tests/ok/*.pcd tests/err/*.pcd tests/note/*.pcd; do
  n=$(echo "$f" | tr / _)
  for stage in tokens ast check js; do
    $P $stage "$f" > "$OUT/$n.$stage" 2>&1; echo "exit $?" >> "$OUT/$n.$stage"
  done
  $P build "$f" -o "$OUT/$n.html" > /dev/null 2>&1; echo "exit $?" > "$OUT/$n.build"
done
