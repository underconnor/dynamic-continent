#!/bin/bash
set -euo pipefail
if (( $# != 1 )); then
    echo 'Usage: bash QA/check-notch-accessibility.sh EVIDENCE_DIRECTORY' >&2
    exit 2
fi
repo="$(cd "$(dirname "$0")/.." && pwd)"
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
app="$work/NotchAccessibilityChecks.app/Contents"
mkdir -p "$app/MacOS" "$1"
cat > "$app/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>kr.flyjung.DynamicContinent.QA.NotchAccessibility</string>
<key>CFBundleExecutable</key><string>NotchAccessibilityChecks</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>LSBackgroundOnly</key><true/>
</dict></plist>
PLIST
binary="$app/MacOS/NotchAccessibilityChecks"
xcrun swiftc -swift-version 6 "$repo/Sources/Host/NotchShelfView.swift" "$repo/Sources/Host/NotchDropPanels.swift" \
    "$repo/QA/NotchAccessibilityChecks.swift" -o "$binary"
"$binary" "$1"
