#!/bin/bash
set -euo pipefail
repo="$(cd "$(dirname "$0")/.." && pwd)"
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
cd "$repo"
xcrun swiftc -swift-version 6 -parse-as-library \
  Sources/Host/AppDistribution.swift Sources/Host/AppDistributionAPI.swift \
  Sources/Host/UpdateControl.swift Sources/Host/UpdateValidation.swift \
  Sources/Host/DCLocalization.swift QA/AppDistributionChecks.swift -o "$work/app-distribution-checks"
"$work/app-distribution-checks"
