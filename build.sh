#!/usr/bin/env bash
# Build "AI Desktop Launcher.app".  Usage:  ./build.sh            (build into ./build only)
#                                   ./build.sh --install  (build + install to ~/Applications + open)
set -euo pipefail
cd "$(dirname "$0")"

APP="AI Desktop Launcher.app"
EXE="AIDesktopLauncher"
OUT="build/$APP"
OLD_APP="claudex-desktop-mac-profile.app"   # old name, removed on install

command -v swiftc >/dev/null || { echo "Xcode Command Line Tools required: xcode-select --install"; exit 1; }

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
echo "→ Built: $(pwd)/$OUT"

if [[ "${1:-}" == "--install" ]]; then
  mkdir -p "$HOME/Applications"
  pkill -f "Contents/MacOS/$EXE" 2>/dev/null || true
  pkill -f "Contents/MacOS/claudex-desktop-mac-profile" 2>/dev/null || true
  rm -rf "$HOME/Applications/$OLD_APP"
  rm -rf "$HOME/Applications/$APP"
  cp -R "$OUT" "$HOME/Applications/"
  touch "$HOME/Applications/$APP"
  open "$HOME/Applications/$APP"
  echo "→ Installed to ~/Applications and opened. Look for the icon in the menu bar."
fi
