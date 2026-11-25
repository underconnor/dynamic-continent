#!/bin/bash
set -euo pipefail
repo="$(cd "$(dirname "$0")/.." && pwd)"
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
output="${1:?Usage: bash QA/check-world-clock.sh EVIDENCE_DIRECTORY}"
app="$work/WorldClockChecks.app/Contents"
host="$repo/Sources/Host"
mkdir -p "$app/MacOS" "$app/Resources/Localization" "$output"
cp "$repo"/Resources/Localization/*-en.json "$repo"/Resources/Localization/WorldClockCities.json "$app/Resources/Localization/"
cat > "$app/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>kr.flyjung.DynamicContinent.QA.WorldClock.$(uuidgen)</string>
<key>CFBundleExecutable</key><string>WorldClockChecks</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>LSBackgroundOnly</key><true/>
</dict></plist>
PLIST
binary="$app/MacOS/WorldClockChecks"
xcrun swiftc -swift-version 6 "$host/DCLocalization.swift" "$host/AIProviderMark.swift" \
    "$host/NotchDropPanels.swift" "$host/NotchShelfView.swift" "$host/NotchShelfDashboard.swift" \
    "$host/NotchShelfTools.swift" "$host/ShelfCatalog.swift" "$host/ShelfWorldClock.swift" "$host/ShelfPhotoWidget.swift" \
    "$host/ShelfWorldClockPicker.swift" "$repo/QA/ShelfWorldClockChecks.swift" -o "$binary"
"$binary" "$output"
