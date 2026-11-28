#!/bin/bash
# Builds Medi.app from the Swift package.
#
#   scripts/build-app.sh            build into build/Medi.app
#   scripts/build-app.sh --install  also copy to ~/Applications and (re)launch
#
# Environment:
#   UNIVERSAL=1     build for both Apple silicon and Intel (used for releases)
#   VERSION=1.2.3   stamp this version into Info.plist (used for releases)
#
# `swift` on PATH may be another tool (python-swiftclient), so always go through xcrun.
set -euo pipefail

cd "$(dirname "$0")/.."
ROOT="$(pwd)"
APP="$ROOT/build/Medi.app"
IDENTITY="Medi Local Signing"
BUNDLE_ID="com.yarniko.medi"

BUILD_ARGS=(-c release)
if [[ "${UNIVERSAL:-}" == "1" ]]; then
    BUILD_ARGS+=(--arch arm64 --arch x86_64)
fi

echo "==> Building (${BUILD_ARGS[*]})"
xcrun swift build "${BUILD_ARGS[@]}"
BIN_DIR="$(xcrun swift build "${BUILD_ARGS[@]}" --show-bin-path)"

echo "==> Assembling $APP"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN_DIR/Medi" "$APP/Contents/MacOS/Medi"
cp "$ROOT/Resources/Info.plist" "$APP/Contents/Info.plist"
if [[ -n "${VERSION:-}" ]]; then
    /usr/libexec/PlistBuddy -c "Set :CFBundleShortVersionString $VERSION" "$APP/Contents/Info.plist"
    /usr/libexec/PlistBuddy -c "Set :CFBundleVersion $VERSION" "$APP/Contents/Info.plist"
fi
if [[ -f "$ROOT/Resources/AppIcon.icns" ]]; then
    cp "$ROOT/Resources/AppIcon.icns" "$APP/Contents/Resources/AppIcon.icns"
fi

echo "==> Signing"
# Several certificates may share the name, and codesign rejects an ambiguous name.
# Always pick the same one by hash, so the Accessibility grant keeps matching.
CERT_HASH="$(security find-identity -p codesigning 2>/dev/null \
    | awk -v name="\"$IDENTITY\"" 'index($0, name) { print $2 }' | sort -u | head -1)"
if [[ -n "$CERT_HASH" ]]; then
    codesign --force --sign "$CERT_HASH" --identifier "$BUNDLE_ID" "$APP"
    echo "    signed with \"$IDENTITY\" ($CERT_HASH) — Accessibility permission survives rebuilds"
else
    codesign --force --sign - --identifier "$BUNDLE_ID" "$APP"
    echo "    ad-hoc signed. macOS ties Accessibility to this exact build, so after every"
    echo "    rebuild re-enable Medi in Privacy & Security › Accessibility,"
    echo "    or run scripts/make-signing-cert.sh once."
fi

if [[ "${1:-}" == "--install" ]]; then
    DEST="$HOME/Applications/Medi.app"
    echo "==> Installing to $DEST"
    pkill -x Medi 2>/dev/null && sleep 0.5 || true
    mkdir -p "$HOME/Applications"
    rm -rf "$DEST"
    cp -R "$APP" "$DEST"
    open "$DEST"
    echo "    launched"
fi

echo "Done."
