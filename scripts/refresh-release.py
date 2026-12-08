"""Refresh the site download and release copy from a verified macOS DMG."""

import argparse
from pathlib import Path
import plistlib
import re
from shutil import copy2
import subprocess
from tempfile import TemporaryDirectory

from promo_release import LLMS_COPY, READMES, VERSION_PATTERN, Release, read_release, read_release_copy, validate_download_copy

ROOT = Path(__file__).resolve().parent.parent
APP_ID = "kr.flyjung.DynamicContinent"
DEVELOPMENT = "docs/development.md"


def verify_dmg(image, mount, version, build):
    subprocess.run(
        ["hdiutil", "attach", str(image), "-readonly", "-nobrowse", "-noautoopen", "-mountpoint", str(mount)],
        check=True, stdout=subprocess.DEVNULL,
    )
    try:
        apps = list(mount.glob("*.app/Contents/Info.plist"))
        if len(apps) != 1:
            raise ValueError("Expected one app's Info.plist at the root of the DMG.")
        with apps[0].open("rb") as plist:
            info = plistlib.load(plist)
        actual = (info.get("CFBundleIdentifier"), info.get("CFBundleShortVersionString"),
                  str(info.get("CFBundleVersion")))
        if actual != (APP_ID, version, build):
            raise ValueError(f"Expected {APP_ID} {version} build {build}. DMG contains {actual!r}.")
    finally:
        subprocess.run(["hdiutil", "detach", str(mount)], check=True, stdout=subprocess.DEVNULL)


def update_release_copy(sources, current, target, build):
    changes = {}
    for name, source in sources.items():
        source = source.replace(current.label, target.label).replace(current.installer, target.installer)
        if name in READMES:
            source = source.replace(f"/badge/version-{current.version}-", f"/badge/version-{target.version}-")
            badge = "Version" if name == "README.md" else "버전"
            source = source.replace(f'alt="{badge} {current.version}"', f'alt="{badge} {target.version}"')
        if name in LLMS_COPY:
            source = source.replace(current.checksum, target.checksum)
            for language in LLMS_COPY[name]:
                source = source.replace(f"({current.size(language)})", f"({target.size(language)})")
            release_line = rf"^((?:Current notarized release: )?{re.escape(target.label)} \([^)]+\) · (?:Build|빌드) )[0-9]+"
            source, count = re.subn(release_line, lambda match: match[1] + build, source, flags=re.MULTILINE)
            if count != len(LLMS_COPY[name]):
                raise ValueError(f"{name}: expected {len(LLMS_COPY[name])} release build labels.")
        changes[name] = source
    return changes


def replace_files(work, replacements, retired):
    backups = {}
    affected = list(replacements)
    if retired is not None:
        affected.append(retired)
    for index, path in enumerate(affected):
        if path.is_file():
            backup = work / f"backup-{index}"
            copy2(path, backup)
            backups[path] = backup
    touched = []
    try:
        for path, staged in replacements.items():
            staged.replace(path)
            touched.append(path)
        if retired is not None:
            retired.unlink()
    except BaseException:
        for path in reversed(touched):
            if path in backups:
                backups[path].replace(path)
            else:
                path.unlink(missing_ok=True)
        raise


def refresh(dmg, version, build):
    if not re.fullmatch(VERSION_PATTERN, version) or not re.fullmatch(r"[1-9][0-9]*", build):
        raise ValueError("Use a three-part version and a positive integer build number.")
    docs = ROOT / "docs"
    current = read_release(docs)
    sources = read_release_copy(ROOT)
    validate_download_copy(sources, current)
    target = Release(version, dmg.read_bytes())
    updated = update_release_copy(sources, current, target, build)
    validate_download_copy(updated, target)
    development = (ROOT / DEVELOPMENT).read_text(encoding="utf-8")
    sources[DEVELOPMENT] = development
    updated[DEVELOPMENT] = development.replace(
        f"build/dist/Dynamic-Continent-{current.version}.", f"build/dist/Dynamic-Continent-{version}.",
    )

    old_dmg = docs / current.installer
    new_dmg = docs / target.installer
    with TemporaryDirectory(prefix=".refresh-release-", dir=ROOT) as directory:
        work = Path(directory)
        image = work / "installer.dmg"
        image.write_bytes(target.data)
        verify_dmg(image, work / "mounted", version, build)
        image.chmod(old_dmg.stat().st_mode & 0o777)
        if read_release(docs) != current:
            raise ValueError("The site installer changed during verification. Run the refresh again.")
        replacements = {}
        for index, (name, source) in enumerate(sources.items()):
            path = ROOT / name
            if path.resolve() != path or path.read_text(encoding="utf-8") != source:
                raise ValueError(f"{name} changed during verification. Run the refresh again.")
            if updated[name] != source:
                staged = work / f"copy-{index}"
                staged.write_text(updated[name], encoding="utf-8")
                staged.chmod(path.stat().st_mode & 0o777)
                replacements[path] = staged
        if new_dmg != old_dmg and (new_dmg.exists() or new_dmg.is_symlink()):
            raise ValueError(f"The target installer path already exists: {new_dmg}")
        replacements[new_dmg] = image
        replace_files(work, replacements, old_dmg if new_dmg != old_dmg else None)
    print(f"Refreshed {version} build {build}: {target.size()}, SHA-256 {target.checksum}")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("dmg", type=Path)
    parser.add_argument("--version", required=True)
    parser.add_argument("--build", required=True)
    args = parser.parse_args()
    try:
        refresh(args.dmg, args.version, args.build)
    except (OSError, ValueError, subprocess.CalledProcessError) as error:
        parser.exit(1, f"{error}\n")
