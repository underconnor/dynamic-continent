#!/usr/bin/env bash
set -euo pipefail

if [[ $# != 2 ]]; then
    echo 'Usage: bash QA/prepare-next-live.sh BUILT_HOST QA_TEMP_DIRECTORY' >&2
    exit 2
fi
source_app=$1
qa_dir=$2
case "$qa_dir/" in
    "${TMPDIR%/}"/dynamic-continent-next.*/) ;;
    *) echo 'Use a dedicated dynamic-continent-next.* directory under TMPDIR.' >&2; exit 2 ;;
esac
[[ -d "$qa_dir" && ! -L "$qa_dir" ]]
repo=$(cd "$(dirname "$0")/.." && pwd)
qa_host="$qa_dir/Dynamic Continent Motion QA.app"
qa_backdrop="$qa_dir/Notch Backdrop QA.app"
if [[ -e "$qa_host" || -e "$qa_backdrop" ]]; then
    echo 'Create a fresh QA directory for each build.' >&2
    exit 2
fi

ditto "$source_app" "$qa_host"
codesign -d --entitlements :- "$source_app" > "$qa_dir/host-entitlements.plist" 2>/dev/null
python3 - "$qa_host/Contents/Info.plist" "$qa_dir/host-entitlements.plist" <<'PY'
import pathlib
import plistlib
import sys

info, entitlements = map(pathlib.Path, sys.argv[1:])
data = plistlib.loads(info.read_bytes())
policy = plistlib.loads(entitlements.read_bytes())
assert data["CFBundleIdentifier"] == "kr.flyjung.DynamicContinent"
assert data["LSUIElement"] is True and policy["com.apple.security.app-sandbox"] is True
assert not policy.get("com.apple.security.application-groups")

identifier = "kr.flyjung.DynamicContinent.QA.NotchMotion"
name = "Dynamic Continent Motion QA"
data.update(CFBundleIdentifier=identifier, CFBundleName=name, CFBundleDisplayName=name)
for entry in data["NSServices"]:
    entry["NSPortName"] = name
    entry["NSMenuItem"] = {"default": name + "에 파일 추가"}
for entry in data["CFBundleURLTypes"]:
    entry["CFBundleURLName"] = identifier + ".session"
    entry["CFBundleURLSchemes"] = ["dynamiccontinent-motion-qa"]
info.write_bytes(plistlib.dumps(data))
PY
codesign --force --sign - --entitlements "$qa_dir/host-entitlements.plist" "$qa_host"
codesign --verify --strict "$qa_host"

mkdir -p "$qa_backdrop/Contents/MacOS"
xcrun swiftc -parse-as-library "$repo/QA/NotchBackdrop.swift" \
    -o "$qa_backdrop/Contents/MacOS/qa-backdrop"
python3 - "$qa_backdrop/Contents/Info.plist" <<'PY'
import pathlib
import plistlib
import sys

pathlib.Path(sys.argv[1]).write_bytes(plistlib.dumps({
    "CFBundleIdentifier": "kr.flyjung.DynamicContinent.QA.NotchBackdrop",
    "CFBundleExecutable": "qa-backdrop",
    "CFBundleName": "Notch Backdrop QA",
    "CFBundlePackageType": "APPL",
    "LSUIElement": True,
}))
PY
codesign --force --sign - "$qa_backdrop"
codesign --verify --strict "$qa_backdrop"

xcrun swiftc -parse-as-library "$repo/QA/NotchHoverDrive.swift" -o "$qa_dir/hover-drive"
xcrun swiftc -O -parse-as-library "$repo/QA/NotchMotionCapture.swift" -o "$qa_dir/motion-capture"
xcrun swiftc -parse-as-library "$repo/QA/NotchNextUI.swift" -o "$qa_dir/next-ui"
xcrun swiftc -parse-as-library "$repo/QA/NotchDrag.swift" -o "$qa_dir/finder-drag"
printf '%s\n' "$qa_host" "$qa_backdrop"
