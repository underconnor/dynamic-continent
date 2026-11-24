#!/bin/bash
set -euo pipefail
project_dir=$(cd "$(dirname "$0")/.." && pwd)
script_dir="$HOME/Library/Application Scripts/kr.flyjung.DynamicContinent"
mkdir -p "$script_dir"
stage=$(mktemp -d "$script_dir/.dc-usage.XXXXXXXX")
trap 'rm -rf "$stage"' EXIT
xcrun swiftc -O "$project_dir/Tools/CodexUsageQuery.swift" -o "$stage/codex-usage"
codesign --force --sign - --identifier kr.flyjung.DynamicContinent.usage "$stage/codex-usage"
chmod 700 "$stage/codex-usage"
target="$script_dir/codex-usage"
if [[ -e "$target" || -L "$target" ]]; then
    if [[ -L "$target" || ! -f "$target" ]] || ! signature=$(codesign -dv "$target" 2>&1) \
        || ! grep -Fxq 'Identifier=kr.flyjung.DynamicContinent.usage' <<<"$signature"; then
        echo "An existing user script occupies $target" >&2
        exit 1
    fi
fi
mv -f "$stage/codex-usage" "$target"
echo "$target"
