#!/bin/bash
set -euo pipefail

repo=$(cd "$(dirname "$0")/.." && pwd)
work=$(mktemp -d)
trap 'rm -r "$work"' EXIT
app="$work/PackingList.app/Contents"
mkdir -p "$app/MacOS" "$app/Resources"
bundle_id="kr.flyjung.DynamicContinent.QA.PackingList.$(uuidgen)"
cat > "$app/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>$bundle_id</string>
<key>CFBundleExecutable</key><string>packing-list-checks</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>LSBackgroundOnly</key><true/>
</dict></plist>
PLIST
ditto "$repo/Resources/Localization" "$app/Resources/Localization"

xcrun swiftc -swift-version 6 -warnings-as-errors -module-name IslandCore -parse-as-library -emit-library -emit-module \
    -emit-module-path "$work/IslandCore.swiftmodule" "$repo"/Sources/Core/*.swift -o "$work/libIslandCore.dylib"
xcrun swiftc -swift-version 6 -warnings-as-errors -parse-as-library -I "$work" -L "$work" -lIslandCore \
    -Xlinker -rpath -Xlinker "$work" "$repo/Sources/Host/DCLocalization.swift" \
    "$repo/Sources/Host/ShelfPackingList.swift" "$repo/QA/ShelfPackingListChecks.swift" -o "$app/MacOS/packing-list-checks"

if [[ $# -gt 0 ]]; then mkdir -p "$1"; fi
for language in ko en; do "$app/MacOS/packing-list-checks" "$language" "$@"; done
