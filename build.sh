#!/bin/bash
# Build CryptoSweep.app (menu bar app) from the SPM package.
set -euo pipefail
cd "$(dirname "$0")"

echo "==> swift build -c release"
swift build -c release

BIN=".build/release/cryptosweep"
APP="CryptoSweep.app"

echo "==> assembling $APP"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN" "$APP/Contents/MacOS/cryptosweep"
cp Resources/Info.plist "$APP/Contents/Info.plist"
if [ -f "Resources/AppIcon.icns" ]; then
    cp Resources/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"
fi

# SPM generates a resource bundle (BIP39 wordlist) next to the binary.
RES="$(ls -d .build/release/*.bundle 2>/dev/null | head -1 || true)"
if [ -n "$RES" ]; then
    cp -R "$RES" "$APP/Contents/Resources/"
    echo "    copied resource bundle: $RES"
fi

echo "==> ad-hoc codesign"
codesign --force --sign - "$APP" 2>/dev/null || echo "    warn: codesign failed (app still runnable locally)"

echo "==> done: $(pwd)/$APP"
echo "    启动: open $APP"