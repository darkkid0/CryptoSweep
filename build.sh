#!/bin/bash
# Build CryptoSweep.app (menu bar app) from the SPM package.
set -euo pipefail
cd "$(dirname "$0")"

echo "==> swift build -c release --arch arm64"
swift build -c release --arch arm64

BIN_DIR="$(swift build -c release --arch arm64 --show-bin-path)"
BIN="${BIN_DIR}/cryptosweep"
APP="CryptoSweep.app"

if [ ! -x "$BIN" ]; then
    echo "error: built binary not found at $BIN" >&2
    exit 1
fi

echo "==> assembling $APP"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN" "$APP/Contents/MacOS/cryptosweep"
cp Resources/Info.plist "$APP/Contents/Info.plist"
if [ -f "Resources/AppIcon.icns" ]; then
    cp Resources/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"
fi

# SPM generates a resource bundle (BIP39 wordlist) next to the binary — fail loudly if missing.
RES="$(ls -d "${BIN_DIR}"/*.bundle 2>/dev/null | head -1 || true)"
if [ -z "$RES" ] || [ ! -d "$RES" ]; then
    echo "error: SPM resource bundle (*.bundle) not found in ${BIN_DIR}" >&2
    exit 1
fi
cp -R "$RES" "$APP/Contents/Resources/"
echo "    copied resource bundle: $RES"

echo "==> verifying Info.plist & architecture"
plutil -lint "$APP/Contents/Info.plist"
lipo -info "$APP/Contents/MacOS/cryptosweep" | grep -q "arm64"

echo "==> ad-hoc codesign"
codesign --force --sign - "$APP"
codesign --verify --deep --strict "$APP"

echo "==> done: $(pwd)/$APP"
echo "    启动: open $APP"