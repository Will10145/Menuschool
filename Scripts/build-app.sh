#!/bin/sh
set -eu

ROOT=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
cd "$ROOT"

swift build -c release --product Menuschool

APP="$ROOT/dist/Menuschool.app"
mkdir -p "$APP/Contents/MacOS"
cp .build/release/Menuschool "$APP/Contents/MacOS/Menuschool"
cp Resources/Info.plist "$APP/Contents/Info.plist"
if [ -n "${APP_VERSION:-}" ]; then
    VERSION=${APP_VERSION#v}
    case "$VERSION" in
        ""|.*|*.|*..*|*[!0-9.]*)
            printf 'APP_VERSION must be a numeric dotted version, optionally prefixed with v.\n' >&2
            exit 1
            ;;
    esac
    /usr/libexec/PlistBuddy -c "Set :CFBundleShortVersionString $VERSION" "$APP/Contents/Info.plist"
    /usr/libexec/PlistBuddy -c "Set :CFBundleVersion $VERSION" "$APP/Contents/Info.plist"
fi
if [ -n "${SPARKLE_PUBLIC_KEY:-}" ]; then
    /usr/libexec/PlistBuddy -c "Add :SUPublicEDKey string $SPARKLE_PUBLIC_KEY" "$APP/Contents/Info.plist"
    /usr/libexec/PlistBuddy -c "Add :SURequireSignedFeed bool true" "$APP/Contents/Info.plist"
    /usr/libexec/PlistBuddy -c "Add :SUVerifyUpdateBeforeExtraction bool true" "$APP/Contents/Info.plist"
fi
FRAMEWORK=$(find "$ROOT/.build/artifacts" -type d -name Sparkle.framework -print -quit)
if [ -z "$FRAMEWORK" ]; then
    printf 'Sparkle.framework was not found in the resolved package artifacts.\n' >&2
    exit 1
fi
mkdir -p "$APP/Contents/Frameworks"
ditto "$FRAMEWORK" "$APP/Contents/Frameworks/Sparkle.framework"
codesign --force --sign - "$APP"
codesign --verify --deep --strict "$APP"
printf 'Built %s\n' "$APP"
