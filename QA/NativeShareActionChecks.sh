#!/bin/bash
set -euo pipefail

root_dir=$(cd "$(dirname "$0")/.." && pwd)
work_dir=$(mktemp -d "${TMPDIR:-/tmp}/dynamic-continent-native-share.XXXXXXXX")
trap 'rm -r "$work_dir"' EXIT

cd "$root_dir"
xcrun swiftc -swift-version 6 -warnings-as-errors -emit-library -emit-module \
    -module-name IslandCore -emit-module-path "$work_dir/IslandCore.swiftmodule" \
    -Xlinker -install_name -Xlinker @rpath/libIslandCore.dylib \
    -o "$work_dir/libIslandCore.dylib" Sources/Core/*.swift
xcrun swiftc -swift-version 6 -warnings-as-errors -parse-as-library \
    -I "$work_dir" -L "$work_dir" -lIslandCore -Xlinker -rpath -Xlinker "$work_dir" \
    Sources/ActivityShared/ShareSessionActivityPhase.swift \
    Sources/ActivityShared/NativeActivityActionURL.swift \
    Sources/ActivityShared/NativeSessionActionDispatcher.swift \
    Sources/ActivityHost/NativeActivityBridge.swift Sources/ActivityHost/HostSessionActionRouting.swift \
    QA/NativeShareActionChecks.swift -o "$work_dir/native-share-checks"
"$work_dir/native-share-checks" "$work_dir"
