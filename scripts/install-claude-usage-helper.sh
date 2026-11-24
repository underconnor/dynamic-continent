#!/bin/bash
set -euo pipefail
project_dir=$(cd "$(dirname "$0")/.." && pwd)
script_dir="$HOME/Library/Application Scripts/kr.flyjung.DynamicContinent"
mkdir -p "$script_dir"
stage=$(mktemp -d "$script_dir/.dc-claude-usage.XXXXXXXX")
trap 'if [[ -e "$stage/claude-usage" ]]; then unlink "$stage/claude-usage"; fi; rmdir "$stage"' EXIT
identifier=kr.flyjung.DynamicContinent.claude-usage
xcrun swiftc -O "$project_dir/Sources/Host/ClaudeUsageData.swift" \
    "$project_dir/Tools/ClaudeUsageTerminal.swift" "$project_dir/Tools/ClaudeUsageQuery.swift" -o "$stage/claude-usage"
codesign --force --sign - --identifier "$identifier" "$stage/claude-usage"
chmod 700 "$stage/claude-usage"
target="$script_dir/claude-usage"
if [[ -e "$target" || -L "$target" ]]; then
    if [[ -L "$target" || ! -f "$target" ]] || ! signature=$(codesign -dv "$target" 2>&1) \
        || ! grep -Fxq "Identifier=$identifier" <<<"$signature"; then
        echo "An existing user script occupies $target" >&2
        exit 1
    fi
fi
mv -f "$stage/claude-usage" "$target"
printf '%s\n' "$target"
