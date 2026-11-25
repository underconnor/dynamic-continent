#!/bin/bash
set -euo pipefail
repo="$(cd "$(dirname "$0")/.." && pwd)"
output="${1:-$repo/build/agenda-qa}"
if [[ $# -gt 0 ]]; then shift; fi
fixture="$output/AgendaChecks.app/Contents"
mkdir -p "$fixture/MacOS" "$fixture/Resources/Localization"
cat > "$fixture/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>kr.flyjung.DynamicContinent.QA.Agenda</string>
<key>CFBundleExecutable</key><string>AgendaChecks</string>
<key>CFBundlePackageType</key><string>APPL</string>
</dict></plist>
PLIST
cp "$repo/Resources/Localization/"*-en.json "$fixture/Resources/Localization/"
binary="$fixture/MacOS/AgendaChecks"
xcrun swiftc -swift-version 6 "$repo/Sources/Host/DCLocalization.swift" \
    "$repo/Sources/Host/NotchShelfView.swift" "$repo/Sources/Host/NotchShelfDashboard.swift" \
    "$repo/Sources/Host/NotchShelfTools.swift" "$repo/Sources/Host/ShelfCatalog.swift" "$repo/Sources/Host/NotchDropPanels.swift" \
    "$repo/Sources/Host/ShelfWorldClock.swift" "$repo/Sources/Host/ShelfPhotoWidget.swift" \
    "$repo/Sources/Host/AIProviderMark.swift" \
    "$repo/Sources/Host/ShelfAgenda.swift" "$repo/QA/AgendaChecks.swift" -o "$binary"
"$binary" "$output" "$@"
