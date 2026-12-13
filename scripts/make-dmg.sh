#!/bin/bash
set -euo pipefail

profile=""
case $# in
    0) ;;
    2) [[ $1 == --notarize && -n $2 ]] && profile=$2 || { echo "Usage: $0 [--notarize KEYCHAIN_PROFILE]" >&2; exit 2; } ;;
    *) echo "Usage: $0 [--notarize KEYCHAIN_PROFILE]" >&2; exit 2 ;;
esac
repo="$(cd "$(dirname "$0")/.." && pwd)"
identity='Developer ID Application: HYUNHUN JUNG (W5CNT3DMCU)'
derived="${DERIVED_DATA_PATH:-"$repo/build/V0310b20Distribution"}"
output="${DC_DIST_OUTPUT:-"$repo/build/dist"}"
version="${DC_DIST_VERSION:-$(awk '$1 == "MARKETING_VERSION" && $2 == "=" { sub(/;$/, "", $3); print $3 }' \
    "$repo/DynamicContinent.xcodeproj/project.pbxproj" | sort -u)}"
if [[ ! "$version" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]]; then
    echo 'Expected one shared marketing version in the Xcode project.' >&2
    exit 1
fi
if [[ -n ${DC_DIST_BUILD:-} && ! $DC_DIST_BUILD =~ ^[1-9][0-9]*$ ]]; then
    echo 'Expected a positive distribution build number.' >&2
    exit 1
fi
name="Dynamic-Continent-$version"
for extension in dmg zip; do
    if [[ -e "$output/$name.$extension" || -L "$output/$name.$extension" ]]; then
        echo "Distribution artifact already exists: $output/$name.$extension" >&2
        exit 1
    fi
done
if [[ -n "$profile" ]] && ! xcrun notarytool history --keychain-profile "$profile" --no-progress >/dev/null 2>&1; then
    echo "The supplied Keychain profile did not pass notarytool history. No submission was made." >&2
    exit 1
fi

mkdir -p "$output"
lock="$output/.$name.lock"
if ! mkdir "$lock"; then
    echo "Another packaging run holds $lock" >&2
    exit 1
fi
work=""
mounted=false
cleanup() {
    if "$mounted"; then hdiutil detach "$mount" >/dev/null || return 1; fi
    if [[ -n "$work" ]]; then rm -rf "$work"; fi
    rmdir "$lock"
}
trap cleanup EXIT
for extension in dmg zip; do
    if [[ -e "$output/$name.$extension" || -L "$output/$name.$extension" ]]; then
        echo "Distribution artifact already exists: $output/$name.$extension" >&2
        exit 1
    fi
done

DEVELOPMENT_TEAM=W5CNT3DMCU CODE_SIGN_IDENTITY="$identity" CONFIGURATION=Release DERIVED_DATA_PATH="$derived" \
    "$repo/scripts/build.sh" host

host="$derived/Build/Products/Release/Dynamic Continent.app"
plist="$host/Contents/Info.plist"
test "$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$plist")" = "$version"
if [[ -n ${DC_DIST_BUILD:-} ]]; then
    test "$(/usr/libexec/PlistBuddy -c 'Print :CFBundleVersion' "$plist")" = "$DC_DIST_BUILD"
fi
test "$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$plist")" = kr.flyjung.DynamicContinent
executable=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleExecutable' "$plist")
xcrun python3 "$repo/QA/check-release-executable.py" "$host/Contents/MacOS/$executable"
dsym="$host.dSYM"
executable_uuids="$(xcrun dwarfdump --uuid "$host/Contents/MacOS/$executable" | awk '{print $2}')"
dsym_uuids="$(xcrun dwarfdump --uuid "$dsym" | awk '{print $2}')"
test -n "$executable_uuids" && test "$executable_uuids" = "$dsym_uuids"
printf 'Crash symbols: %s\nUUID: %s\n' "$dsym" "$dsym_uuids"

work="$(mktemp -d "$output/.dynamic-continent.XXXXXX")"
volume="$work/volume"
app="$volume/Dynamic Continent.app"
image="$work/$name.dmg"
archive="$work/$name.zip"
mount="$work/mounted"
mkdir -p "$volume" "$mount"

notarize_and_staple() {
    local submission_archive=$1 staple_target=$2 response submission result
    date -u '+Notary submission started %Y-%m-%dT%H:%M:%SZ'
    response="$(xcrun notarytool submit "$submission_archive" --keychain-profile "$profile" --output-format json)"
    printf '%s\n' "$response"
    submission="$(printf '%s' "$response" | /usr/bin/plutil -extract id raw -o - -)"
    result="$work/$submission.json"
    local wait_status=0
    xcrun notarytool wait "$submission" --keychain-profile "$profile" --output-format json --timeout 20m > "$result" || wait_status=$?
    cat "$result"
    if (( wait_status != 0 )) || [[ "$(/usr/bin/plutil -extract status raw -o - "$result")" != Accepted ]]; then
        xcrun notarytool log "$submission" --keychain-profile "$profile" || true
        return 1
    fi
    xcrun notarytool info "$submission" --keychain-profile "$profile" --output-format json
    date -u '+Notary acceptance confirmed %Y-%m-%dT%H:%M:%SZ'
    xcrun stapler staple "$staple_target"
    xcrun stapler validate "$staple_target"
}

ditto --norsrc --noqtn "$host" "$app"
bash "$repo/scripts/embed-usage-tools.sh" "$app"
bash "$repo/scripts/embed-updater.sh" "$app"
# Re-sign signed or unsigned nested code from the innermost leaf out. A
# Mach-O owned by a bundle gets its final signature when we sign that bundle.
xcrun python3 - "$app" "$identity" <<'PY'
import plistlib
import re
import subprocess
import sys
from pathlib import Path

app = Path(sys.argv[1]).resolve()
identity = sys.argv[2]
files = [path for path in app.rglob("*") if path.is_file() and not path.is_symlink()]
mach_o = re.compile(r"\bMach-O\b[^\n]*(?:executable|dynamically linked shared library|bundle)\b")


def is_mach_o(path):
    description = subprocess.check_output(["/usr/bin/file", "-b", path], text=True)
    return bool(mach_o.search(description))


def bundle_executable(plist):
    try:
        metadata = plistlib.loads(plist.read_bytes())
    except plistlib.InvalidFileException:
        return None
    if not isinstance(metadata, dict):
        return None
    name = metadata.get("CFBundleExecutable")
    if not isinstance(name, str) or Path(name).name != name:
        return None
    parent = plist.parent
    if parent.name == "Contents":
        return parent.parent, parent / "MacOS" / name
    if parent.name == "Resources":
        return parent.parent, parent.parent / name
    return parent, parent / name


executables = {path for path in files if is_mach_o(path)}
targets = set()
for plist in (path for path in files if path.name == "Info.plist"):
    bundle = bundle_executable(plist)
    if bundle is None:
        continue
    root, executable = bundle
    # The version's own Resources/Info.plist selects each versioned framework.
    if root.suffix == ".framework" and (root / "Versions").is_dir():
        continue
    if executable.resolve() in executables:
        executables.remove(executable.resolve())
        if root != app:
            targets.add(root)

for target in sorted(targets | executables, key=lambda path: (-len(path.parts), str(path))):
    subprocess.run(["/usr/bin/codesign", "--force", "--sign", identity, "--timestamp", "--options", "runtime",
                    "--preserve-metadata=identifier,entitlements", target], check=True)
    subprocess.run(["/usr/bin/codesign", "--verify", "--strict", target], check=True)
PY
# Xcode's direct build disables secure timestamps. Sign the distribution copy
# with the hardened runtime, a secure timestamp and only the host entitlements.
codesign --force --sign "$identity" --timestamp --options runtime \
    --entitlements "$repo/Config/Host.entitlements" "$app"
codesign --verify --deep --strict --verbose=2 "$app"
xcrun python3 "$repo/QA/check-bundled-usage.py" "$app"
xcrun python3 "$repo/QA/check-bundled-updater.py" "$app"
if [[ -n "$profile" ]]; then
    submission_zip="$work/Dynamic-Continent-$version-app-submission.zip"
    ditto -c -k --norsrc --noqtn --keepParent "$app" "$submission_zip"
    notarize_and_staple "$submission_zip" "$app"
    codesign --verify --deep --strict --verbose=2 "$app"
fi
ln -s /Applications "$volume/Applications"

# Write a one-leaf Finder metadata store. This avoids launching Finder or
# granting Automation just to position two icons on the read-only volume.
# On-disk layout reference: https://github.com/dmgbuild/ds_store
xcrun python3 - "$volume/.DS_Store" <<'PY'
import plistlib
import struct
import sys
from pathlib import Path


def integers(*values):
    return struct.pack(f">{len(values)}I", *values)


def entry(filename, attribute, kind, value):
    name = filename.encode("utf-16be")
    length = integers(len(value)) if kind == b"blob" else b""
    return integers(len(name) // 2) + name + attribute + kind + length + value


def plist_entry(attribute, properties):
    return entry(".", attribute, b"blob", plistlib.dumps(properties, fmt=plistlib.FMT_BINARY))


records = [
    plist_entry(b"bwsp", {
        "WindowBounds": "{{240, 160}, {520, 260}}",
        "ShowToolbar": False, "ShowSidebar": False, "ContainerShowSidebar": False,
        "ShowStatusBar": False, "ShowPathbar": False, "ShowTabView": False,
    }),
    entry(".", b"icvl", b"type", b"icnv"),
    plist_entry(b"icvp", {
        "viewOptionsVersion": 1, "backgroundType": 0, "arrangeBy": "none",
        "gridOffsetX": 0.0, "gridOffsetY": 0.0, "gridSpacing": 100.0,
        "scrollPositionX": 0.0, "scrollPositionY": 0.0, "showIconPreview": False,
        "iconSize": 100.0, "textSize": 13.0, "labelOnBottom": True, "showItemInfo": False,
    }),
    entry(".", b"vSrn", b"long", integers(1)),
    entry("Applications", b"Iloc", b"blob", integers(375, 108, 0xFFFFFFFF, 0xFFFF0000)),
    entry("Dynamic Continent.app", b"Iloc", b"blob", integers(145, 108, 0xFFFFFFFF, 0xFFFF0000)),
]

# Buddy allocator addresses are relative to the first four bytes. The low
# five address bits encode the allocation width as a power of two.
allocator, tree, leaf = 2048, 32, 4096
allocator_width, tree_width, leaf_width = 11, 5, 12
header = struct.pack(">I4sIII16s", 1, b"Bud1", allocator, 1 << allocator_width, allocator, bytes(16))
offsets = [allocator | allocator_width, tree | tree_width, leaf | leaf_width]
table = integers(len(offsets), 0, *offsets) + bytes(4 * (256 - len(offsets)))
directory = integers(1) + bytes([4]) + b"DSDB" + integers(1)
occupied = {tree_width, allocator_width, leaf_width}
free_lists = b"".join(
    integers(1, 1 << width) if 5 <= width <= 30 and width not in occupied else integers(0)
    for width in range(32)
)
superblock = integers(2, 0, len(records), 1, 1 << leaf_width)
page = integers(0, len(records)) + b"".join(records)
data = bytearray(4 + leaf + (1 << leaf_width))
data[:len(header)] = header
for offset, block in [(tree, superblock), (allocator, table + directory + free_lists), (leaf, page)]:
    data[4 + offset:4 + offset + len(block)] = block
Path(sys.argv[1]).write_bytes(data)
PY

# The disk-image copier carries OS-assigned provenance from the staging filesystem.
# Author an HFS+ image without those attributes, then clear the FinderInfo fields
# assigned by the hybrid author before compressing the volume.
hdiutil makehybrid -quiet -hfs -hfs-volume-name "Dynamic Continent" -hfs-openfolder "$volume" \
    -o "$work/hybrid.dmg" "$volume"
hdiutil convert "$work/hybrid.dmg" -quiet -format UDRW -o "$work/writable.dmg"
hdiutil attach "$work/writable.dmg" -readwrite -nobrowse -noautoopen -mountpoint "$mount"
mounted=true
xattr -c -r -s "$mount"
attributes="$(xattr -r -s "$mount")"
if [[ -n "$attributes" ]]; then
    printf 'Unexpected staging volume attributes:\n%s\n' "$attributes" >&2
    exit 1
fi
if [[ -n "$profile" ]]; then
    xcrun stapler validate "$mount/Dynamic Continent.app"
fi
hdiutil detach "$mount" >/dev/null
mounted=false
hdiutil convert "$work/writable.dmg" -quiet -format UDZO -o "$image"
codesign --sign "$identity" --timestamp --identifier kr.flyjung.DynamicContinent.disk-image "$image"
codesign --verify --strict --verbose=2 "$image"

if [[ -n "$profile" ]]; then
    notarize_and_staple "$image" "$image"
else
    echo "Notarization not requested. The DMG and updater ZIP will be signed without stapled tickets."
fi
ditto -c -k --norsrc --noqtn --keepParent "$app" "$archive"
mv "$image" "$archive" "$output/"
printf '%s\n' "$output/$name.dmg" "$output/$name.zip"
