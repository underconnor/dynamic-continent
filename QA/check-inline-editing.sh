#!/bin/bash
set -euo pipefail
repo="$(cd "$(dirname "$0")/.." && pwd)"
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
host="$repo/Sources/Host"
app="$work/InlineEditingChecks.app/Contents"
mkdir -p "$app/MacOS"
cat > "$app/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>kr.flyjung.DynamicContinent.QA.InlineEditing</string>
<key>CFBundleExecutable</key><string>InlineEditingChecks</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>LSUIElement</key><true/>
</dict></plist>
PLIST
xcrun swiftc -swift-version 6 \
    "$host/NotchShelfView.swift" "$host/NotchShelfDashboard.swift" "$host/NotchShelfTools.swift" "$host/NotchDropPanels.swift" \
    "$host/ShelfCatalog.swift" "$host/ShelfWorldClock.swift" "$host/ShelfPhotoWidget.swift" \
    "$host/ShelfWritingTools.swift" "$host/ShelfEditCommands.swift" "$host/ShelfScreenCapture.swift" \
    "$host/DCLocalization.swift" "$host/AIProviderMark.swift" "$repo/QA/InlineEditingChecks.swift" \
    -o "$app/MacOS/InlineEditingChecks"
# Keep the unhandled legacy test events and their input-method callbacks out of the current panel process.
"$app/MacOS/InlineEditingChecks" --legacy-panel
"$app/MacOS/InlineEditingChecks"
