#!/bin/sh
set -eu
cd "$(dirname "$0")/.."
swift build -c release
APP=".build/release/FiioController.app"
mkdir -p "$APP/Contents/MacOS"
cp ".build/release/FiioController" "$APP/Contents/MacOS/"
cp Resources/Info.plist "$APP/Contents/Info.plist"
IDENTITY="${IDENTITY:-}"
if [ -z "$IDENTITY" ]; then
    IDENTITY=$(security find-identity -v -p codesigning | sed -n 's/.*"\(Apple Development[^"]*\)".*/\1/p' | head -1)
fi
if [ -z "$IDENTITY" ]; then
    echo "Aviso: assinatura ad-hoc pode exigir novas permissões a cada build." >&2
    IDENTITY="-"
fi
codesign --force --sign "$IDENTITY" "$APP"
echo "App: $APP"
