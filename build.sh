#!/bin/bash
# 编译出 build/布偶猫.app。只需要 Xcode 命令行工具，没有第三方依赖
set -euo pipefail
full() { (cd "$1" && pwd); }; HERE="$(full "$(dirname "$0")")"; KIT="$HERE/Cat"; CAT="$HERE/Cat/data"; cd "$HERE"; [ -s "$CAT/ragdoll.bin" ] || tools/get-cat.sh
SRC="${SRC:-}"; A="${APP:-build/布偶猫.app}"      # SRC、APP 给测试小壳用：换主程序、换输出位置
[ -n "$SRC" ] || { [ -f Sources/main.swift ] || { echo "还缺 Sources/main.swift"; exit 1; }; SRC="$(printf '%s\n' Sources/*.swift)"; }
for f in ragdoll.bin ragdoll.json rig.bin rig.json blink.bin; do [ -s "$CAT/$f" ] || { echo "缺猫的文件：$CAT/$f"; exit 1; }; done
case "$A" in *?.app) ;; *) echo "APP 要以 .app 结尾"; exit 1;; esac
OUT="$A"; A="${OUT%.app}.new.app"; trap 'rm -rf "${A:?}"' EXIT      # 先在旁边编好再换上，失败时旧的还在
rm -rf "${A:?}"; mkdir -p "$A/Contents/MacOS" "$A/Contents/Resources/cat"
IFS=$'\n'; set -f
swiftc -O -file-prefix-map "$HERE=." -swift-version 5 -target arm64-apple-macosx14.0 "$KIT/CatModel.swift" "$KIT/CatRig.swift" $SRC -o "$A/Contents/MacOS/RagdollPet"
set +f; unset IFS; strip -Sx "$A/Contents/MacOS/RagdollPet" 2>/dev/null
cp Resources/AppIcon.icns Resources/bar.png "$A/Contents/Resources/"
for f in ragdoll.bin ragdoll.json rig.bin rig.json blink.bin; do cp "$CAT/$f" "$A/Contents/Resources/cat/"; done
cat > "$A/Contents/Info.plist" <<P
<?xml version="1.0" encoding="UTF-8"?><!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd"><plist version="1.0"><dict>
<key>CFBundleExecutable</key><string>RagdollPet</string><key>CFBundleIdentifier</key><string>${BUNDLE_ID:-local.ragdoll.pet}</string><key>CFBundleName</key><string>布偶猫</string><key>CFBundleDisplayName</key><string>布偶猫</string>
<key>CFBundleDevelopmentRegion</key><string>zh_CN</string><key>CFBundlePackageType</key><string>APPL</string><key>CFBundleShortVersionString</key><string>${VERSION:-1.0.0}</string><key>CFBundleVersion</key><string>1</string><key>CFBundleIconFile</key><string>AppIcon</string><key>LSMinimumSystemVersion</key><string>14.0</string><key>LSUIElement</key><true/><key>NSHighResolutionCapable</key><true/>
<key>CFBundleURLTypes</key><array><dict><key>CFBundleURLName</key><string>${BUNDLE_ID:-local.ragdoll.pet}</string><key>CFBundleURLSchemes</key><array><string>${URL_SCHEME:-ragdoll}</string></array></dict></array>
<key>SCNDisableLinearSpaceRendering</key><true/><key>LSEnvironment</key><dict><key>MallocLargeCache</key><string>0</string></dict></dict></plist>
P
plutil -lint -s "$A/Contents/Info.plist"; codesign --force -s - "$A" 2>/dev/null; codesign --verify --strict "$A"; rm -rf "${OUT:?}"; mv "$A" "$OUT"; echo "好了：$OUT"
