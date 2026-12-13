#!/bin/bash
set -euo pipefail
repo="$(cd "$(dirname "$0")/.." && pwd)"
if [[ $# -ne 1 ]]; then
    echo "Usage: $0 NOTARIZED_UPDATER_ZIP" >&2
    exit 2
fi
archive="$1"
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
sources=("$repo/Sources/Host/AppDistributionAPI.swift" "$repo/Sources/Host/UpdateControl.swift"
    "$repo/Sources/Host/UpdateArchive.swift")
xcrun swiftc -swift-version 6 -parse-as-library "${sources[@]}" "$repo/Sources/Host/UpdateValidation.swift" \
    "$repo/QA/UpdateArchiveChecks.swift" -o "$work/archive-checks"
xcrun swiftc -swift-version 6 -parse-as-library "${sources[@]}" "$repo/QA/UpdateSafetyChecks.swift" -o "$work/safety-checks"
xcrun python3 -c '
import sys
from zipfile import ZipFile, ZipInfo
with ZipFile(sys.argv[1], "w") as archive:
    for name, mode in (("Info.plist", 0o644), ("plain", 0o666), ("tool", 0o777)):
        item = ZipInfo("Dynamic Continent.app/Contents/" + name)
        item.create_system = 3
        item.external_attr = (0o100000 | mode) << 16
        archive.writestr(item, "synthetic fixture")
' "$work/modes.zip"
"$work/safety-checks" "$work/modes.zip"
"$work/archive-checks" "$archive"
