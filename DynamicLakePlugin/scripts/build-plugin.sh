#!/bin/bash
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"
PACKAGE="$ROOT/dist/PayScope.dynamiclakeplugin"
mkdir -p "$PACKAGE"
for ARCH in arm64 x86_64; do
    swift build --build-system native --disable-sandbox -c release --triple "$ARCH-apple-macosx13.0" --scratch-path "$ROOT/.build/$ARCH"
done
ARM_BIN="$(swift build --build-system native --disable-sandbox -c release --triple arm64-apple-macosx13.0 --scratch-path "$ROOT/.build/arm64" --show-bin-path)"
INTEL_BIN="$(swift build --build-system native --disable-sandbox -c release --triple x86_64-apple-macosx13.0 --scratch-path "$ROOT/.build/x86_64" --show-bin-path)"
lipo -create "$ARM_BIN/payscope-dynamiclake" "$INTEL_BIN/payscope-dynamiclake" -output "$PACKAGE/payscope-dynamiclake"
cp Packaging/plugin.json "$PACKAGE/plugin.json"
chmod 755 "$PACKAGE/payscope-dynamiclake"
codesign --force --sign "${PAYSCOPE_SIGNING_IDENTITY:--}" "$PACKAGE/payscope-dynamiclake"
VERSION="$(/usr/bin/plutil -extract version raw -o - Packaging/plugin.json)"
ditto -c -k --keepParent "$PACKAGE" "$ROOT/dist/PayScope-$VERSION.zip"
printf 'Paket: %s\n' "$PACKAGE"
