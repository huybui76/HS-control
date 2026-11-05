#!/bin/bash
# Đóng gói HS CONTROL.app thành DMG phát hành.
#
# Mặc định: build release -> ký ad-hoc -> tạo DMG.
# Có chứng chỉ Developer ID: ký thật; có NOTARY_PROFILE: notarize + staple.
#
# Dùng:
#   Scripts/make-dmg.sh
#   CODESIGN_IDENTITY="Developer ID Application: Ten (TEAMID)" Scripts/make-dmg.sh
#   CODESIGN_IDENTITY=... NOTARY_PROFILE=hscontrol-notary Scripts/make-dmg.sh
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
APP_NAME="HS CONTROL"
APP="$ROOT/build/$APP_NAME.app"
VERSION="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$ROOT/Support/Info.plist" 2>/dev/null || echo 0.1.0)"
DMG="$ROOT/build/$APP_NAME-$VERSION.dmg"
STAGE="$(mktemp -d)"
OUT_TMP="$(mktemp -d)"
trap 'rm -rf "$STAGE" "$OUT_TMP"' EXIT

echo "==> Build app"
"$ROOT/Scripts/build-app.sh" release

IDENTITY="${CODESIGN_IDENTITY:--}"

if [ "$IDENTITY" = "-" ]; then
  echo "==> Không có CODESIGN_IDENTITY: ký ad-hoc"
  echo "    Máy đích sẽ thấy cảnh báo Gatekeeper. Ký Developer ID + notarize để phát hành thật."
  codesign --force --deep --sign - "$APP"
else
  echo "==> Ký Developer ID: $IDENTITY"
  # --options runtime là bắt buộc để notarize.
  codesign --force --deep --options runtime --timestamp --sign "$IDENTITY" "$APP"
  codesign --verify --deep --strict --verbose=2 "$APP"
fi

echo "==> Chuẩn bị nội dung DMG"
rm -rf "$DMG"
mkdir -p "$STAGE"
cp -R "$APP" "$STAGE/"
ln -s /Applications "$STAGE/Applications"

echo "==> Tạo DMG"
# Tạo ở /tmp rồi mới chuyển vào build/: hdiutil hay trả "Resource temporarily unavailable"
# khi ghi trực tiếp lên thư mục đồng bộ/ổ ngoài (iCloud, mạng).
TMP_DMG="$OUT_TMP/$APP_NAME-$VERSION.dmg"
hdiutil create \
  -volname "$APP_NAME" \
  -srcfolder "$STAGE" \
  -ov -format UDZO \
  "$TMP_DMG" >/dev/null
hdiutil verify "$TMP_DMG" >/dev/null
mv "$TMP_DMG" "$DMG"

if [ "$IDENTITY" != "-" ]; then
  echo "==> Ký DMG"
  codesign --force --sign "$IDENTITY" "$DMG"
fi

if [ -n "${NOTARY_PROFILE:-}" ]; then
  echo "==> Notarize (profile: $NOTARY_PROFILE)"
  xcrun notarytool submit "$DMG" --keychain-profile "$NOTARY_PROFILE" --wait
  echo "==> Staple"
  xcrun stapler staple "$DMG"
  xcrun stapler validate "$DMG"
elif [ "$IDENTITY" != "-" ]; then
  echo "==> Bỏ qua notarize: đặt NOTARY_PROFILE (xcrun notarytool store-credentials) để bật."
else
  echo "==> Bỏ qua ký/notarize: cần Developer ID Application + Apple ID."
fi

echo "==> Xong: $DMG"
shasum -a 256 "$DMG"
