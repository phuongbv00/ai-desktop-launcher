#!/usr/bin/env bash
# Build "AI Desktop Launcher.app".  Dùng:  ./build.sh            (chỉ build vào ./build)
#                                  ./build.sh --install  (build + cài vào ~/Applications + mở)
set -euo pipefail
cd "$(dirname "$0")"

APP="AI Desktop Launcher.app"
EXE="AIDesktopLauncher"
OUT="build/$APP"
OLD_APP="claudex-desktop-mac-profile.app"   # tên cũ, gỡ khi cài

command -v swiftc >/dev/null || { echo "Cần Xcode Command Line Tools: xcode-select --install"; exit 1; }

rm -rf build
mkdir -p "$OUT/Contents/MacOS" "$OUT/Contents/Resources"

echo "→ Compile..."
swiftc -O -swift-version 5 -parse-as-library \
  -target "$(uname -m)-apple-macos13.0" \
  Sources/AIDesktopLauncher.swift \
  -o "$OUT/Contents/MacOS/$EXE"

cp Info.plist "$OUT/Contents/Info.plist"

echo "→ Icon..."
cp Assets/MenuBarIcon.png Assets/MenuBarIcon@2x.png "$OUT/Contents/Resources/"
if command -v iconutil >/dev/null && iconutil -c icns Assets/AppIcon.iconset -o "$OUT/Contents/Resources/AppIcon.icns" 2>/dev/null; then
  :
else
  cp Assets/AppIcon.icns "$OUT/Contents/Resources/AppIcon.icns"
fi
codesign --force --sign - "$OUT" >/dev/null
echo "→ Đã build: $(pwd)/$OUT"

if [[ "${1:-}" == "--install" ]]; then
  mkdir -p "$HOME/Applications"
  pkill -f "Contents/MacOS/$EXE" 2>/dev/null || true
  pkill -f "Contents/MacOS/claudex-desktop-mac-profile" 2>/dev/null || true
  rm -rf "$HOME/Applications/$OLD_APP"
  rm -rf "$HOME/Applications/$APP"
  cp -R "$OUT" "$HOME/Applications/"
  touch "$HOME/Applications/$APP"
  open "$HOME/Applications/$APP"
  echo "→ Đã cài vào ~/Applications và mở. Icon nằm trên thanh menu."
fi
