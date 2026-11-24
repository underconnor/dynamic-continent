#!/bin/bash
set -euo pipefail

repo=$(cd "$(dirname "$0")/.." && pwd)
work=$(mktemp -d)
trap 'rm -r "$work"' EXIT
app="$work/FileBrowserChecks.app/Contents"
mkdir -p "$app/MacOS" "$app/Resources"
cat > "$app/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>kr.flyjung.DynamicContinent.QA.EmbeddedFileBrowser</string>
<key>CFBundleExecutable</key><string>file-browser-checks</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>LSBackgroundOnly</key><true/>
</dict></plist>
PLIST
ditto "$repo/Resources/Localization" "$app/Resources/Localization"

xcrun swiftc -swift-version 6 -warnings-as-errors -module-name IslandCore -parse-as-library -emit-library -static \
    -emit-module -emit-module-path "$work/IslandCore.swiftmodule" "$repo"/Sources/Core/*.swift -o "$work/libIslandCore.a"
xcrun swiftc -swift-version 6 -warnings-as-errors -parse-as-library -I "$work" -L "$work" -lIslandCore \
    "$repo/Sources/Host/DCLocalization.swift" "$repo/Sources/Host/DCShelfError.swift" \
    "$repo/Sources/Host/ShelfImageConversion.swift" "$repo/Sources/Host/ShelfFileBrowser.swift" \
    "$repo/QA/ShelfFileBrowserChecks.swift" -o "$app/MacOS/file-browser-checks"

for language in ko en; do "$app/MacOS/file-browser-checks" "$language"; done
