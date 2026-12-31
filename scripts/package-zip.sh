#!/bin/bash
# Package a signed & stapled SystemBar.app into a clean release zip with zero
# macOS AppleDouble (`._*` / `__MACOSX`) metadata entries, verifying signature
# and stapled ticket before and after packaging.
#
#   ./scripts/package-zip.sh build/release/SystemBar.app build/release/SystemBar.zip
set -euo pipefail

APP="${1:-build/release/SystemBar.app}"
ZIP="${2:-build/release/SystemBar.zip}"

if [ ! -d "$APP" ]; then
    echo "✗ App bundle not found: $APP" >&2
    exit 1
fi

codesign --verify --deep --strict "$APP"
xcrun stapler validate "$APP"

rm -f "$ZIP"
xattr -cr "$APP"
COPYFILE_DISABLE=1 ditto -c -k --norsrc --noextattr --keepParent "$APP" "$ZIP"

LISTING="$(unzip -l "$ZIP")"
if grep -qE '(__MACOSX|/\._)' <<< "$LISTING"; then
    echo "✗ AppleDouble metadata found in $ZIP" >&2
    exit 1
fi

VERIFY_DIR="$(mktemp -d "${TMPDIR:-/tmp}/systembar-zip-verify.XXXXXX")"
trap 'rm -rf "$VERIFY_DIR"' EXIT
unzip -q "$ZIP" -d "$VERIFY_DIR"
EXTRACTED="$VERIFY_DIR/$(basename "$APP")"
codesign --verify --deep --strict "$EXTRACTED"
xcrun stapler validate "$EXTRACTED"
spctl --assess --type exec --verbose=2 "$EXTRACTED"

SHA="$(shasum -a 256 "$ZIP" | awk '{print $1}')"
echo "✓ Packaged & verified clean archive: $ZIP"
echo "  SHA-256: $SHA"
