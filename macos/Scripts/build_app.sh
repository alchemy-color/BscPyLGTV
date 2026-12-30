#!/usr/bin/env bash
# Builds BscPyLGTV.app (SwiftUI frontend + Python bridge resource).
#
# Usage:
#   Scripts/build_app.sh [release|debug]
#   UNIVERSAL=1 Scripts/build_app.sh    # Apple silicon and Intel, for releases
set -euo pipefail

cd "$(dirname "$0")/.."

CONFIG="${1:-release}"
APP_NAME="BscPyLGTV"
BUNDLE_ID="org.bscpylgtv.macos"

BUILD_ARGS=(-c "${CONFIG}")
if [[ "${UNIVERSAL:-0}" == 1 ]]; then
    BUILD_ARGS+=(--arch arm64 --arch x86_64)
fi

echo "==> swift build ${BUILD_ARGS[*]}"
swift build "${BUILD_ARGS[@]}"

BIN_DIR="$(swift build "${BUILD_ARGS[@]}" --show-bin-path)"
BIN="${BIN_DIR}/BscPyLGTv"

APP="dist/${APP_NAME}.app"
echo "==> assembling ${APP}"
rm -rf "${APP}"
mkdir -p "${APP}/Contents/MacOS" "${APP}/Contents/Resources"

cp "${BIN}" "${APP}/Contents/MacOS/${APP_NAME}"
if [[ "${CONFIG}" == release ]]; then
    # Debug symbols contain the build machine's file paths.
    strip -S -x "${APP}/Contents/MacOS/${APP_NAME}"
fi
cp Bridge/bridge.py Bridge/simulator.py "${APP}/Contents/Resources/"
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
