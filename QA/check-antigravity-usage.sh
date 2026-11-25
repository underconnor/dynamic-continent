#!/bin/bash
set -euo pipefail
project_dir=$(cd "$(dirname "$0")/.." && pwd)
build_dir="$project_dir/build/antigravity-usage-checks"
mkdir -p "$build_dir"
shared="$project_dir/Sources/Host/AntigravityUsageData.swift"
xcrun swiftc -swift-version 6 -D ANTIGRAVITY_USAGE_QA \
    "$shared" "$project_dir/Tools/AntigravityUsageQuery.swift" -o "$build_dir/managed-fixture"
xcrun swiftc -swift-version 6 -D USAGE_AGENT_QA "$shared" \
    "$project_dir/Sources/Host/UsageAgent.swift" "$project_dir/Sources/Host/CodexUsageAppServer.swift" "$project_dir/Sources/Host/CodexUsageReader.swift" \
    "$project_dir/QA/AntigravityUsageChecks.swift" -o "$build_dir/checks"
"$build_dir/checks" --fixture-helper "$build_dir/managed-fixture" "$@"
