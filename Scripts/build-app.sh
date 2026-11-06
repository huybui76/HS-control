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

# Resource bundle do SPM sinh ra.
#
# Bundle PHẢI nằm trong Contents/Resources: đó là chỗ duy nhất mà codesign chấp nhận
# (đặt ở gốc .app sẽ báo "unsealed contents present in the bundle root" và ký thất bại).
#
# `Bundle.module` do SPM sinh lại tìm ở gốc .app, nên trên máy khác (không có đường dẫn
# build tuyệt đối) accessor sẽ fatalError. `Theme.containerBundle()` đã được sửa để
# tra bundle qua `Bundle.main.url(forResource:)` — tức Contents/Resources — trước khi
# chạm tới `Bundle.module`. Xem Theme.swift.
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
  # Cả hai bản sao của SPM bundle đều phải có Assets.car đã biên dịch,
  # nếu không `NSColor(named:bundle:.module)` chỉ còn fallback hex.
  SPM_IN_RESOURCES="$APP/Contents/Resources/HSControl_HSControl.bundle"
  if [ -d "$SPM_IN_RESOURCES" ]; then
    cp "$ACTool_OUT/Assets.car" "$SPM_IN_RESOURCES/Assets.car"
    rm -rf "$SPM_IN_RESOURCES/Assets.xcassets"
  fi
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

# Xoá đường dẫn tuyệt đối của máy build khỏi binary.
#
# Accessor `Bundle.module` do SPM sinh nhúng cứng đường dẫn tuyệt đối tới
# `.build/.../HSControl_HSControl.bundle`. Đường dẫn này chỉ dùng làm fallback và
# `containerBundle()` không còn đi qua nó, nhưng để nó trong bản phát hành là rò rỉ
# cấu trúc máy dev và khiến artifact không tái lập được.
# Thay bằng chuỗi CÙNG ĐỘ DÀI (an toàn cho offset trong __cstring) trỏ tới nơi không tồn tại.
python3 - "$APP/Contents/MacOS/HSControl" "$ROOT" <<'PY'
import re, sys
binary, root = sys.argv[1], sys.argv[2]
data = bytearray(open(binary, "rb").read())
pattern = re.compile(rb"/[^\x00]*?\.build/[^\x00]*?HSControl_HSControl\.bundle")
changed = 0
for match in pattern.finditer(data):
    original = match.group(0)
    # Cùng độ dài, tuyệt đối không đổi kích thước file.
    replacement = b"/nonexistent/hs-control-build-artifact-not-shipped"
    if len(replacement) < len(original):
        replacement = replacement + b"x" * (len(original) - len(replacement))
    replacement = replacement[:len(original)]
    data[match.start():match.end()] = replacement
    changed += 1
if changed:
    open(binary, "wb").write(data)
    print(f"    Scrubbed {changed} build path(s) from binary")
else:
    print("    No embedded build path found")
PY

# Ad-hoc sign để Gatekeeper cho chạy local; bản phát hành ký Developer ID ở M10.
codesign --force --deep --sign - "$APP" >/dev/null 2>&1 || true

echo "==> Built: $APP"
echo "    Run: open \"$APP\""
