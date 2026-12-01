"""Build recording helpers and re-sign an isolated, offline copy of a signed Host for each language."""
import argparse
import hashlib
import plistlib
import re
import shutil
import subprocess
from pathlib import Path

HERE = Path(__file__).resolve().parent
ROOT = HERE.parent.parent


def run(*args, output=False):
    return subprocess.check_output(args) if output else subprocess.run(args, check=True)


def plist(path, values):
    path.write_bytes(plistlib.dumps(values))


def text_hash(path):
    sections = run("xcrun", "otool", "-s", "__TEXT", "__text", path, output=True).splitlines()
    return hashlib.sha256(b"\n".join(sections[2:])).hexdigest()


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("app", type=Path)
    parser.add_argument("output", type=Path)
    parser.add_argument("--seed-executable", type=Path, help="Reuse an existing press fixture seeder.")
    parser.add_argument("--scope", default="", help="Optional suffix for separate press containers.")
    args = parser.parse_args()
    if args.scope and not re.fullmatch(r"[A-Za-z0-9]+", args.scope):
        parser.error("Scope must contain only ASCII letters or digits.")
    namespace = "kr.flyjung.DynamicContinent.QA.Press039" + ("." + args.scope if args.scope else "")
    app, out = args.app.resolve(), args.output.resolve()
    out.mkdir(parents=True, exist_ok=True)
    info = plistlib.loads((app / "Contents/Info.plist").read_bytes())
    assert info["CFBundleIdentifier"] == "kr.flyjung.DynamicContinent"
    assert not list((app / "Contents/PlugIns").glob("*.appex"))
    run("codesign", "--verify", "--deep", "--strict", app)
    original_binary = app / "Contents/MacOS" / info["CFBundleExecutable"]
    original_code = text_hash(original_binary)
    press_policy = out / "press-entitlements.plist"
    plist(press_policy, {"com.apple.security.app-sandbox": True})
    seed = out / "PressSeed"
    if args.seed_executable:
        shutil.copy2(args.seed_executable, seed)
    else:
        run("xcrun", "swiftc", "-O", "-parse-as-library", *sorted((ROOT / "Sources/Core").glob("*.swift")), HERE / "Seed.swift", "-o", seed)
    (out / "namespace").write_text(namespace)
    for language in ("ko", "en"):
        base = out / language
        base.mkdir(exist_ok=True)
        identifier = namespace + "." + language
        isolated = base / "Dynamic Continent Press.app"
        run("/usr/bin/ditto", app, isolated)
        data = dict(info)
        data.update(CFBundleIdentifier=identifier, CFBundleName="Dynamic Continent Press", CFBundleDisplayName="Dynamic Continent Press")
        data.pop("CFBundleURLTypes", None)
        data.pop("NSServices", None)
        plist(isolated / "Contents/Info.plist", data)
        run("codesign", "--force", "--sign", "-", "--entitlements", press_policy, isolated)
        run("codesign", "--verify", "--deep", "--strict", isolated)
        assert text_hash(isolated / "Contents/MacOS" / data["CFBundleExecutable"]) == original_code
        contents = base / "Seed.app/Contents"
        (contents / "MacOS").mkdir(parents=True, exist_ok=True)
        shutil.copy2(seed, contents / "MacOS/PressSeed")
        plist(contents / "Info.plist", dict(CFBundleIdentifier=identifier, CFBundlePackageType="APPL", CFBundleName="Press Seed",
                                             CFBundleExecutable="PressSeed", CFBundleVersion="1", LSUIElement=True))
        run("codesign", "--force", "--sign", "-", "--entitlements", press_policy, contents.parent)
        print(f"{language} product executable __text SHA-256 {original_code}")
    backdrop = out / "Press Backdrop.app/Contents"
    (backdrop / "MacOS").mkdir(parents=True, exist_ok=True)
    plist(backdrop / "Info.plist", dict(CFBundleIdentifier=namespace + ".StudioPaper",
        CFBundlePackageType="APPL", CFBundleName="Press Backdrop", CFBundleExecutable="Backdrop", CFBundleVersion="1", LSBackgroundOnly=True))
    run("xcrun", "swiftc", "-O", "-parse-as-library", HERE / "Backdrop.swift", "-o", backdrop / "MacOS/Backdrop")
    run("codesign", "--force", "--sign", "-", backdrop.parent)
    run("xcrun", "swiftc", "-O", "-parse-as-library", HERE / "Operate.swift", "-o", out / "operate")
    run("xcrun", "swiftc", "-O", "-parse-as-library", HERE / "Studio.swift", "-o", out / "studio")


if __name__ == "__main__":
    main()
