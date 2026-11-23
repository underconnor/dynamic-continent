#!/bin/bash
set -euo pipefail

if (( $# != 1 )); then
    echo "Usage: bash QA/build-probe.sh FIXTURE_ROOT" >&2
    exit 2
fi

qa_dir=$(cd "$(dirname "$0")" && pwd)
/usr/bin/python3 "$qa_dir/fixtures.py" check "$1" >&2
fixture_root=$(cd "$1" && pwd -P)
bundle=$(mktemp -d "$fixture_root/AppKitProbe.XXXXXXXX")
app="$bundle/AppKitProbe.app"
contents="$app/Contents"
mkdir -p "$contents/MacOS"
cat > "$contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleIdentifier</key><string>kr.flyjung.DynamicContinent.QA.Probe</string>
    <key>CFBundleName</key><string>Dynamic Continent QA AirDrop Probe</string>
    <key>CFBundleExecutable</key><string>AppKitProbe</string>
    <key>CFBundlePackageType</key><string>APPL</string>
    <key>CFBundleShortVersionString</key><string>1.0</string>
    <key>CFBundleVersion</key><string>1</string>
</dict>
</plist>
PLIST
xcrun swiftc -swift-version 6 -parse-as-library "$qa_dir/AppKitProbe.swift" -o "$contents/MacOS/AppKitProbe"
/usr/bin/codesign --force --sign - "$app"
printf '%s\n' "$contents/MacOS/AppKitProbe"
