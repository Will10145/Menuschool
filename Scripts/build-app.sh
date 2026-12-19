#!/bin/sh
set -eu

ROOT=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
cd "$ROOT"

swift build -c release --product Schoolview

APP="$ROOT/dist/Schoolview.app"
mkdir -p "$APP/Contents/MacOS"
cp .build/release/Schoolview "$APP/Contents/MacOS/Schoolview"
cp Resources/Info.plist "$APP/Contents/Info.plist"
FRAMEWORK=$(find "$ROOT/.build/artifacts" -type d -name Sparkle.framework -print -quit)
if [ -z "$FRAMEWORK" ]; then
    printf 'Sparkle.framework was not found in the resolved package artifacts.\n' >&2
    exit 1
fi
mkdir -p "$APP/Contents/Frameworks"
ditto "$FRAMEWORK" "$APP/Contents/Frameworks/Sparkle.framework"
printf 'Built %s\n' "$APP"
