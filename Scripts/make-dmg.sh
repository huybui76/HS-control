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
  codesign --force --sign - "$APP"
else
  echo "==> Ký Developer ID: $IDENTITY"
  # --options runtime (hardened runtime) là điều kiện bắt buộc để notarize.
  # --timestamp gắn timestamp tin cậy để chữ ký không hết hạn theo chứng chỉ.
  codesign --force --options runtime --timestamp --sign "$IDENTITY" "$APP"
  codesign --verify --deep --strict --verbose=2 "$APP"
fi

# Notarize APP trước rồi staple vào app.
#
# Vì sao không chỉ notarize DMG: khi người dùng kéo app ra /Applications, Gatekeeper
# kiểm tra chính bundle app. Nếu app không có ticket đã staple, máy offline sẽ bị chặn.
# Notarize bằng zip (Apple yêu cầu .zip/.dmg, không nhận .app trần).
if [ -n "${NOTARY_PROFILE:-}" ] && [ "$IDENTITY" != "-" ]; then
  echo "==> Notarize app (profile: $NOTARY_PROFILE)"
  APP_ZIP="$OUT_TMP/$APP_NAME.zip"
  ditto -c -k --keepParent "$APP" "$APP_ZIP"
  xcrun notarytool submit "$APP_ZIP" --keychain-profile "$NOTARY_PROFILE" --wait
  echo "==> Staple app"
  xcrun stapler staple "$APP"
  xcrun stapler validate "$APP"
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

# Notarize DMG sau khi app đã có ticket, để cả file DMG cũng qua được Gatekeeper.
if [ -n "${NOTARY_PROFILE:-}" ] && [ "$IDENTITY" != "-" ]; then
  echo "==> Notarize DMG"
  xcrun notarytool submit "$DMG" --keychain-profile "$NOTARY_PROFILE" --wait
  echo "==> Staple DMG"
  xcrun stapler staple "$DMG"
  xcrun stapler validate "$DMG"
  echo "==> Gatekeeper assessment"
  spctl --assess --type execute --verbose=4 "$APP"
elif [ "$IDENTITY" != "-" ]; then
  echo "==> Bỏ qua notarize: đặt NOTARY_PROFILE (xcrun notarytool store-credentials) để bật."
else
  echo "==> Bỏ qua ký/notarize: cần Developer ID Application + Apple ID."
  echo "    Artifact này chỉ dùng để test nội bộ, KHÔNG phát hành."
fi

echo "==> Xong: $DMG"
shasum -a 256 "$DMG"
