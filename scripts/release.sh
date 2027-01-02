#!/bin/bash
# End-to-end release build, Developer ID signing, Apple Notarization, stapling,
# clean zip packaging (zero AppleDouble `._*`), and post-unzip verification.
#
# Usage:
#   ASC_ISSUER_ID="<uuid>" ./scripts/release.sh
#
# Environment variables (all optional except ASC_ISSUER_ID if not in ~/.appstoreconnect/issuer_id):
#   ASC_KEY_PATH     Path to AuthKey_<KEYID>.p8 (auto-discovered in ~/.appstoreconnect/private_keys/AuthKey_*.p8)
#   ASC_KEY_ID       Key ID (auto-extracted from AuthKey_<KEYID>.p8 filename)
#   ASC_ISSUER_ID    App Store Connect API Issuer UUID (or stored in ~/.appstoreconnect/issuer_id)
#   SYSTEMBAR_IDENTITY  Optional Developer ID Application override
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
RELEASE_DIR="$ROOT/build/release"
APP="$RELEASE_DIR/SystemBar.app"
ZIP="$RELEASE_DIR/SystemBar.zip"

# 0. Sanity-check git cleanliness (override with ALLOW_DIRTY=1) and run unit tests.
if [ "${ALLOW_DIRTY:-0}" != "1" ] && [ -n "$(git -C "$ROOT" status --porcelain)" ]; then
    echo "✗ Working tree has uncommitted changes. Commit or stash first (or set ALLOW_DIRTY=1)." >&2
    exit 1
fi

echo "▸ Running unit tests and strict release build check…"
swift test --parallel --package-path "$ROOT"
swift build -c release -Xswiftc -warnings-as-errors --package-path "$ROOT"

# 1. Discover App Store Connect API credentials (never print key contents).
KEY_PATH="${ASC_KEY_PATH:-}"
if [ -z "$KEY_PATH" ]; then
    MATCHES=()
    for candidate in "$HOME"/.appstoreconnect/private_keys/AuthKey_*.p8; do
        if [ -f "$candidate" ]; then
            MATCHES+=("$candidate")
        fi
    done
    if [ "${#MATCHES[@]}" -gt 1 ]; then
        echo "✗ Multiple AuthKey_*.p8 files found in ~/.appstoreconnect/private_keys/. Set ASC_KEY_PATH explicitly." >&2
        exit 1
    elif [ "${#MATCHES[@]}" -eq 1 ]; then
        KEY_PATH="${MATCHES[0]}"
    fi
fi
if [ -z "$KEY_PATH" ] || [ ! -f "$KEY_PATH" ]; then
    echo "✗ No App Store Connect API key found. Set ASC_KEY_PATH or place AuthKey_<KEYID>.p8 in ~/.appstoreconnect/private_keys/." >&2
    exit 1
fi

KEY_ID="${ASC_KEY_ID:-}"
if [ -z "$KEY_ID" ]; then
    BASE="$(basename "$KEY_PATH")"
    KEY_ID="${BASE#AuthKey_}"
    KEY_ID="${KEY_ID%.p8}"
fi

ISSUER_ID="${ASC_ISSUER_ID:-}"
if [ -z "$ISSUER_ID" ] && [ -f "$HOME/.appstoreconnect/issuer_id" ]; then
    ISSUER_ID="$(tr -d '[:space:]' < "$HOME/.appstoreconnect/issuer_id")"
fi
if [ -z "$ISSUER_ID" ]; then
    echo "✗ ASC_ISSUER_ID is required (pass ASC_ISSUER_ID=<uuid> or store it in ~/.appstoreconnect/issuer_id)." >&2
    exit 1
fi

# 2. Build & sign with Developer ID Application + Hardened Runtime + timestamp.
echo "▸ Building Developer ID release…"
SYSTEMBAR_RELEASE=1 "$ROOT/scripts/bundle.sh" release

mkdir -p "$RELEASE_DIR"
rm -rf "$APP" "$ZIP"
ditto "$ROOT/build/SystemBar.app" "$APP"

echo "▸ Verifying Developer ID signature…"
codesign --verify --strict --verbose=2 "$APP"
SIGN_INFO="$(codesign -dvv "$APP" 2>&1)"
if ! grep -q "Developer ID Application" <<< "$SIGN_INFO"; then
    echo "✗ Bundle is not signed with a Developer ID Application certificate." >&2
    exit 1
fi
if ! grep -q "runtime" <<< "$SIGN_INFO"; then
    echo "✗ Hardened Runtime flag missing on release bundle." >&2
    exit 1
fi

# 3. Create temporary upload archive and submit to Apple Notary.
TMP_DIR="$(mktemp -d "${TMPDIR:-/tmp}/systembar-notary.XXXXXX")"
trap 'rm -rf "$TMP_DIR"' EXIT
UPLOAD_ZIP="$TMP_DIR/SystemBar-notary-upload.zip"
COPYFILE_DISABLE=1 ditto -c -k --norsrc --noextattr --keepParent "$APP" "$UPLOAD_ZIP"

echo "▸ Submitting to Apple Notary (Key ID: $KEY_ID)…"
xcrun notarytool submit "$UPLOAD_ZIP" \
    --key "$KEY_PATH" \
    --key-id "$KEY_ID" \
    --issuer "$ISSUER_ID" \
    --wait

# 4. Staple notarization ticket and package final verified archive.
echo "▸ Stapling notarization ticket…"
xcrun stapler staple "$APP"

echo "▸ Packaging clean release zip…"
"$ROOT/scripts/package-zip.sh" "$APP" "$ZIP"

VERSION="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$APP/Contents/Info.plist")"
echo "✓ SystemBar v$VERSION release ready: $ZIP"
