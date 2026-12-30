#!/usr/bin/env bash
# Builds BscPyLGTV.app (SwiftUI frontend + Python bridge resource).
#
# Usage:
#   Scripts/build_app.sh [release|debug]
set -euo pipefail

cd "$(dirname "$0")/.."

CONFIG="${1:-release}"
APP_NAME="BscPyLGTV"
BUNDLE_ID="org.bscpylgtv.macos"

echo "==> swift build -c ${CONFIG}"
swift build -c "${CONFIG}"

BIN_DIR="$(swift build -c "${CONFIG}" --show-bin-path)"
BIN="${BIN_DIR}/BscPyLGTv"

APP="dist/${APP_NAME}.app"
echo "==> assembling ${APP}"
rm -rf "${APP}"
mkdir -p "${APP}/Contents/MacOS" "${APP}/Contents/Resources"

cp "${BIN}" "${APP}/Contents/MacOS/${APP_NAME}"
cp Bridge/bridge.py "${APP}/Contents/Resources/bridge.py"
cp Support/Info.plist "${APP}/Contents/Info.plist"
cp ../LICENSE ../THIRD_PARTY_NOTICES.md "${APP}/Contents/Resources/"

echo "==> generating app icon"
if command -v iconutil >/dev/null 2>&1 && command -v swift >/dev/null 2>&1; then
    ICONSET="build/AppIcon.iconset"
    rm -rf "${ICONSET}"
    mkdir -p build
    if swift Scripts/make_icon.swift "${ICONSET}" >/dev/null \
        && iconutil -c icns "${ICONSET}" -o "${APP}/Contents/Resources/AppIcon.icns"; then
        echo "    AppIcon.icns created"
    else
        echo "    warning: icon generation failed (app will use the default icon)" >&2
    fi
    rm -rf "${ICONSET}"
else
    echo "    warning: iconutil/swift not available, skipping icon" >&2
fi

echo "==> codesign (ad-hoc)"
# Sign outside the project: codesign rejects the Finder metadata that iCloud Drive
# adds to files in synced folders.
STAGE="$(mktemp -d)"
trap 'rm -rf "${STAGE}"' EXIT
ditto --norsrc --noextattr "${APP}" "${STAGE}/${APP_NAME}.app"
codesign --force -s - "${STAGE}/${APP_NAME}.app"
rm -rf "${APP}"
ditto "${STAGE}/${APP_NAME}.app" "${APP}"
codesign --verify "${APP}"

echo "Built ${APP}"
echo "Run it with: open ${APP}"
