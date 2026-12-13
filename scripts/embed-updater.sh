#!/bin/bash
set -euo pipefail

repo="$(cd "$(dirname "$0")/.." && pwd)"
app="$1"
helper="$app/Contents/Helpers/Dynamic Continent Updater.app"
binary="$helper/Contents/MacOS/app-updater"
identifier=kr.flyjung.DynamicContinent.Updater
mkdir -p "$(dirname "$binary")"
cp "$repo/Config/Updater-Info.plist" "$helper/Contents/Info.plist"
for key in CFBundleVersion CFBundleShortVersionString; do
    value="$(plutil -extract "$key" raw -o - "$app/Contents/Info.plist")"
    plutil -replace "$key" -string "$value" "$helper/Contents/Info.plist"
done

host="$repo/Sources/Host"
xcrun swiftc -O -swift-version 6 -target arm64-apple-macos27.2 -parse-as-library \
    "$host/AppDistributionAPI.swift" "$host/UpdateControl.swift" "$host/UpdateValidation.swift" \
    "$host/UpdateArchive.swift" "$repo/Tools/AppUpdaterMain.swift" -o "$binary"
xcrun strip -S -x "$binary"
# The packager signs the enclosing bundle and this helper with Developer ID.
codesign --force --sign - --identifier "$identifier" --entitlements "$repo/Config/UsageSetup.entitlements" "$helper"
