#!/bin/bash
# Đóng gói .build/<config>/HSControl thành HS CONTROL.app (native bundle).
#
# SPM không tạo .app nên script này dựng bundle đúng chuẩn:
#   Contents/MacOS/HSControl
#   Contents/Info.plist
#   Contents/Resources/ (Assets.car + .lproj + SPM resource bundle)
#   Contents/PkgInfo, Contents/Frameworks (rpath)
#
# Dùng: Scripts/build-app.sh [debug|release]
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
CONFIG="${1:-release}"
APP_NAME="HS CONTROL"
APP="$ROOT/build/$APP_NAME.app"

echo "==> Building HSControl ($CONFIG)"
swift build -c "$CONFIG" --package-path "$ROOT"

BIN_DIR="$(swift build -c "$CONFIG" --package-path "$ROOT" --show-bin-path)"
EXE="$BIN_DIR/HSControl"
[ -x "$EXE" ] || { echo "Missing executable: $EXE" >&2; exit 1; }

echo "==> Assembling bundle"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"

cp "$EXE" "$APP/Contents/MacOS/HSControl"
cp "$ROOT/Support/Info.plist" "$APP/Contents/Info.plist"
printf 'APPL????' > "$APP/Contents/PkgInfo"

# Resource bundle do SPM sinh ra: Localizable.strings + asset catalog nguồn.
SPM_BUNDLE="$BIN_DIR/HSControl_HSControl.bundle"
if [ -d "$SPM_BUNDLE" ]; then
  cp -R "$SPM_BUNDLE" "$APP/Contents/Resources/"
fi

# Assets.car phải nằm trong Contents/Resources và bundle resource (nơi NSColor tra).
ACTool_OUT="$(mktemp -d)"
trap 'rm -rf "$ACTool_OUT"' EXIT
xcrun actool "$ROOT/Sources/HSControlApp/Resources/Assets.xcassets" \
  --compile "$ACTool_OUT" \
  --platform macosx \
  --minimum-deployment-target 14.0 \
  --output-partial-info-plist "$ACTool_OUT/partial.plist" \
  --output-format human-readable-text >/dev/null 2>&1 || true

if [ -f "$ACTool_OUT/Assets.car" ]; then
  cp "$ACTool_OUT/Assets.car" "$APP/Contents/Resources/Assets.car"
  cp "$ACTool_OUT/Assets.car" "$APP/Contents/Resources/HSControl_HSControl.bundle/Assets.car"
  rm -rf "$APP/Contents/Resources/HSControl_HSControl.bundle/Assets.xcassets"
fi

# .lproj phải nằm ở Contents/Resources để Bundle.main tìm thấy.
for lang in vi en; do
  if [ -d "$ROOT/Sources/HSControlApp/Resources/$lang.lproj" ]; then
    cp -R "$ROOT/Sources/HSControlApp/Resources/$lang.lproj" "$APP/Contents/Resources/"
  fi
done

# Icon nếu có.
if [ -f "$ROOT/Support/AppIcon.icns" ]; then
  cp "$ROOT/Support/AppIcon.icns" "$APP/Contents/Resources/AppIcon.icns"
  /usr/libexec/PlistBuddy -c "Add :CFBundleIconFile string AppIcon" "$APP/Contents/Info.plist" 2>/dev/null || true
fi

# Ad-hoc sign để Gatekeeper cho chạy local; bản phát hành ký Developer ID ở M10.
codesign --force --deep --sign - "$APP" >/dev/null 2>&1 || true

echo "==> Built: $APP"
echo "    Run: open \"$APP\""
