#!/usr/bin/env bash
# 맥에서 실행: 유니버설(Apple Silicon + Intel) .app 을 만들고 zip으로 묶는다.
set -euo pipefail

cd "$(dirname "$0")/.."
APP_NAME="MacKeyToPhone"
DIST="dist"
APP="$DIST/$APP_NAME.app"

swift build -c release --arch arm64 --arch x86_64
BIN_DIR="$(swift build -c release --arch arm64 --arch x86_64 --show-bin-path)"

rm -rf "$DIST"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN_DIR/$APP_NAME" "$APP/Contents/MacOS/$APP_NAME"
cp Resources/Info.plist "$APP/Contents/Info.plist"

# 개발자 인증서 없이 임시(ad-hoc) 서명. Apple Silicon은 서명이 없으면 실행이 안 된다.
codesign --force --sign - --identifier local.mackeytophone "$APP"
codesign --verify --verbose "$APP"
lipo -info "$APP/Contents/MacOS/$APP_NAME"

(cd "$DIST" && ditto -c -k --keepParent "$APP_NAME.app" "$APP_NAME.zip")
echo "완료: $DIST/$APP_NAME.zip"
