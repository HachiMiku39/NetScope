# Sourced by the build and test scripts. Leave the installed toolchain unchanged.
# Some preview CLT distributions contain a legacy private PackageDescription
# interface alongside the current public interface and dylib. Swift prefers the
# private one, causing manifest ABI failures. Shadow only that mismatched module.
if [[ -z "${SWIFTPM_CUSTOM_LIBS_DIR:-}" ]]; then
    TOOLCHAIN_BIN="$(dirname "$(xcrun --find swift)")"
    MANIFEST_API="$TOOLCHAIN_BIN/../lib/swift/pm/ManifestAPI"
    if [[ ! -d "$MANIFEST_API" && -d /Library/Developer/CommandLineTools/usr/lib/swift/pm/ManifestAPI ]]; then
        MANIFEST_API=/Library/Developer/CommandLineTools/usr/lib/swift/pm/ManifestAPI
    fi
    PUBLIC_INTERFACE="$MANIFEST_API/PackageDescription.swiftmodule/arm64-apple-macos.swiftinterface"
    PRIVATE_INTERFACE="$MANIFEST_API/PackageDescription.swiftmodule/arm64-apple-macos.private.swiftinterface"
    if [[ -f "$PUBLIC_INTERFACE" && -f "$PRIVATE_INTERFACE" ]] &&
       grep -q 'swiftLanguageModes' "$PUBLIC_INTERFACE" &&
       ! grep -q 'swiftLanguageModes' "$PRIVATE_INTERFACE"; then
        SHADOW_API="$BUILD_ROOT/manifest-libs/ManifestAPI"
        mkdir -p "$SHADOW_API/PackageDescription.swiftmodule"
        for MODULE_ARCH in arm64 x86_64; do
            cp "$MANIFEST_API/PackageDescription.swiftmodule/$MODULE_ARCH-apple-macos.swiftinterface" "$SHADOW_API/PackageDescription.swiftmodule/"
        done
        ln -sf "$MANIFEST_API/libPackageDescription.dylib" "$SHADOW_API/libPackageDescription.dylib"
        export SWIFTPM_CUSTOM_LIBS_DIR="$BUILD_ROOT/manifest-libs"
    fi
fi
