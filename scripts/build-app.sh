#!/bin/bash
set -euo pipefail
PROJECT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
BUILD_ROOT="${NETSCOPE_BUILD_ROOT:-$PROJECT_DIR/work}"
DESTINATION="${NETSCOPE_DESTINATION:-$PROJECT_DIR/dist}"
mkdir -p "$BUILD_ROOT" "$DESTINATION"
export CLANG_MODULE_CACHE_PATH="$BUILD_ROOT/module-cache"
export SWIFTPM_MODULECACHE_OVERRIDE="$BUILD_ROOT/module-cache"
source "$PROJECT_DIR/scripts/prepare-toolchain.sh"
SWIFT_ARGS=(--package-path "$PROJECT_DIR" --scratch-path "$BUILD_ROOT/build" --cache-path "$BUILD_ROOT/cache" --config-path "$BUILD_ROOT/config" --security-path "$BUILD_ROOT/security" --disable-sandbox -debug-info-format none -c release)
# SwiftPM's swiftbuild backend may stamp the deployment version as the SDK.
# Advertise the SDK actually used, so macOS enables its current native appearance.
NETSCOPE_SDK_VERSION="$(xcrun --sdk macosx --show-sdk-version)"
if [[ "${1:-}" == "--universal" ]]; then
    SWIFT_ARGS+=(--arch arm64 --arch x86_64)
fi
swift build "${SWIFT_ARGS[@]}"
BINARY_DIR="$(swift build "${SWIFT_ARGS[@]}" --show-bin-path)"
FINAL_APP_PATH="$DESTINATION/NetScope.app"
APP_PATH="$DESTINATION/.NetScope-build-$$.app"
trap 'rm -rf "$APP_PATH"' EXIT
mkdir -p "$APP_PATH/Contents/MacOS" "$APP_PATH/Contents/Resources"
cp "$BINARY_DIR/NetScope" "$APP_PATH/Contents/MacOS/NetScope"
# Correct only the SDK stamp before the final signature; deployment remains 14.0.
xcrun vtool -set-build-version macos 14.0 "$NETSCOPE_SDK_VERSION" -replace \
    -output "$APP_PATH/Contents/MacOS/NetScope.sdk" "$APP_PATH/Contents/MacOS/NetScope"
mv "$APP_PATH/Contents/MacOS/NetScope.sdk" "$APP_PATH/Contents/MacOS/NetScope"
chmod 755 "$APP_PATH/Contents/MacOS/NetScope"
cp "$PROJECT_DIR/Resources/Info.plist" "$APP_PATH/Contents/Info.plist"
for LOCALIZATION in "$PROJECT_DIR"/Resources/*.lproj; do
    cp -R "$LOCALIZATION" "$APP_PATH/Contents/Resources/"
done
swift "$PROJECT_DIR/scripts/create-icon.swift" "$BUILD_ROOT/AppIcon.iconset"
cp "$BUILD_ROOT/AppIcon.icns" "$APP_PATH/Contents/Resources/AppIcon.icns"
xattr -cr "$APP_PATH"
python3 "$PROJECT_DIR/scripts/sign-app.py" "$APP_PATH" "$PROJECT_DIR/Resources/NetScope.entitlements"
# Keep the old executable inode intact if an earlier build is still running.
# Replacing it in place can cause macOS code-signing page validation failures.
if [[ -d "$FINAL_APP_PATH" ]]; then
    mv "$FINAL_APP_PATH" "$BUILD_ROOT/previous-app-$$.app"
fi
mv "$APP_PATH" "$FINAL_APP_PATH"
printf 'Built: %s\n' "$FINAL_APP_PATH"
