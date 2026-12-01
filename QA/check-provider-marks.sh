#!/bin/bash
set -euo pipefail

if [[ $# -ne 1 ]]; then
    echo "Usage: bash QA/check-provider-marks.sh OUTPUT_DIRECTORY" >&2
    exit 2
fi

repo="$(cd "$(dirname "$0")/.." && pwd)"
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
app="$work/ProviderMarksQA.app/Contents"
mkdir -p "$app/Resources" "$app/MacOS"
cp -R "$repo/Resources/ProviderMarks" "$app/Resources/ProviderMarks"
cat > "$app/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>kr.flyjung.DynamicContinent.QA.ProviderMarks</string>
<key>CFBundleExecutable</key><string>ProviderMarksQA</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>LSBackgroundOnly</key><true/>
</dict></plist>
PLIST
xcrun swiftc -swift-version 6 -parse-as-library "$repo/Sources/Host/AIProviderMark.swift" \
    "$repo/QA/ProviderMarkAppearanceChecks.swift" -o "$app/MacOS/ProviderMarksQA"
"$app/MacOS/ProviderMarksQA" "$1"
