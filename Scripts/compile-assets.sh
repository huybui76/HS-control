#!/bin/bash
# Compile Assets.xcassets -> Assets.car vào bundle của SPM (actool).
# SPM không chạy actool, nên bước này bắt buộc để NSColor(named:) hoạt động.
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
CONFIG="${1:-debug}"
BUNDLE="$ROOT/.build/$CONFIG/HSControl_HSControl.bundle"
CATALOG="$ROOT/Sources/HSControlApp/Resources/Assets.xcassets"

if [ ! -d "$BUNDLE" ]; then
  echo "Bundle not found: $BUNDLE (build first)" >&2
  exit 1
fi

plist="$(mktemp)"
trap 'rm -f "$plist"' EXIT

xcrun actool "$CATALOG" \
  --compile "$BUNDLE" \
  --platform macosx \
  --minimum-deployment-target 14.0 \
  --output-partial-info-plist "$plist" \
  --output-format human-readable-text >/dev/null 2>&1 || true

if [ -f "$BUNDLE/Assets.car" ]; then
  rm -rf "$BUNDLE/Assets.xcassets"
  echo "Compiled Assets.car"
else
  echo "actool failed; runtime will fall back to sRGB constants" >&2
fi
