#!/bin/bash
# Compila AIUsageBar.app em ./build. `./build.sh --install` também copia para ~/Applications.
set -euo pipefail
cd "$(dirname "$0")"

swift build -c release
BIN="$(swift build -c release --show-bin-path)/AIUsageBar"

APP=build/AIUsageBar.app
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN" "$APP/Contents/MacOS/AIUsageBar"
cp Resources/Info.plist "$APP/Contents/Info.plist"
[[ -f Resources/AppIcon.icns ]] && cp Resources/AppIcon.icns "$APP/Contents/Resources/"

# Assina com identidade "Apple Development" quando disponível; caso contrário usa ad-hoc.
IDENTITY="$(security find-identity -v -p codesigning | sed -n 's/.*"\(Apple Development:[^"]*\)".*/\1/p' | head -1)"
codesign --force --sign "${IDENTITY:--}" "$APP"
echo "ok: $APP"

if [[ "${1:-}" == "--install" ]]; then
    mkdir -p ~/Applications
    pkill -x AIUsageBar 2>/dev/null || true
    rm -rf ~/Applications/AIUsageBar.app
    cp -R "$APP" ~/Applications/
    echo "instalado: ~/Applications/AIUsageBar.app"
fi
