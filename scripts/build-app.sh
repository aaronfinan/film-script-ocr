#!/bin/zsh
# Builds "Film Script OCR.app" into ./build.
# Usage: scripts/build-app.sh [--install]   (--install also copies it to /Applications)
set -euo pipefail
cd "$(dirname "$0")/.."
swift build -c release --product FilmScriptOCR
APP="build/Film Script OCR.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp .build/release/FilmScriptOCR "$APP/Contents/MacOS/"
cp Resources/Info.plist "$APP/Contents/"
# VERSION (e.g. 0.1.12) and BUILD (e.g. 12) are set by scripts/release.sh.
if [[ -n "${VERSION:-}" ]]; then
  /usr/libexec/PlistBuddy -c "Set :CFBundleShortVersionString $VERSION" "$APP/Contents/Info.plist"
  /usr/libexec/PlistBuddy -c "Set :CFBundleVersion ${BUILD:-1}" "$APP/Contents/Info.plist"
fi
# Redraw the icon when its script has changed.
if [[ ! -f build/AppIcon.icns || scripts/make-icon.swift -nt build/AppIcon.icns ]]; then
  rm -rf build/AppIcon.iconset
  swift scripts/make-icon.swift build/AppIcon.iconset
  iconutil -c icns build/AppIcon.iconset -o build/AppIcon.icns
  rm -rf build/AppIcon.iconset
fi
cp build/AppIcon.icns "$APP/Contents/Resources/"
codesign --force --sign - "$APP"
echo "Built $APP"
if [[ "${1:-}" == "--install" ]]; then
  rm -rf "/Applications/Film Script OCR.app"
  cp -R "$APP" /Applications/
  echo "Installed to /Applications"
fi
