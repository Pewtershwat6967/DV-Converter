#!/bin/bash
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
APP_PATH="${1:-$ROOT/build/DV Converter.app}"
mkdir -p "$APP_PATH/Contents/MacOS" "$APP_PATH/Contents/Resources"
cp "$ROOT/packaging/Info.plist" "$APP_PATH/Contents/Info.plist"
xcrun swiftc -parse-as-library -target arm64-apple-macosx13.0 -module-cache-path "$ROOT/build/ModuleCache" -O \
  -framework SwiftUI -framework AppKit -framework AVFoundation -framework VideoToolbox -framework Metal \
  "$ROOT/Sources/DolbyPQConverter.swift" \
  -o "$APP_PATH/Contents/MacOS/DolbyPQConverter"
ICON_INFO="$APP_PATH/Contents/Resources/icon-build-info.plist"
xcrun actool "$ROOT/Assets/AppIcon.icon" --compile "$APP_PATH/Contents/Resources" \
  --output-format human-readable-text --notices --warnings --errors \
  --output-partial-info-plist "$ICON_INFO" --app-icon AppIcon \
  --include-all-app-icons --enable-on-demand-resources NO --development-region en \
  --target-device mac --minimum-deployment-target 13.0 --platform macosx
rm -f "$ICON_INFO"
cp -R "$ROOT/Resources/en.lproj" "$APP_PATH/Contents/Resources/"
cp -R "$ROOT/Resources/zh-Hans.lproj" "$APP_PATH/Contents/Resources/"
cp "$ROOT/OpenSourceNotices.txt" "$APP_PATH/Contents/Resources/OpenSourceNotices.txt"
codesign --force --deep --sign - --timestamp=none "$APP_PATH"
echo "Built $APP_PATH"
