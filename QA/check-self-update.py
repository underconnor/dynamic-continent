#!/usr/bin/env python3
"""Exercise the real self-updater with a local service and isolated signed bundles."""
import base64
import hashlib
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
import json
import os
from pathlib import Path
import plistlib
import shutil
import signal
import subprocess
import sys
import tempfile
import threading
import time
from zipfile import ZipFile, ZipInfo

ROOT = Path(__file__).resolve().parent.parent
IDENTIFIER = "kr.flyjung.DynamicContinent.QA.Update26"
TEAM = "W5CNT3DMCU"
GROUP = TEAM + "." + IDENTIFIER + ".UsageControl"
SIGNER = "Developer ID Application: HYUNHUN JUNG (W5CNT3DMCU)"
SERVICE = IDENTIFIER + ".UsageSetup.UsageQueries"
MAIL = Path.home() / "Library/Group Containers" / GROUP
ZIP_NAME = "Dynamic-Continent-0.3.12.zip"
WANT_NOTARY = "--notarize" in sys.argv


def run(*args, **kwargs):
    result = subprocess.run(args, capture_output=True, text=True, timeout=kwargs.pop("timeout", 60), **kwargs)
    if result.returncode:
        raise RuntimeError(f"{Path(args[0]).name}: {result.stderr.strip()}")
    return result.stdout


class Packages(BaseHTTPRequestHandler):
    payload = b""

    def do_GET(self):
        if self.path != f"/releases/dynamic-continent/{ZIP_NAME}":
            self.send_error(404)
            return
        self.send_response(200)
        self.send_header("Content-Length", str(len(type(self).payload)))
        self.end_headers()
        self.wfile.write(type(self).payload)

    def log_message(self, *_):
        pass


def wait(probe, label, timeout=30):
    deadline = time.monotonic() + timeout
    while time.monotonic() < deadline:
        result = probe()
        if result:
            return result
        time.sleep(0.05)
    raise RuntimeError(f"Timed out waiting for {label}")


def write_plist(path, data):
    path.write_bytes(plistlib.dumps(data))


def bundle(app, identifier, build, program, background):
    executable = app / "Contents/MacOS" / program
    executable.parent.mkdir(parents=True)
    write_plist(app / "Contents/Info.plist", {
        "CFBundleIdentifier": identifier, "CFBundleVersion": str(build), "CFBundleShortVersionString": f"0.3.{build - 14}",
        "LSMinimumSystemVersion": "27.2", "CFBundleExecutable": program, "CFBundlePackageType": "APPL",
        ("LSBackgroundOnly" if background else "LSUIElement"): True,
    })
    return executable


def build_info(app):
    return plistlib.loads((app / "Contents/Info.plist").read_bytes())["CFBundleVersion"]


def read_mail(name):
    try:
        return (MAIL / name).read_text()
    except FileNotFoundError:
        return ""


def status():
    return json.loads(read_mail("app-update-status.json") or "{}")


def process_paths(scratch):
    rows = subprocess.check_output(["ps", "-ax", "-o", "pid=,comm="], text=True).splitlines()
    for line in rows:
        parts = line.strip().split(maxsplit=1)
        if len(parts) == 2 and parts[1].startswith(str(scratch) + "/") and "/Contents/MacOS/" in parts[1]:
            yield int(parts[0]), parts[1]


def stop_fixture(scratch, matching):
    for pid, path in list(process_paths(scratch)):
        if matching(path):
            try:
                os.kill(pid, signal.SIGTERM)
            except ProcessLookupError:
                pass
    wait(lambda: not any(matching(path) for _, path in process_paths(scratch)), "fixture shutdown")


def main():
    assert IDENTIFIER.startswith("kr.flyjung.DynamicContinent.QA.")
    server = ThreadingHTTPServer(("127.0.0.1", 0), Packages)
    serving = threading.Thread(target=server.serve_forever, daemon=True)
    serving.start()
    with tempfile.TemporaryDirectory(prefix="dc-update26-") as temporary:
        stage = Path(temporary).resolve()
        launch_dir = stage / "Applications"
        launch_dir.mkdir()
        old = launch_dir / "Dynamic Continent.app"
        distribution = stage / "Candidate"
        distribution.mkdir()
        new = distribution / "Dynamic Continent.app"

        # Only the generated public key goes into a QA executable.
        private = stage / "fixture-key.pem"
        public = run("node", "-e", """
const c = require("node:crypto"), fs = require("node:fs");
const key = c.generateKeyPairSync("ed25519");
fs.writeFileSync(process.argv[1], key.privateKey.export({format:"pem",type:"pkcs8"}), { mode: 0o600 });
process.stdout.write(Buffer.from(key.publicKey.export({format:"jwk"}).x, "base64url").toString("base64"));
""", private).strip()
        config = stage / "UpdateFixtureConfiguration.swift"
        config.write_text(f"""import Foundation
enum UpdateFixtureConfiguration {{
    static let hostIdentifier = "{IDENTIFIER}"
    static let origin = URL(string: "http://127.0.0.1:{server.server_port}")!
    static let publicKey = Data(base64Encoded: "{public}")!
    static let assessCandidates = {str(WANT_NOTARY).lower()}
    static let installRoot = URL(fileURLWithPath: {json.dumps(str(launch_dir))}, isDirectory: true)
}}
""")
        host_entitlements = stage / "host.plist"
        helper_entitlements = stage / "helper.plist"
        group = {"com.apple.security.application-groups": [GROUP]}
        write_plist(helper_entitlements, group)
        write_plist(host_entitlements, {**group,
            "com.apple.security.app-sandbox": True,
            "com.apple.security.temporary-exception.mach-lookup.global-name": [SERVICE]})

        def sign(path, entitlements=helper_entitlements, signer=SIGNER):
            flags = ["--timestamp"] if signer != "-" else []
            run("codesign", "--force", "--sign", signer, "--options", "runtime", *flags,
                "--entitlements", entitlements, path)

        def compile(out, sources, *generated):
            run("xcrun", "swiftc", "-O", "-swift-version", "6", "-parse-as-library",
                "-D", "UPDATE_FIXTURE", *(ROOT / f for f in sources), config, *generated, "-o", out)

        def usage(app, build, executable):
            setup = app / "Contents/Library/LoginItems/Dynamic Continent Usage.app"
            command = bundle(setup, IDENTIFIER + ".UsageSetup", build, "usage-setup", True)
            shutil.copy2(executable, command)
            agent = command.with_name("usage-agent")
            shutil.copy2(executable, agent)
            agents = setup / "Contents/Library/LaunchAgents"
            agents.mkdir(parents=True)
            write_plist(agents / (SERVICE + ".plist"), {
                "Label": SERVICE, "BundleProgram": "Contents/MacOS/usage-agent", "MachServices": {SERVICE: True}
            })
            sign(agent)
            sign(setup)
            return setup

        def zip_app(path, name):
            archive = stage / name
            run("ditto", "-c", "-k", "--norsrc", "--noqtn", "--keepParent", path, archive)
            return archive

        def envelope(blob, build=26, version="0.3.12", sha=None, wrong_key=False, bad_signature=False):
            payload = json.dumps({"schema": 1, "version": version, "build": build, "minimumSystemVersion": "27.2",
                "packagePath": f"/releases/dynamic-continent/Dynamic-Continent-{version}.zip",
                "sha256": sha if sha is not None else hashlib.sha256(blob).hexdigest()}, separators=(",", ":"))
            signature = run("node", "-e", """
const c=require("node:crypto"), fs=require("node:fs");
const key=process.argv[3] === "yes" ? c.generateKeyPairSync("ed25519").privateKey : fs.readFileSync(process.argv[1]);
process.stdout.write(c.sign(null, Buffer.from(process.argv[2]), key).toString("base64"));
""", private, payload, "yes" if wrong_key else "no").strip()
            if bad_signature:
                signature = ("A" if signature[0] != "A" else "B") + signature[1:]
            return json.dumps({"payload": base64.b64encode(payload.encode()).decode(), "signature": signature})

        def start(app, command):
            run("open", "-gn", app, "--args", command)
            return wait(lambda: read_mail("fixture-started"), "fixture launch")

        main_login = "--test-login-item" in sys.argv

        def scenario(name, blob, message, expected="authentication", app=old, action="--fixture-click"):
            if "--positive-only" in sys.argv:
                return
            Packages.payload = blob
            for file in ("fixture-started", "fixture-error", "fixture-refusal", "app-update-status.json"):
                (MAIL / file).unlink(missing_ok=True)
            (MAIL / "fixture-envelope.json").write_text(message)
            original = (app / "Contents/Info.plist").stat().st_ino
            running = start(app, action)
            assert running.startswith("25 ")
            result = wait(lambda: read_mail("fixture-refusal") or status().get("failure"), name)
            assert result == expected, (name, result, read_mail("fixture-error"))
            assert build_info(app) == "25" and (app / "Contents/Info.plist").stat().st_ino == original
            wait(lambda: not list(app.parent.glob(".dynamic-continent-update-*")), "refusal cleanup")
            if expected == "protectedLocation":
                assert not status()
                assert not any(path.endswith("/app-updater") for _, path in process_paths(stage))
            stop_fixture(stage, lambda path: path.startswith(str(app) + "/"))
            print(f"PASS {name}: refused with {result} and preserved the old installation", flush=True)

        try:
            old_binary = bundle(old, IDENTIFIER, 25, "FixtureHost", False)
            new_binary = bundle(new, IDENTIFIER, 26, "FixtureHost", False)
            updater = old / "Contents/Helpers/Dynamic Continent Updater.app"
            updater_binary = bundle(updater, IDENTIFIER + ".Updater", 25, "app-updater", True)

            for build, executable in [(25, old_binary), (26, new_binary)]:
                usage_version = stage / f"FixtureUsageV{build}.swift"
                usage_version.write_text(f"let fixtureUsageBuild = {build}\n")
                compile(executable, ["Sources/Host/UpdateControl.swift", "QA/UpdateFixtureHost.swift"], usage_version)
            old_usage = usage(old, 25, old_binary)
            usage(new, 26, new_binary)
            compile(updater_binary, ["Sources/Host/UpdateControl.swift", "Sources/Host/AppDistributionAPI.swift",
                "Sources/Host/UpdateArchive.swift", "Sources/Host/UpdateValidation.swift", "Tools/AppUpdaterMain.swift"])
            sign(updater)
            sign(old, host_entitlements)
            sign(new, host_entitlements)
            run("codesign", "--verify", "--deep", "--strict", old)
            if WANT_NOTARY:
                candidate_zip = zip_app(new, "notary-submission.zip")
                receipt = run("xcrun", "notarytool", "submit", candidate_zip, "--keychain-profile", "DC_NOTARY",
                              "--output-format", "json", "--wait", timeout=240)
                print(receipt.strip(), flush=True)
                assert json.loads(receipt)["status"] == "Accepted"
                run("xcrun", "stapler", "staple", new)
            good = zip_app(new, ZIP_NAME).read_bytes()

            start(old, "--fixture-idle")
            stop_fixture(stage, lambda path: path.startswith(str(old) + "/"))
            scenario("bad signature", good, envelope(good, bad_signature=True))
            scenario("cancelled request", good, envelope(good), "interrupted", action="--fixture-cancel")
            scenario("wrong key", good, envelope(good, wrong_key=True))
            scenario("SHA mismatch", good, envelope(good, sha="0" * 64))
            scenario("equal build", good, envelope(good, build=25))
            scenario("lower build", good, envelope(good, build=24))
            scenario("lower version with a higher build", good, envelope(good, version="0.3.10"))
            (MAIL / "fixture-reject-installed").touch()
            try:
                scenario("controlled post-exchange verification failure", good, envelope(good))
            finally:
                (MAIL / "fixture-reject-installed").unlink(missing_ok=True)
            scenario("malformed ZIP", b"not a zip", envelope(b"not a zip"), "archive")
            for kind, path, mode in [
                ("parent component", "Dynamic Continent.app/Contents/../fixture", 0o100644),
                ("link entry", "Dynamic Continent.app/Contents/fixture", 0o120777),
            ]:
                invalid_zip = stage / (kind + ".zip")
                with ZipFile(invalid_zip, "w") as archive:
                    member = ZipInfo(path)
                    member.create_system = 3
                    member.external_attr = mode << 16
                    archive.writestr(member, "fixture only")
                invalid = invalid_zip.read_bytes()
                scenario(kind, invalid, envelope(invalid), "archive")

            for kind in ("wrong identifier", "untrusted signing team", "tampered nested code"):
                copied = stage / kind / "Dynamic Continent.app"
                copied.parent.mkdir()
                run("ditto", new, copied)
                if kind == "wrong identifier":
                    plist = copied / "Contents/Info.plist"
                    info = plistlib.loads(plist.read_bytes())
                    info["CFBundleIdentifier"] = IDENTIFIER + ".Other"
                    write_plist(plist, info)
                    sign(copied, host_entitlements)
                elif kind == "untrusted signing team":
                    sign(copied, host_entitlements, signer="-")
                else:
                    with (copied / "Contents/Library/LoginItems/Dynamic Continent Usage.app/Contents/MacOS/usage-agent").open("ab") as worker:
                        worker.write(b"fixture")
                invalid = zip_app(copied, kind + ".zip").read_bytes()
                scenario(kind, invalid, envelope(invalid))

            launch_dir.chmod(0o555)
            try:
                scenario("unwritable installation", good, envelope(good), "location")
            finally:
                launch_dir.chmod(0o755)

            translocated = stage / "AppTranslocation" / old.name
            translocated.parent.mkdir()
            run("ditto", old, translocated)
            scenario("translocation path", good, envelope(good), "protectedLocation", app=translocated)
            for folder in ("Downloads", "Desktop", "Documents", "iCloud Drive"):
                exterior = stage / folder / old.name
                exterior.parent.mkdir()
                run("ditto", old, exterior)
                scenario(folder + " path", good, envelope(good), "protectedLocation", app=exterior)

            Packages.payload = good
            (MAIL / "fixture-envelope.json").write_text(envelope(good))
            if "--positive-only" not in sys.argv:
                (MAIL / "qa-pause-before-swap").touch()
            for file in ("fixture-started", "app-update-status.json"):
                (MAIL / file).unlink(missing_ok=True)
            if "--positive-only" not in sys.argv:
                start(old, "--fixture-click")
                wait(lambda: status().get("phase") == "installing", "pre-swap kill barrier")
                updater_pid = wait(lambda: next((pid for pid, path in process_paths(stage) if path.endswith("/app-updater")), 0), "updater PID")
                os.kill(updater_pid, signal.SIGKILL)
                assert build_info(old) == "25"
                run("codesign", "--verify", "--deep", "--strict", old)
                stop_fixture(stage, lambda path: path.startswith(str(old) + "/"))
                (MAIL / "qa-pause-before-swap").unlink()
                print("PASS SIGKILL before exchange leaves the old signed bundle intact", flush=True)

            # Reuse the exact server bytes and preserve the registered usage job across the exchange.
            run("open", "-gnW", old_usage)
            assert wait(lambda: read_mail("fixture-usage-registration"), "Usage registration") == "1"
            if main_login:
                (MAIL / "fixture-test-login").touch()
                run("open", "-gnW", old, "--args", "--fixture-login-on")
                assert read_mail("fixture-main-login") == "1", read_mail("fixture-main-login")
                (MAIL / "fixture-main-login").unlink()
            (MAIL / "fixture-test-usage").touch()
            for file in ("fixture-started", "app-update-status.json", "fixture-usage-build"):
                (MAIL / file).unlink(missing_ok=True)
            start(old, "--fixture-idle")
            assert wait(lambda: read_mail("fixture-usage-build"), "old registered agent") == "25"
            stop_fixture(stage, lambda path: path == str(old / "Contents/MacOS/FixtureHost"))
            for file in ("fixture-started", "fixture-usage-build"):
                (MAIL / file).unlink(missing_ok=True)
            start(old, "--fixture-click")
            def new_version_or_failure():
                if status().get("phase") == "failed":
                    raise RuntimeError(f"Positive fixture failed: {status()} {read_mail('fixture-updater-step')} {read_mail('fixture-error')}")
                value = read_mail("fixture-started")
                return value if value.startswith("26 ") else None

            new_start = wait(new_version_or_failure, "build 26 relaunch")
            assert new_start.split()[2] == "kept" and build_info(old) == "26"
            assert wait(lambda: read_mail("fixture-usage-build") == "26", "replacement registered agent")
            wait(lambda: status().get("phase") == "completed", "completed after relaunch")
            wait(lambda: not list(launch_dir.glob(".dynamic-continent-update-*")), "old staging cleanup")
            assert len([p for _, p in process_paths(stage) if p == str(old / "Contents/MacOS/FixtureHost")]) == 1
            run("codesign", "--verify", "--deep", "--strict", old)
            print("PASS 0.3.11 (25) → 0.3.12 (26), one verified relaunch, preferences and registered Usage agent retained", flush=True)
            if main_login:
                assert wait(lambda: read_mail("fixture-main-login"), "login item after relaunch") == "1"
                print("PASS the main app login registration also stayed enabled", flush=True)
        finally:
            print(f"Fixture final status: {read_mail('app-update-status.json')}", flush=True)
            active_setup = old / "Contents/Library/LoginItems/Dynamic Continent Usage.app"
            if active_setup.is_dir():
                stopped = subprocess.run(["open", "-gnW", active_setup, "--args", "--fixture-unregister"],
                                         capture_output=True, timeout=12)
                if stopped.returncode != 0:
                    print("Fixture unregister returned", stopped.returncode, flush=True)
            label = f"gui/{os.getuid()}/{SERVICE}"
            if subprocess.run(["launchctl", "print", label], capture_output=True).returncode == 0:
                subprocess.run(["launchctl", "bootout", label], capture_output=True, check=True)
            stop_fixture(stage, lambda path: True)
            if main_login and old.is_dir():
                run("open", "-gnW", old, "--args", "--fixture-login-off")
                print("Fixture main login after unregister:", read_mail("fixture-main-login"), flush=True)
            for identity in [IDENTIFIER, IDENTIFIER + ".Updater", IDENTIFIER + ".UsageSetup"]:
                subprocess.run(["tccutil", "reset", "All", identity], capture_output=True)
                for parent in ["Containers", "Application Scripts"]:
                    shutil.rmtree(Path.home() / "Library" / parent / identity, ignore_errors=True)
            shutil.rmtree(MAIL, ignore_errors=True)
            server.shutdown()
            server.server_close()


if __name__ == "__main__":
    main()
