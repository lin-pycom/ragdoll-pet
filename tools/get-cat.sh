#!/bin/bash
# 取猫的模型数据。它只随应用发布（见 CREDITS.md），所以从最新的安装包里拿；也可以指定一个已有的应用：tools/get-cat.sh 布偶猫.app
set -euo pipefail; [ $# -gt 0 ] && A="$(cd "$1" && pwd)" || A=; cd "$(dirname "$0")/.."; T="$(mktemp -d)"
if [ -z "$A" ]; then echo "正在下载安装包，约 80 MB…"; curl -fL --progress-bar -o "$T/app.zip" https://github.com/lin-pycom/ragdoll-pet/releases/latest/download/RagdollPet.zip; ditto -xk "$T/app.zip" "$T/app"; A="$(find "$T/app" -maxdepth 2 -name '*.app' | head -1)"; fi
[ -s "$A/Contents/Resources/cat/ragdoll.bin" ] || { echo "这个应用里没有猫的数据"; exit 1; }
mkdir -p Cat/data; cp "$A"/Contents/Resources/cat/* Cat/data/; echo "好了：Cat/data"
