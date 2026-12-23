#!/bin/bash
# 编译并运行脑子和气泡的测试，不加载猫模型。用法：run.sh [出图目录]
set -euo pipefail; cd "$(dirname "$0")/../.."; T="$(mktemp -d)"; trap 'rm -rf "$T"' EXIT; OUT="${1:-$T/out}"; mkdir -p "$OUT"
swiftc -O -swift-version 5 -target arm64-apple-macosx14.0 Sources/Brain.swift Sources/Bubble.swift Sources/Server.swift Sources/Detail.swift Cat/CatRig.swift Cat/CatModel.swift tests/brain/main.swift -o "$T/brain-test"
"$T/brain-test" "$OUT"
