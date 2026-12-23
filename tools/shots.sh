#!/bin/bash
# 拍宣传图，只有演示数据：tools/shots.sh 应用 墙纸.jpg 输出目录。拍的时候别动鼠标，约 20 秒
set -uo pipefail; mkdir -p "$3"; O="$(cd "$3" && pwd)"; open -n "$1" --args -demo fake -ability.fold NO -size 260 -shots "$O" -wall "$2"
for _ in $(seq 280); do for a in "$O"/*.ask; do [ -e "$a" ] || continue; n="${a%.ask}"; [ -e "$n.png" ] || screencapture -x -R"$(cat "$a")" "$n.png"; done; [ -e "$O/alert9.png" ] && break; sleep 0.1; done
