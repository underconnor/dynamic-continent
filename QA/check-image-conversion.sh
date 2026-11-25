#!/bin/bash
set -euo pipefail
repo="$(cd "$(dirname "$0")/.." && pwd)"
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
app="$work/ImageConversionChecks.app"
mkdir -p "$app/Contents/MacOS"
cat > "$app/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>kr.flyjung.DynamicContinent.QA.ImageConversion</string>
<key>CFBundleExecutable</key><string>ImageConversionChecks</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>LSBackgroundOnly</key><true/>
</dict></plist>
PLIST

# Isolate only the roster directory, retaining the production source resolution and vault.
python3 - "$repo" "$work" <<'PY'
from pathlib import Path
import sys
repo, work = map(Path, sys.argv[1:])
source = (repo / "Sources/Host/HostSessionModel.swift").read_text()
start = source.index("    init() {")
end = source.index("        } catch {", start)
source = source[:start] + """    init(directory: URL) {
        do {
            store = try SessionStore(directory: directory)
""" + source[end:]
(work / "HostSessionModel.swift").write_text(source)
PY

xcrun swiftc -swift-version 6 -emit-module -emit-library -static -module-name IslandCore \
    "$repo"/Sources/Core/*.swift -o "$work/libIslandCore.a"
xcrun swiftc -swift-version 6 -I "$work" -L "$work" -lIslandCore \
    "$repo/Sources/Host/DCLocalization.swift" "$repo/Sources/Host/DCShelfError.swift" \
    "$repo/Sources/Host/AIProviderMark.swift" "$repo/Sources/Host/NotchShelfView.swift" \
    "$repo/Sources/Host/NotchShelfDashboard.swift" "$repo/Sources/Host/NotchShelfTools.swift" "$repo/Sources/Host/ShelfCatalog.swift" \
    "$repo/Sources/Host/ShelfWorldClock.swift" "$repo/Sources/Host/ShelfPhotoWidget.swift" \
    "$repo/Sources/Host/NotchDropPanels.swift" "$repo/Sources/Host/SystemAirDrop.swift" \
    "$repo/Sources/ActivityHost/NativeActivityBridge.swift" "$work/HostSessionModel.swift" \
    "$repo/Sources/Host/ShelfImageConversion.swift" "$repo/QA/ImageConversionChecks.swift" \
    -o "$app/Contents/MacOS/ImageConversionChecks"
codesign --force --sign - --entitlements "$repo/Config/Host.entitlements" "$app"
"$app/Contents/MacOS/ImageConversionChecks"
