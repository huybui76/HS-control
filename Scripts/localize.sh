#!/bin/bash
# Biên dịch Localizable.xcstrings (nguồn sự thật) thành .lproj/Localizable.strings
# để SPM copy thẳng vào app bundle. Chạy lại sau mỗi lần sửa chuỗi.
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SRC="$ROOT/Sources/HSControlApp/Resources/Localizable.xcstrings"
OUT="$ROOT/Sources/HSControlApp/Resources"

tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT

xcrun xcstringstool compile --output-directory "$tmp" "$SRC"

for lang in vi en; do
  mkdir -p "$OUT/$lang.lproj"
  cp "$tmp/$lang.lproj/Localizable.strings" "$OUT/$lang.lproj/Localizable.strings"
done

plutil -lint "$OUT/en.lproj/Localizable.strings" >/dev/null
plutil -lint "$OUT/vi.lproj/Localizable.strings" >/dev/null
echo "Localized: $(plutil -convert json -o - "$OUT/vi.lproj/Localizable.strings" | python3 -c 'import json,sys; print(len(json.load(sys.stdin)))') keys"
