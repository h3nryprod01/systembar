#!/bin/bash
# Build SystemBar and assemble it into a runnable .app bundle.
#
#   ./scripts/bundle.sh          # release build → build/SystemBar.app
#   ./scripts/bundle.sh debug    # debug build
#
# Accessibility (and later Screen Recording) require a real .app bundle that is
# code-signed. We ad-hoc sign here, which is enough for local use.
set -euo pipefail

CONFIG="${1:-release}"
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
APP="$ROOT/build/SystemBar.app"

# Pick a STABLE signing identity so macOS keeps the granted TCC permissions across
# rebuilds. Ad-hoc signing changes the cdhash every build and wipes them.
# Priority:
#   1) SYSTEMBAR_IDENTITY env var (explicit override)
#   2) SYSTEMBAR_RELEASE=1 → "Developer ID Application", or fail: a release must
#      never fall back to a development identity
#   3) the machine's "Apple Development" identity (keeps local TCC permissions)
#   4) a self-signed "SystemBar Dev" identity if it exists
#   5) ad-hoc fallback (permissions will reset each build)
# SYSTEMBAR_RELEASE=1 always enables the hardened runtime and a secure timestamp.
find_identity() {
    security find-identity -v -p codesigning 2>/dev/null \
        | grep -m1 "$1" | sed -E 's/.*"(.*)"/\1/' || true
}

IDENTITY="${SYSTEMBAR_IDENTITY:-}"
SIGN_FLAGS=(--force)
if [ "${SYSTEMBAR_RELEASE:-0}" = "1" ]; then
    SIGN_FLAGS+=(--options runtime --timestamp)
    [ -n "$IDENTITY" ] || IDENTITY="$(find_identity "Developer ID Application")"
    if [ -z "$IDENTITY" ]; then
        echo "✗ SYSTEMBAR_RELEASE=1 but no \"Developer ID Application\" identity was found in the keychain." >&2
        echo "  Install the certificate or set SYSTEMBAR_IDENTITY. Nothing was built." >&2
        exit 1
    fi
    # An override (name or hash) must be one of the installed Developer IDs too.
    DEVELOPER_IDS="$(security find-identity -v -p codesigning 2>/dev/null | grep "Developer ID Application" || true)"
    if [ "$IDENTITY" = "-" ] || [[ "$DEVELOPER_IDS" != *"$IDENTITY"* ]]; then
        echo "✗ SYSTEMBAR_RELEASE=1 but \"$IDENTITY\" is not an installed Developer ID Application identity. Nothing was built." >&2
        exit 1
    fi
fi
[ -n "$IDENTITY" ] || IDENTITY="$(find_identity "Apple Development")"
[ -n "$IDENTITY" ] || IDENTITY="$(find_identity "SystemBar Dev")"

echo "▸ Building ($CONFIG)…"
swift build -c "$CONFIG" --package-path "$ROOT"

BIN="$(swift build -c "$CONFIG" --package-path "$ROOT" --show-bin-path)/SystemBar"

echo "▸ Assembling bundle…"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN" "$APP/Contents/MacOS/SystemBar"
cp "$ROOT/scripts/Info.plist" "$APP/Contents/Info.plist"
# App icon (shows in dialogs, Finder, Cmd-Tab, etc.)
if [ -f "$ROOT/assets/AppIcon.icns" ]; then
    cp "$ROOT/assets/AppIcon.icns" "$APP/Contents/Resources/AppIcon.icns"
fi
# Bundle GPLv3 license text inside Resources for distribution compliance.
if [ -f "$ROOT/LICENSE" ]; then
    cp "$ROOT/LICENSE" "$APP/Contents/Resources/LICENSE"
fi

if [ -n "$IDENTITY" ]; then
    echo "▸ Signing with \"$IDENTITY\"…"
    codesign "${SIGN_FLAGS[@]}" --sign "$IDENTITY" "$APP"
else
    echo "▸ Ad-hoc signing (no stable identity found; permissions will reset each build)…"
    codesign --force --sign - "$APP"
fi

echo "✓ Built $APP"
echo "  Run with: open \"$APP\"   (or relaunch after rebuild: killall SystemBar; open \"$APP\")"
