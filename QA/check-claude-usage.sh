#!/bin/bash
set -euo pipefail
project_dir=$(cd "$(dirname "$0")/.." && pwd)
build_dir="$project_dir/build/claude-usage-checks"
mkdir -p "$build_dir"
shared="$project_dir/Sources/Host/ClaudeUsageData.swift"
terminal="$project_dir/Tools/ClaudeUsageTerminal.swift"
xcrun swiftc -swift-version 6 -D CLAUDE_USAGE_QA "$shared" "$terminal" \
    "$project_dir/Tools/ClaudeUsageQuery.swift" -o "$build_dir/managed-fixture"
xcrun swiftc -swift-version 6 -D USAGE_AGENT_QA "$shared" "$terminal" \
    "$project_dir/Sources/Host/UsageAgent.swift" "$project_dir/Sources/Host/CodexUsageAppServer.swift" "$project_dir/Sources/Host/CodexUsageReader.swift" \
    "$project_dir/QA/ClaudeUsageChecks.swift" -o "$build_dir/checks"
"$build_dir/checks" "$build_dir/managed-fixture"
