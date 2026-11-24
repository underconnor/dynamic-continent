#!/bin/bash
set -euo pipefail

# Uses a logged-in macOS desktop and a synthetic camera source.
# Pass a directory to save PNGs rendered from the fixture popover.
root_dir=$(cd "$(dirname "$0")/.." && pwd)
work_dir=$(mktemp -d "${TMPDIR:-/tmp}/dynamic-continent-mirror.XXXXXXXX")
trap 'rm -r "$work_dir"' EXIT
cd "$root_dir"

plutil -lint Config/Host-Info.plist Config/Host.entitlements
plutil -extract NSCameraUsageDescription raw -expect string Config/Host-Info.plist >/dev/null
[[ $(plutil -extract com\\.apple\\.security\\.device\\.camera raw -expect bool Config/Host.entitlements) == true ]]

xcrun swiftc -swift-version 6 -warnings-as-errors -parse-as-library \
    Sources/Host/DCLocalization.swift Sources/Host/ShelfMirror.swift QA/MirrorChecks.swift -o "$work_dir/mirror-checks"
"$work_dir/mirror-checks" "$@"
