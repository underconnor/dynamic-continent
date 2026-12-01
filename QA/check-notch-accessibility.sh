#!/bin/bash
set -euo pipefail
if (( $# != 1 )); then
    echo 'Usage: bash QA/check-notch-accessibility.sh EVIDENCE_DIRECTORY' >&2
    exit 2
fi
repo="$(cd "$(dirname "$0")/.." && pwd)"
work="$(mktemp -d)"
fixturepid=""
export DC_QA_TOOL_BOARD_SUITE="kr.flyjung.DynamicContinent.QA.ToolBoard.$(uuidgen)"
export DC_QA_TOOL_FINDER_SUITE="kr.flyjung.DynamicContinent.QA.ToolBoard.$(uuidgen)"
cleanup() {
    if [[ -n "$fixturepid" ]]; then
        kill "$fixturepid" 2>/dev/null || true
        wait "$fixturepid" 2>/dev/null || true
    fi
    # Clear only the two suites allocated by this run. CFPreferences can recreate
    # an empty plist after the Swift fixture removes its domain.
    local suite
    for suite in "$DC_QA_TOOL_BOARD_SUITE" "$DC_QA_TOOL_FINDER_SUITE"; do
        /usr/bin/defaults delete "$suite" 2>/dev/null || true
        rm -f "$HOME/Library/Preferences/$suite.plist"
    done
    rm -rf "$work"
}
trap cleanup EXIT
app="$work/NotchAccessibilityChecks.app/Contents"
mkdir -p "$app/MacOS" "$app/Resources/Localization" "$1"
cp "$repo"/Resources/Localization/*-en.json "$app/Resources/Localization/"
cp "$repo"/Resources/Localization/WorldClockCities.json "$app/Resources/Localization/"
cp -R "$repo/Resources/ProviderMarks" "$app/Resources/ProviderMarks"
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
xcrun swiftc -swift-version 6 "$repo/Sources/Host/NotchShelfView.swift" "$repo/Sources/Host/NotchShelfDashboard.swift" "$repo/Sources/Host/NotchShelfTools.swift" "$repo/Sources/Host/ShelfCatalog.swift" "$repo/Sources/Host/NotchDropPanels.swift" \
    "$repo/Sources/Host/ShelfWorldClock.swift" "$repo/Sources/Host/ShelfWorldClockPicker.swift" "$repo/Sources/Host/ShelfPhotoWidget.swift" \
    "$repo/Sources/Host/DCLocalization.swift" "$repo/Sources/Host/AIProviderMark.swift" "$repo/QA/NotchAccessibilityChecks.swift" -o "$binary"
"$binary" "$1"
external_passed=0
external_skipped=0
for pane in tools dashboard allTools finderOffThree finderOffFour; do
    "$binary" --ax-fixture "$pane" &
    fixturepid=$!
    if "$binary" --ax-tree "$pane" "$fixturepid"; then
        external_passed=$((external_passed + 1))
    else
        status=$?
        if (( status != 77 )); then exit "$status"; fi
        external_skipped=$((external_skipped + 1))
    fi
    kill "$fixturepid" 2>/dev/null || true
    wait "$fixturepid" 2>/dev/null || true
    fixturepid=""
done
printf 'External AX scenarios: %d passed, %d skipped.\n' "$external_passed" "$external_skipped"
