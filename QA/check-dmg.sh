#!/bin/bash
set -euo pipefail

if (( $# != 3 )); then
    echo "Usage: $0 DISK_IMAGE UPDATER_ZIP HOST_ENTITLEMENTS" >&2
    exit 2
fi
dmg=$1
zip=$2
entitlements=$3
repo="$(cd "$(dirname "$0")/.." && pwd)"
for artifact in "$dmg" "$zip" "$entitlements"; do
    if [[ ! -f "$artifact" ]]; then
        echo "Missing distribution artifact: $artifact" >&2
        exit 1
    fi
done

scratch="$(mktemp -d)"
mount="$scratch/mounted"
mounted=false
cleanup() {
    if "$mounted"; then hdiutil detach "$mount" >/dev/null; fi
    rm -rf "$scratch"
}
trap cleanup EXIT
mkdir -p "$mount" "$scratch/unzipped"
hdiutil verify "$dmg"
codesign --verify --strict --verbose=2 "$dmg"
image_info="$(hdiutil imageinfo "$dmg")"
[[ "$image_info" == *'Format: UDZO'* ]]
image_signature="$(codesign -d --verbose=4 "$dmg" 2>&1)"
printf '%s\n' "$image_signature"
[[ "$image_signature" == *'Authority=Developer ID Application: HYUNHUN JUNG (W5CNT3DMCU)'* ]]
[[ "$image_signature" == *'Timestamp='* ]]
printf 'PASS compressed UDZO image has a timestamped Developer ID signature\n'
hdiutil attach "$dmg" -readonly -nobrowse -noautoopen -mountpoint "$mount"
mounted=true
test "$(readlink "$mount/Applications")" = /Applications
xcrun python3 - "$mount" "$zip" <<'PY'
import subprocess
import sys
from pathlib import Path, PurePosixPath
from zipfile import ZipFile

mount, archive = map(Path, sys.argv[1:])
assert {path.name for path in mount.iterdir()} == {"Dynamic Continent.app", "Applications", ".DS_Store"}
assert not any(path.name.startswith("._") for path in mount.rglob("*")), "AppleDouble in DMG"
assert not any(path.suffix == ".dSYM" for path in mount.rglob("*")), "Debug symbols in DMG"
attributes = subprocess.check_output(["/usr/bin/xattr", "-r", "-s", mount], text=True)
assert not attributes.strip(), f"Extended attributes in DMG:\n{attributes}"
with ZipFile(archive) as distribution:
    for name in distribution.namelist():
        parts = PurePosixPath(name).parts
        assert parts and parts[0] == "Dynamic Continent.app" and ".." not in parts, name
        assert not any(part.startswith("._") or part == "__MACOSX" for part in parts), name
        assert not any(part.endswith(".dSYM") for part in parts), name
print("PASS DMG has exactly three root items and both archives are free of extended metadata")
PY

# Independently read the two Finder icon positions and window settings.
xcrun python3 - "$mount/.DS_Store" <<'PY'
import plistlib
import struct
import sys
from pathlib import Path

data = Path(sys.argv[1]).read_bytes()
magic, signature, allocator, _, _ = struct.unpack_from(">I4sIII", data)
assert (magic, signature) == (1, b"Bud1")
count = struct.unpack_from(">I", data, allocator + 4)[0]
allocations = struct.unpack_from(f">{count}I", data, allocator + 12)
toc = allocator + 12 + ((count + 255) & ~255) * 4
assert struct.unpack_from(">IB4s", data, toc) == (1, 4, b"DSDB")
tree_index = struct.unpack_from(">I", data, toc + 9)[0]
leaf_index, _, record_count, nodes, _ = struct.unpack_from(">5I", data, (allocations[tree_index] & ~31) + 4)
leaf = (allocations[leaf_index] & ~31) + 4
assert nodes == 1 and struct.unpack_from(">II", data, leaf) == (0, record_count)
cursor = leaf + 8
records = {}
for _ in range(record_count):
    length = struct.unpack_from(">I", data, cursor)[0] * 2
    cursor += 4
    name = data[cursor:cursor + length].decode("utf-16be")
    cursor += length
    attribute, kind = struct.unpack_from(">4s4s", data, cursor)
    cursor += 8
    size = struct.unpack_from(">I", data, cursor)[0] if kind == b"blob" else 4
    if kind == b"blob":
        cursor += 4
    records[name, attribute] = data[cursor:cursor + size]
    cursor += size
window = plistlib.loads(records[".", b"bwsp"])
icons = plistlib.loads(records[".", b"icvp"])
assert window["WindowBounds"].endswith("{520, 260}}")
assert not window["ShowToolbar"] and not window["ShowSidebar"]
assert records[".", b"icvl"] == b"icnv" and icons["arrangeBy"] == "none"
app = struct.unpack_from(">II", records["Dynamic Continent.app", b"Iloc"])
applications = struct.unpack_from(">II", records["Applications", b"Iloc"])
assert (app, applications) == ((145, 108), (375, 108))
print(f"PASS Finder layout window={window['WindowBounds']} app={app} Applications={applications}")
PY

app="$scratch/Dynamic Continent.app"
ditto "$mount/Dynamic Continent.app" "$app"
codesign --verify --deep --strict --verbose=2 "$app"
signature="$(codesign -d --verbose=4 "$app" 2>&1)"
printf '%s\n' "$signature"
[[ "$signature" == *'Authority=Developer ID Application: HYUNHUN JUNG (W5CNT3DMCU)'* ]]
[[ "$signature" == *'TeamIdentifier=W5CNT3DMCU'* && "$signature" == *'(runtime)'* && "$signature" == *'Timestamp='* ]]
# This is the production usage-agent client's designated test, independent of the previous app requirement.
codesign --verify -R='anchor apple generic and certificate leaf[subject.OU] = "W5CNT3DMCU" and identifier "kr.flyjung.DynamicContinent" and entitlement["com.apple.security.app-sandbox"] exists' "$app"
printf 'PASS Developer ID host meets the usage helper client requirement\n'

version="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$app/Contents/Info.plist")"
build="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleVersion' "$app/Contents/Info.plist")"
test "$(basename "$dmg")" = "Dynamic-Continent-$version.dmg"
test "$(basename "$zip")" = "Dynamic-Continent-$version.zip"
ditto -x -k "$zip" "$scratch/unzipped"
unpacked="$scratch/unzipped/Dynamic Continent.app"
codesign --verify --deep --strict --verbose=2 "$unpacked"
for bundled_app in "$mount/Dynamic Continent.app" "$unpacked"; do
    xcrun python3 "$repo/QA/check-provider-mark-integrity.py" "$bundled_app/Contents/Resources/ProviderMarks"
done
cmp "$app/Contents/MacOS/Dynamic Continent" "$unpacked/Contents/MacOS/Dynamic Continent"
xcrun python3 "$repo/QA/check-release-executable.py" "$app/Contents/MacOS/Dynamic Continent"
codesign -d --entitlements - --xml "$app" > "$scratch/entitlements.plist"
xcrun python3 - "$entitlements" "$scratch/entitlements.plist" <<'PY'
import plistlib
import sys
from pathlib import Path

expected, actual = [plistlib.loads(Path(path).read_bytes()) for path in sys.argv[1:]]
assert actual == expected, sorted(actual)
print("PASS signed entitlements match the host configuration exactly")
PY
printf 'PASS updater ZIP and mounted DMG contain the same signed executable, version %s build %s\n' "$version" "$build"
printf 'Packaged executable SHA-256: %s\n' "$(shasum -a 256 "$app/Contents/MacOS/Dynamic Continent" | cut -d ' ' -f 1)"

assessment=0
spctl -a -t exec -vv "$app" || assessment=$?
printf 'Gatekeeper app assessment exit: %d\n' "$assessment"
assessment=0
spctl -a -t open --context context:primary-signature -vv "$dmg" || assessment=$?
printf 'Gatekeeper disk image assessment exit: %d\n' "$assessment"
ticket=0
xcrun stapler validate "$dmg" || ticket=$?
printf 'Stapled ticket validation exit: %d\n' "$ticket"
if (( ticket == 0 )); then
    xcrun stapler validate "$mount/Dynamic Continent.app"
    xcrun stapler validate "$unpacked"
    cmp "$app/Contents/CodeResources" "$unpacked/Contents/CodeResources"
    printf 'PASS mounted and unzipped apps contain the same stapled ticket\n'
fi
