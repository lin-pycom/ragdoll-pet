#!/bin/bash
# 改过猫的模型后，把新版本拿过来：tools/sync-cat.sh 模型目录（里面要有 kit/ 和 out/）
set -euo pipefail; S="$(cd "${1:?要给模型目录}" && pwd)"; cd "$(dirname "$0")/.."; mkdir -p Cat/data
cp "$S/kit/CatModel.swift" "$S/kit/CatRig.swift" Cat/; for f in ragdoll.bin ragdoll.json rig.bin rig.json blink.bin; do cp "$S/out/$f" Cat/data/; done; echo "好了：Cat/ 已更新"
