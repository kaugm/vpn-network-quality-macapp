#!/bin/zsh
# Builds NetQualityBar.app (release, arm64) into ./build and ad-hoc signs it.
# Usage: ./build.sh            build only
#        ./build.sh --install  also copy to /Applications and launch
set -euo pipefail
cd "$(dirname "$0")"

swift run -c release SelfTest
swift build -c release --product NetQualityBar

APP=build/NetQualityBar.app
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp .build/release/NetQualityBar "$APP/Contents/MacOS/"
cp Resources/Info.plist "$APP/Contents/"
cp Resources/AppIcon.icns "$APP/Contents/Resources/"
codesign --force --sign - "$APP"
echo "Built $APP"

if [[ "${1:-}" == "--install" ]]; then
    pkill -x NetQualityBar 2>/dev/null || true
    rm -rf /Applications/NetQualityBar.app
    cp -R "$APP" /Applications/
    open /Applications/NetQualityBar.app
    echo "Installed and launched /Applications/NetQualityBar.app"
fi
