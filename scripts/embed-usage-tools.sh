#!/bin/bash
set -euo pipefail

repo="$(cd "$(dirname "$0")/.." && pwd)"
app="$1"
identifier=kr.flyjung.DynamicContinent.UsageSetup
helper="$app/Contents/Library/LoginItems/Dynamic Continent Usage.app"
programs="$helper/Contents/MacOS"
agents="$helper/Contents/Library/LaunchAgents"
mkdir -p "$programs" "$agents"
cp "$repo/Config/UsageSetup-Info.plist" "$helper/Contents/Info.plist"
cp "$repo/Config/$identifier.UsageQueries.plist" "$agents/"
for key in CFBundleVersion CFBundleShortVersionString; do
    value="$(/usr/bin/plutil -extract "$key" raw -o - "$app/Contents/Info.plist")"
    /usr/bin/plutil -replace "$key" -string "$value" "$helper/Contents/Info.plist"
done

host="$repo/Sources/Host"
tools="$repo/Tools"
compile() {
    local name="$1" code_id="$2"
    shift 2
    xcrun swiftc -O -swift-version 6 -target arm64-apple-macos27.2 "$@" -o "$programs/$name"
    xcrun strip -S -x "$programs/$name"
    /usr/bin/codesign --force --sign - --identifier "$code_id" "$programs/$name"
}

compile usage-agent "$identifier.UsageQueries" -D USAGE_AGENT_SERVICE -D USAGE_AGENT_BUNDLED \
    "$host/UsageAgent.swift" "$tools/UsageAgentMain.swift"
compile usage-setup "$identifier" "$host/UsageAgent.swift" "$tools/UsageSetupMain.swift"
compile codex-usage "$identifier.codex-usage" "$tools/CodexUsageQuery.swift"
compile claude-usage "$identifier.claude-usage" "$host/ClaudeUsageData.swift" \
    "$tools/ClaudeUsageTerminal.swift" "$tools/ClaudeUsageQuery.swift"
compile agy-usage "$identifier.agy-usage" "$host/AntigravityUsageData.swift" "$tools/AntigravityUsageQuery.swift"

# The distribution packager re-signs this app and its tools with Developer ID and keeps the entitlement.
/usr/bin/codesign --force --sign - --identifier "$identifier" --entitlements "$repo/Config/UsageSetup.entitlements" "$helper"
