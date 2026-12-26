#!/bin/bash
set -euo pipefail
ROOT="$(cd "$(dirname "$0")" && pwd)"
APP="${1:-$HOME/Applications/GateSwitch.app}"
SDK="$(xcrun --sdk macosx --show-sdk-path)"

if [[ "$APP" == "$HOME/Applications/GateSwitch.app" ]] && pgrep -x GateSwitch >/dev/null 2>&1; then
  echo '请先退出 GateSwitch，再覆盖安装。' >&2
  exit 1
fi

if [[ ! -f "$ROOT/AppIcon.icns" ]]; then
  iconutil -c icns "$ROOT/AppIcon.iconset" -o "$ROOT/AppIcon.icns"
fi

mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
TEMP="$(mktemp -d -t gateswitch-universal)"
trap 'rm -rf "$TEMP"' EXIT
for arch in arm64 x86_64; do
  swiftc -parse-as-library -O \
    -target "$arch-apple-macosx13.0" \
    -sdk "$SDK" \
    -framework SwiftUI -framework AppKit -framework Network -framework Carbon \
    -o "$TEMP/$arch" \
    "$ROOT/NetworkPolicy.swift" "$ROOT/Profiles.swift" "$ROOT/Dashboard.swift" "$ROOT/GateSwitch.swift"
done
xcrun lipo -create "$TEMP/arm64" "$TEMP/x86_64" -output "$APP/Contents/MacOS/GateSwitch"
xcrun lipo "$APP/Contents/MacOS/GateSwitch" -verify_arch arm64 x86_64
cp "$ROOT/Info.plist" "$APP/Contents/Info.plist"
cp "$ROOT/helper/soft-router-toggle" "$APP/Contents/Resources/soft-router-toggle"
cp "$ROOT/AppIcon.icns" "$APP/Contents/Resources/AppIcon.icns"
chmod 755 "$APP/Contents/MacOS/GateSwitch" "$APP/Contents/Resources/soft-router-toggle"
printf 'APPL????' > "$APP/Contents/PkgInfo"
codesign --force --deep --sign - "$APP"
xattr -cr "$APP" 2>/dev/null || true

codesign --verify --strict "$APP"

echo "Built $APP"
