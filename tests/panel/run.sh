#!/bin/bash
# 面板自测：./run.sh 图片输出目录。跑完自己退出
set -uo pipefail; cd "$(dirname "$0")/../.."; O="${1:?要给输出目录}"; mkdir -p "$O"; O="$(cd "$O" && pwd)"; L="${TMPDIR:-/tmp}/ragdoll-panel-test.lock"
export SRC="$(printf '%s\n' Sources/Stage.swift Sources/Server.swift Sources/Detail.swift Sources/Side.swift Sources/Icons.swift Sources/Panel.swift tests/panel/main.swift)" APP="$O/panel-test.app" BUNDLE_ID=local.ragdoll.pet.paneltest
./build.sh || exit 1
until mkdir "$L" 2>/dev/null; do [ -n "$(find "$L" -maxdepth 0 -mmin +2 2>/dev/null)" ] && rmdir "$L" 2>/dev/null; sleep 1; done
MallocLargeCache=0 "$APP/Contents/MacOS/RagdollPet" -out "$O" & P=$!; (sleep 60; kill $P 2>/dev/null) & W=$!
trap 'kill $P $W 2>/dev/null; rmdir "$L" 2>/dev/null; defaults delete local.ragdoll.pet.paneltest 2>/dev/null' EXIT; wait $P
