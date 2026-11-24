#!/bin/bash
set -euo pipefail
repo="$(cd "$(dirname "$0")/.." && pwd)"
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
app="$work/WritingToolChecks.app/Contents"
mkdir -p "$app/MacOS"
cat > "$app/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>kr.flyjung.DynamicContinent.QA.WritingTools</string>
<key>CFBundleExecutable</key><string>WritingToolChecks</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>LSBackgroundOnly</key><true/>
</dict></plist>
PLIST
binary="$app/MacOS/WritingToolChecks"
xcrun swiftc -swift-version 6 "$repo/Sources/Host/DCLocalization.swift" "$repo/Sources/Host/ShelfWritingTools.swift" "$repo/Sources/Host/ShelfQuickNote.swift" "$repo/QA/WritingToolChecks.swift" -o "$binary"
suite="$(uuidgen)"
"$binary" write "$suite"
"$binary" verify "$suite"
