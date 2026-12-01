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

# 앱 아이콘: 1024px PNG → 여러 크기 → .icns
ICONSET="$DIST/AppIcon.iconset"
mkdir -p "$ICONSET"
for size in 16 32 128 256 512; do
  sips -z $size $size Resources/icon/AppIcon.png --out "$ICONSET/icon_${size}x${size}.png" >/dev/null
  double=$((size * 2))
  sips -z $double $double Resources/icon/AppIcon.png --out "$ICONSET/icon_${size}x${size}@2x.png" >/dev/null
done
iconutil -c icns "$ICONSET" -o "$APP/Contents/Resources/AppIcon.icns"
rm -rf "$ICONSET"

# 서명. SIGN_IDENTITY가 있으면 그 인증서로(빌드마다 같은 서명 → macOS 권한이 유지됨),
# 없으면 임시(ad-hoc) 서명(빌드마다 서명이 바뀌어 권한을 다시 켜야 함).
# Apple Silicon은 서명이 없으면 실행이 안 된다.
SIGN_IDENTITY="${SIGN_IDENTITY:--}"
echo "서명: $([ "$SIGN_IDENTITY" = "-" ] && echo "임시(ad-hoc)" || echo "$SIGN_IDENTITY")"
codesign --force --sign "$SIGN_IDENTITY" --identifier local.mackeytophone "$APP"
codesign -d -r- "$APP" 2>&1 | grep designated || true
codesign --verify --verbose "$APP"
lipo -info "$APP/Contents/MacOS/$APP_NAME"

(cd "$DIST" && ditto -c -k --keepParent "$APP_NAME.app" "$APP_NAME.zip")
echo "완료: $DIST/$APP_NAME.zip"
