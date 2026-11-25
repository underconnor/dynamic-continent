#!/bin/bash
set -euo pipefail
repo="$(cd "$(dirname "$0")/.." && pwd)"
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
app="$work/AskAIPresentation.app/Contents"
mkdir -p "$app/MacOS" "$app/Resources"
cat > "$app/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>kr.flyjung.DynamicContinent.QA.AskAIPresentation</string>
<key>CFBundleExecutable</key><string>AskAIPresentation</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>LSBackgroundOnly</key><true/>
</dict></plist>
PLIST
cp -R "$repo/Resources/Localization" "$app/Resources/"
# Compile the real inline panel chrome without unrelated desktop integrations.
python3 - "$repo/Sources/Host" "$work/IslandChrome.swift" <<'PY'
from pathlib import Path
import sys

source, target = (Path(value) for value in sys.argv[1:])
panel = (source / "NotchDropPanels.swift").read_text().split("@MainActor\nfinal class NotchFileDropView", 1)[0]
shelf = (source / "NotchShelfView.swift").read_text()
theme = shelf[shelf.index("enum NotchShelfTheme"):shelf.index("enum NotchShelfAccent")]
controls = shelf[shelf.index("@MainActor\nclass ShelfControl:"):]
theme_defaults = 'enum NotchShelfPreferences { static let themeKey = "shelfTheme" }\n'
target.write_text(panel + theme + theme_defaults + controls)
PY
host="$repo/Sources/Host"
binary="$app/MacOS/AskAIPresentation"
xcrun swiftc -swift-version 6 "$host/DCLocalization.swift" "$host/ShelfLanguageAIConnection.swift" \
    "$host/ShelfLanguageServices.swift" "$host/ShelfLanguageSettings.swift" "$host/ShelfLanguageTools.swift" \
    "$host/ShelfAskAIView.swift" "$work/IslandChrome.swift" "$repo/QA/ShelfAskAIPresentationChecks.swift" -o "$binary"
for language in korean english; do
    "$binary" "$language"
done
