#!/bin/bash
set -euo pipefail
repo="$(cd "$(dirname "$0")/.." && pwd)"
binary="$(mktemp -t dynamic-continent-weather-checks)"
trap 'rm "$binary"' EXIT
xcrun swiftc -swift-version 6 "$repo/Sources/Host/DCLocalization.swift" \
    "$repo/Sources/Host/ShelfWeatherDeviceLocation.swift" "$repo/Sources/Host/ShelfWeather.swift" \
    "$repo/QA/ShelfWeatherChecks.swift" -o "$binary"
"$binary"
