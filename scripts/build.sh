#!/bin/bash
set -euo pipefail

root_dir=$(cd "$(dirname "$0")/.." && pwd)
sdk_version=$(xcrun --sdk macosx --show-sdk-version)
sdk_major=${sdk_version%%.*}
sdk_minor=${sdk_version#*.}
sdk_minor=${sdk_minor%%.*}
native_available=false
if (( sdk_major > 27 || (sdk_major == 27 && sdk_minor >= 3) )); then
    native_available=true
fi

case "${1:-auto}" in
    auto) if "$native_available"; then scheme=DynamicContinentNative; else scheme=DynamicContinent; fi ;;
    host) scheme=DynamicContinent ;;
    native)
        if ! "$native_available"; then
            echo "Native Live Activities require the macOS 27.3 SDK or later. Selected SDK: $sdk_version." >&2
            exit 2
        fi
        scheme=DynamicContinentNative ;;
    *) echo "Usage: $0 [auto|host|native]" >&2; exit 2 ;;
esac

configuration=${CONFIGURATION:-Debug}
derived_data=${DERIVED_DATA_PATH:-"$root_dir/build/DerivedData"}
# Keep products from the two schemes in separate directories so switching from
# the native build to the compatibility build cannot retain an obsolete plug-in.
if [[ $scheme == DynamicContinentNative && -z ${DERIVED_DATA_PATH:-} ]]; then
    derived_data="$root_dir/build/NativeDerivedData"
fi
build_args=(-project "$root_dir/DynamicContinent.xcodeproj" -scheme "$scheme"
    -configuration "$configuration" -destination 'platform=macOS' -derivedDataPath "$derived_data")
if [[ -n ${DEVELOPMENT_TEAM:-} ]]; then
    build_args+=("DEVELOPMENT_TEAM=$DEVELOPMENT_TEAM" "CODE_SIGN_IDENTITY=${CODE_SIGN_IDENTITY:-Apple Development}")
fi
if [[ -n ${DC_DIST_VERSION:-} ]]; then
    build_args+=("MARKETING_VERSION=$DC_DIST_VERSION")
fi
if [[ -n ${DC_DIST_BUILD:-} ]]; then
    build_args+=("CURRENT_PROJECT_VERSION=$DC_DIST_BUILD")
fi
xcodebuild "${build_args[@]}" build
echo "$derived_data/Build/Products/$configuration/Dynamic Continent.app"
