#!/bin/bash
set -euo pipefail
PROJECT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
BUILD_ROOT="${NETSCOPE_BUILD_ROOT:-$PROJECT_DIR/work}"
# XCTest is part of full Xcode. Prefer an installed Xcode only for this process
# when the global selection is Command Line Tools; never run xcode-select -s.
if [[ -z "${DEVELOPER_DIR:-}" && ! -d "$(xcode-select -p)/Platforms/MacOSX.platform/Developer/Library/Frameworks/XCTest.framework" ]]; then
    for XCODE_APP in /Applications/Xcode.app /Applications/Xcode-beta.app /Applications/Xcode-*.app; do
        if [[ -d "$XCODE_APP/Contents/Developer/Platforms/MacOSX.platform/Developer/Library/Frameworks/XCTest.framework" ]]; then
            export DEVELOPER_DIR="$XCODE_APP/Contents/Developer"
            break
        fi
    done
fi
export CLANG_MODULE_CACHE_PATH="$BUILD_ROOT/module-cache"
export SWIFTPM_MODULECACHE_OVERRIDE="$BUILD_ROOT/module-cache"
source "$PROJECT_DIR/scripts/prepare-toolchain.sh"
swift test --package-path "$PROJECT_DIR" --scratch-path "$BUILD_ROOT/build" --cache-path "$BUILD_ROOT/cache" --config-path "$BUILD_ROOT/config" --security-path "$BUILD_ROOT/security" --disable-sandbox "$@"
