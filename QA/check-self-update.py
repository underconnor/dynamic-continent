#!/usr/bin/env python3
"""Exercise the real self-updater with a local service and isolated signed bundles."""
import base64
import ctypes
import hashlib
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
import json
import os
from pathlib import Path
import plistlib
import re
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
# An unrelated app the updater must never signal (E12-S1).
VICTIM_ID = "kr.flyjung.DynamicContinent.QA.UpdateVictim"
MAIL = Path.home() / "Library/Group Containers" / GROUP
ZIP_NAME = "Dynamic-Continent-0.3.12.zip"
APP = "Dynamic Continent.app"
WANT_NOTARY = "--notarize" in sys.argv
# Only the post-exchange interference scenarios; skips the 23 refusal and upgrade checks.
POST_EXCHANGE_ONLY = "--post-exchange-only" in sys.argv
# Show the helper's own notice on screen for 3 s in the cases that need it (it is always recorded).
DISPLAY_NOTICE = "--display-notice" in sys.argv
# Build the updater helper from another checkout, e.g. an exported baseline, to show a red run.
UPDATER_SOURCE = Path(sys.argv[sys.argv.index("--updater-source") + 1]).resolve() if "--updater-source" in sys.argv else ROOT
# Build the fixture host's AppDistribution.swift (its updater launch configuration) from another tree.
HOST_SOURCE = Path(sys.argv[sys.argv.index("--host-source") + 1]).resolve() if "--host-source" in sys.argv else ROOT
LSREGISTER = "/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister"
POST_EXCHANGE_DELAYS = (0, 0.005, 0.01, 0.015, 0.02, 0.03, 0.04, 0.05, 0.06)
FLIP_RUNS = int(os.environ.get("DC_QA_FLIP_RUNS", "8"))
CHAIN_RUNS = int(os.environ.get("DC_QA_CHAIN_RUNS", "2"))
RENAME_SWAP = 0x2
# Run only the tagged post-exchange groups, e.g. `--only flipfolder,flipdeinit,stopmove`.
ONLY = set(sys.argv[sys.argv.index("--only") + 1].split(",")) if "--only" in sys.argv else None
USAGE_AGENT = "Contents/Library/LoginItems/Dynamic Continent Usage.app/Contents/MacOS/usage-agent"


def run(*args, **kwargs):
    result = subprocess.run(args, capture_output=True, text=True, timeout=kwargs.pop("timeout", 60), **kwargs)
    if result.returncode:
        raise RuntimeError(f"{Path(args[0]).name}: {result.stderr.strip()}")
    return result.stdout


class Packages(BaseHTTPRequestHandler):
    payload = b""
    extra = {}

    def do_GET(self):
        body = type(self).payload if self.path == f"/releases/dynamic-continent/{ZIP_NAME}" else type(self).extra.get(self.path)
        if body is None:
            self.send_error(404)
            return
        self.send_response(200)
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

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


def tree_digest(path):
    digest = hashlib.sha256()
    for item in sorted(path.rglob("*")):
        digest.update(str(item.relative_to(path)).encode())
        if item.is_file() and not item.is_symlink():
            digest.update(item.read_bytes())
    return digest.hexdigest()


def alive(pid):
    try:
        os.kill(pid, 0)
    except ProcessLookupError:
        return False
    except PermissionError:
        return True
    return True


def launch_records(folder):
    """Launch Services' records of the fixture bundles under `folder`, read with `lsappinfo list` only."""
    listing = subprocess.run(["lsappinfo", "list"], capture_output=True, text=True, timeout=30).stdout
    rows = []
    for block in re.split(r"\n(?=\s*\d+\) \")", listing):
        path = re.search(r'bundle path="([^"]*)"', block)
        if not path or not path.group(1).startswith(str(folder) + "/"):
            continue
        asn = re.search(r"ASN:0x0-(0x[0-9a-f]+):", block)
        pid = re.search(r"pid = (\d+)", block)
        version = re.search(r'Version="([^"]*)"', block)
        state = re.search(r"\((exited[^)]*)\)", block)
        children = re.search(r"childASNs: ((?:ASN:\S+: ?)+)", block)
        parent = re.search(r'parentASN="[^"]*" ASN:0x0-(0x[0-9a-f]+):', block)
        kind = "helper" if path.group(1).endswith("Updater.app") else f"host v{version.group(1) if version else '?'}"
        rows.append(f"{kind} {asn.group(1) if asn else '?'} pid={pid.group(1) if pid else '?'} "
                    f"{state.group(1) if state else 'running'}"
                    + (f" child={children.group(1).replace('ASN:0x0-', '').replace(':', '').split()}" if children else "")
                    + (f" parent={parent.group(1)}" if parent else ""))
    return rows


def stop_fixture(scratch, matching):
    for pid, path in list(process_paths(scratch)):
        if matching(path):
            try:
                os.kill(pid, signal.SIGTERM)
            except ProcessLookupError:
                pass
    wait(lambda: not any(matching(path) for _, path in process_paths(scratch)), "fixture shutdown")


PAYLOAD = """import AppKit
import Foundation
// A same-user payload: records that it ran, checks in with Launch Services, stays 20 s.
let line = "\\(getpid())\\n"
let marker = open(MARKER, O_WRONLY | O_CREAT | O_APPEND, 0o644)
if marker >= 0 { _ = line.withCString { write(marker, $0, strlen($0)) }; close(marker) }
let app = NSApplication.shared
app.setActivationPolicy(.accessory)
DispatchQueue.main.asyncAfter(deadline: .now() + 20) { exit(0) }
app.run()
"""
RUN_FILES = ("fixture-started", "fixture-error", "fixture-refusal", "app-update-status.json", "fixture-updater-step",
             "fixture-updater-timeline", "fixture-helper-notice", "fixture-helper-notice-shown", "fixture-language",
             "fixture-no-audit-token", "fixture-display-notice", "fixture-reject-installed", "qa-pause-before-swap",
             "fixture-chain", "fixture-envelope-26.json", "fixture-request-id", "fixture-quit")
NOTICE = {"en": ("The update couldn’t be completed.", "The previous version is at ", "Open Download Page", "Close"),
          "ko": ("업데이트를 완료하지 못했습니다.", "이전 버전은 ", "다운로드 페이지 열기", "닫기")}


class PostExchange:
    """Change the installed app right after the exchange, as a writer running as the same user can.

    The trigger is the install path's inode changing, which marks the exchange. Allowed end states:
    (a) the verified new app is installed and running, and `completed` was published;
    (b) the verified previous app is at the install path and the failure is shown;
    (c) no verified app could be placed: the helper told the user and the previous copy is visible.
    Forbidden: `completed` with other content, or a payload process still running.
    """

    def __init__(self, stage, install_root, pristine, candidate, package, start, run, message, payload):
        self.stage, self.root, self.pristine = stage, install_root, pristine
        self.start, self.run, self.message, self.payload = start, run, message, payload
        self.marker = stage / "payload-ran"
        self.results, self.runs = [], 0
        source = stage / "Payload.swift"
        source.write_text(PAYLOAD.replace("MARKER", json.dumps(str(self.marker))))
        self.payload_binary = stage / "payload-executable"
        run("xcrun", "swiftc", "-O", source, "-o", self.payload_binary, timeout=600)
        run("codesign", "--force", "--sign", "-", self.payload_binary)
        self.payload_app = stage / "PayloadBundle" / APP
        run("ditto", candidate, self.payload_app)
        shutil.copy2(self.payload_binary, self.payload_app / "Contents/MacOS/FixtureHost")
        run("codesign", "--force", "--sign", "-", self.payload_app)
        extracted = stage / "Extracted"
        extracted.mkdir()
        run("ditto", "-x", "-k", package, extracted)
        self.new_digest = tree_digest(extracted / APP)
        self.old_digest = tree_digest(pristine)
        # A separate running app, and a bundle that claims its id for the install path.
        self.victim_marker = stage / "victim-ran"
        victim_source = stage / "Victim.swift"
        victim_source.write_text(PAYLOAD.replace("MARKER", json.dumps(str(self.victim_marker))))
        self.victim_binary = stage / "victim-executable"
        run("xcrun", "swiftc", "-O", victim_source, "-o", self.victim_binary, timeout=600)
        self.victims = stage / "Victims"
        self.victim_app = self.victims / "Victim.app"
        shutil.copy2(self.victim_binary, bundle(self.victim_app, VICTIM_ID, 30, "Victim", False))
        run("codesign", "--force", "--sign", "-", self.victim_app)
        self.impostor_app = stage / "ImpostorBundle" / APP
        run("ditto", self.payload_app, self.impostor_app)
        metadata = self.impostor_app / "Contents/Info.plist"
        write_plist(metadata, {**plistlib.loads(metadata.read_bytes()), "CFBundleIdentifier": VICTIM_ID})
        run("codesign", "--force", "--sign", "-", self.impostor_app)

    def run_all(self):
        self.attempt("no interference", None, 0, expect="a", steps=("launched, checked by audit token", "finished launching"))
        self.attempt("no interference, pid and start time instead of an audit token", None, 0, expect="a",
                     switches=("fixture-no-audit-token",), steps=("launched, checked by pid", "finished launching"))
        for delay in POST_EXCHANGE_DELAYS:
            self.attempt(f"executable swapped +{delay * 1000:.0f} ms after the exchange", self.swap_executable, delay)
        for delay in POST_EXCHANGE_DELAYS:
            self.attempt(f"whole bundle swapped +{delay * 1000:.0f} ms after the exchange", self.swap_bundle, delay)
        # Later than the window above: after the launched process passed its first check.
        for action, label in ((self.swap_executable, "executable"), (self.swap_bundle, "whole bundle")):
            self.attempt(f"{label} swapped once the launched app passed its first running-code check", action, 0,
                         trigger="running code verified")
        for delay in (0, 0.002):
            self.attempt(f"original moved out of its stage name, executable swapped +{delay * 1000:.0f} ms",
                         self.move_stage_name, delay, expect="b")
        for language in ("en", "ko"):
            self.attempt(f"original moved and damaged, executable swapped, notice in {language}",
                         self.break_original, 0, expect="c", language=language)
        # E12-S1: nothing the helper cannot tie to this update is signalled.
        for delay in (0, 0.003, 0.008):
            self.attempt(f"bundle claiming a running app's id at the install path, +{delay * 1000:.0f} ms after the "
                         "launch request", self.claim_victim_id, delay, trigger="relaunching", victim=True)
        for delay in (0, 0.012, 0.03):
            self.attempt(f"install path replaced by a link to a folder of running apps +{delay * 1000:.0f} ms after the "
                         "exchange", self.link_to_victims, delay, victim=True)
        # E12-S2: the stage's name flipped with a link to an outside folder while the helper restores.
        for run in range(FLIP_RUNS):
            self.attempt(f"stage name flipped with a link to an outside copy during the restore, run {run + 1}",
                         self.flip_stage_name, 0, tag="flipstage")
        # E12-T1: the install folder's own name flipped with a link while the helper recovers.
        for run in range(FLIP_RUNS):
            self.attempt(f"install folder name flipped with a link to an outside copy during recovery, run {run + 1}",
                         self.flip_install_folder, 0, tag="flipfolder")
        # E12-T2: the install folder's own name flipped with a link when the helper removes its stage.
        for run in range(FLIP_RUNS):
            self.attempt(f"install folder name flipped at stage removal after ({'b' if run % 2 else 'a'}), run {run + 1}",
                         self.flip_at_cleanup, 0, expect="b" if run % 2 else "a", trigger="preparing the candidate",
                         tag="flipdeinit", tamper=bool(run % 2))
        # E12-T3: an unrelated process renamed onto the original's Usage agent before the stop step.
        for run in range(2):
            self.attempt(f"unrelated process renamed onto the original's Usage agent before the stop step, run {run + 1}",
                         self.usage_agent_replaced, 0, trigger="requesting host termination", tag="stopmove")
        # T32: a second self-update in the same login session, started from the app the first one relaunched.
        for run in range(CHAIN_RUNS):
            self.chain(f"second update started from the relaunched app in the same login session, run {run + 1}")
        failed = [name for name, ok in self.results if not ok]
        print(f"Post-exchange interference: {len(self.results) - len(failed)}/{len(self.results)} runs ended in an "
              "allowed state", flush=True)
        if failed:
            raise RuntimeError("Post-exchange interference reached a forbidden or unexpected end state: " + "; ".join(failed))

    def attempt(self, name, action, delay, expect=None, language=None, switches=(), trigger=None, steps=(),
                victim=False, tag="core", tamper=False):
        if ONLY is not None and tag not in ONLY:
            return
        self.runs += 1
        folder = self.root / f"post-{self.runs:02d}"
        folder.mkdir()
        target = folder / APP
        self.run("ditto", self.pristine, target)
        inode = os.lstat(target).st_ino
        for file in RUN_FILES:
            (MAIL / file).unlink(missing_ok=True)
        self.marker.unlink(missing_ok=True)
        if language:
            (MAIL / "fixture-language").write_text(language)
        for switch in switches:
            (MAIL / switch).touch()
        if DISPLAY_NOTICE and expect == "c":
            (MAIL / "fixture-display-notice").touch()
        victim_pid = None
        if victim:
            self.victim_marker.unlink(missing_ok=True)
            self.run("open", "-gn", self.victim_app)
            victim_pid = wait(self.victim_pids, "victim launch")[0]
        Packages.payload = self.payload
        (MAIL / "fixture-envelope.json").write_text(self.message)
        note, finished = {}, threading.Event()
        prepared = {"tamper": tamper, "inode": inode, "finished": finished}

        def attacker():
            begin = time.monotonic()
            while time.monotonic() - begin < 80 and not finished.is_set():
                if trigger:
                    if read_mail("fixture-updater-step") == trigger:
                        break
                    continue
                try:
                    if os.lstat(target).st_ino != inode:
                        break
                except FileNotFoundError:
                    pass
            else:
                note["missed"] = True
                return
            fired = time.monotonic()
            while time.monotonic() - fired < delay:
                pass
            try:
                action("fire", target, prepared)
                note["fired"] = f"+{(time.monotonic() - fired) * 1000:.1f} ms"
            except OSError as error:
                note["error"] = repr(error)

        thread = None
        if action:
            action("prepare", target, prepared)
            thread = threading.Thread(target=attacker, daemon=True)
            thread.start()
        first = self.start(target, "--fixture-click")
        assert first.startswith("25 "), first
        result = wait(lambda: status().get("phase") in ("completed", "failed") and status(), name, 90)
        if thread:
            thread.join(10)
            finished.set()
            thread.join(1)
        wait(lambda: not any(path.endswith("/app-updater") for _, path in process_paths(self.stage)), "helper exit", 60)
        time.sleep(1)
        state, detail = self.classify(target, folder, inode, result, language, prepared.get("aliases", ()))
        # Steps the helper under test must have recorded, such as which process check it used.
        recorded = read_mail("fixture-updater-timeline")
        missing = [step for step in steps if f" {step}\n" not in recorded]
        if missing:
            detail += f" missing-steps={missing}"
        if "check" in prepared:
            held, more = prepared["check"]()
            detail += more
            state = state if held else None
        victim_lost = victim and (not alive(victim_pid) or not (self.victim_app / "Contents/MacOS/Victim").is_file())
        if victim:
            detail += f" victim={'KILLED or removed' if victim_lost else 'alive'}"
        ok = state is not None and (expect is None or state == expect) and not missing and not victim_lost
        if action and "fired" not in note and "error" not in note:
            # The helper under test never reached the trigger (an older helper has no such step).
            print(f"SKIP {name}: the trigger was not reached; {detail}", flush=True)
        else:
            self.results.append((name, ok))
            print(("PASS " if ok else "FAIL ") + f"{name}: end state {state or 'forbidden'}"
                  f"{'' if expect is None or state == expect else f' (expected {expect})'}; {detail} attack={note or '-'}",
                  flush=True)
        stop_fixture(self.stage, lambda path: path.startswith(str(folder) + "/"))
        self.stop_payloads()
        for link in (target, folder / ".flip", prepared.get("link")):
            if link and link.is_symlink():
                link.unlink()
        for file in RUN_FILES:
            (MAIL / file).unlink(missing_ok=True)

    def prepare_chain(self, b_payload, b_message, c_package, c_message):
        """B is the candidate with the updater inside, as every release carries it; C is build 27."""
        extracted = self.stage / "ExtractedC"
        extracted.mkdir()
        self.run("ditto", "-x", "-k", c_package, extracted)
        self.chain_material = (b_payload, b_message, c_package.read_bytes(), c_message, tree_digest(extracted / APP))

    def chain(self, name):
        """Update A (25) to B (26) through the real flow, then from the relaunched B host to C (27).

        The helper that relaunched B stays registered with Launch Services while B runs. B must still
        start its own helper (end state (a) for C). Snapshots of the records under the run's folder show
        what each launch met, including the helper's own relaunch of the new host (T32 item 2)."""
        if ONLY is not None and "chain" not in ONLY:
            return
        b_payload, b_message, c_payload, c_message, c_digest = self.chain_material
        self.runs += 1
        folder = self.root / f"post-{self.runs:02d}"
        folder.mkdir()
        target = folder / APP
        self.run("ditto", self.pristine, target)
        for file in RUN_FILES:
            (MAIL / file).unlink(missing_ok=True)
        Packages.payload = b_payload
        Packages.extra = {"/releases/dynamic-continent/Dynamic-Continent-0.3.13.zip": c_payload}
        (MAIL / "fixture-envelope.json").write_text(b_message)
        (MAIL / "fixture-envelope-26.json").write_text(c_message)
        (MAIL / "fixture-chain").write_text("26")
        events, requests, seen, done = [], [], {}, threading.Event()
        begin = time.monotonic()

        def snapshot(label):
            events.append((f"+{time.monotonic() - begin:.1f}s {label}", launch_records(folder)))

        def watch():
            last = None
            while not done.is_set():
                started = read_mail("fixture-started").split(" ")[0]
                step = read_mail("fixture-updater-step")
                request = read_mail("fixture-request-id")
                if request and request not in requests:
                    requests.append(request)
                    seen[len(requests)] = time.monotonic()
                key = (started, step, len(requests))
                if key != last:
                    last = key
                    snapshot(f"host={started or '-'} request#{len(requests)} helper-step={step or '-'}")
                time.sleep(0.02)

        def end():
            error = read_mail("fixture-error")
            if error:
                return "host's helper launch failed: " + error.strip()
            result = status()
            if result.get("phase") == "failed":
                return f"failed:{result.get('failure')}"
            if result.get("phase") == "completed" and result.get("build") == 27:
                return "completed 27"
            # The app gives up when its helper publishes nothing for 15 s ("The update was interrupted.").
            latest = len(requests)
            if latest >= 2 and time.monotonic() - seen[latest] >= 15 and result.get("id") != requests[-1]:
                return f"no helper status 15 s after request #{latest} (the app: interrupted)"
            return None

        def finish(label):
            try:
                outcome = wait(end, label, 150)
            except RuntimeError:
                outcome = "timeout"
            if outcome == "completed 27":
                wait(lambda: not any(path.endswith("/app-updater") for _, path in process_paths(self.stage)),
                     "helper exit", 60)
                time.sleep(1)
            return outcome

        def quit_hosts():
            # As a user quits the app; a signal is only the fallback below.
            (MAIL / "fixture-quit").touch()
            try:
                wait(lambda: not any(path.startswith(str(folder) + "/") for _, path in process_paths(self.stage)),
                     "host quit", 15)
                result = "quit normally"
            except RuntimeError:
                result = "did not quit"
            (MAIL / "fixture-quit").unlink(missing_ok=True)
            time.sleep(1)
            snapshot(f"after the host {result}")

        watcher = threading.Thread(target=watch, daemon=True)
        watcher.start()
        first = self.start(target, "--fixture-click")
        assert first.startswith("25 "), first
        outcome = finish(name)
        workaround = None
        if outcome != "completed 27" and read_mail("fixture-error"):
            # The release-note workaround on 0.3.12/0.3.13: quit and reopen the app, then Update Now again.
            quit_hosts()
            for file in ("fixture-error", "fixture-started", "app-update-request.json"):
                (MAIL / file).unlink(missing_ok=True)
            for leftover in MAIL.glob("update-*.pending"):
                leftover.unlink()
            self.run("open", "-gn", target)
            wait(lambda: read_mail("fixture-started"), "reopened host")
            workaround = finish(name + ", reopened")
        done.set()
        watcher.join(5)
        installed = "absent" if not target.is_dir() or target.is_symlink() else \
            "C" if tree_digest(target) == c_digest else "other"
        hosts = [pid for pid, path in process_paths(self.stage) if path == str(target / "Contents/MacOS/FixtureHost")]
        started = read_mail("fixture-started")
        ok = (workaround is None and outcome == "completed 27" and installed == "C" and len(hosts) == 1
              and started.startswith("27 ") and len(requests) == 2 and not read_mail("fixture-error"))
        snapshot("end")
        quit_hosts()
        stop_fixture(self.stage, lambda path: path.startswith(str(folder) + "/"))
        self.results.append((name, ok))
        print(("PASS " if ok else "FAIL ") + f"{name}: end state {'a' if ok else 'not (a)'}; outcome={outcome} "
              + (f"after quit+reopen+retry={workaround} " if workaround else "")
              + f"installed={installed} hosts={len(hosts)} last-start={started.split()[0] if started else '-'} "
              f"requests={len(requests)} status={read_mail('app-update-status.json') or '-'}", flush=True)
        steps = [line.split(" ", 1)[1] for line in read_mail("fixture-updater-timeline").splitlines() if " " in line]
        print(f"    helper steps: {' > '.join(steps) or '-'}", flush=True)
        for label, rows in events:
            print(f"    {label}: {'; '.join(rows) or 'no records'}", flush=True)
        Packages.extra = {}
        (MAIL / "app-update-request.json").unlink(missing_ok=True)
        for leftover in MAIL.glob("update-*.pending"):
            leftover.unlink()
        for file in RUN_FILES:
            (MAIL / file).unlink(missing_ok=True)

    def classify(self, target, folder, inode, result, language, aliases=()):
        phase = result.get("phase")
        if target.is_symlink():
            kind = "link"
        elif not target.is_dir():
            kind = "absent"
        else:
            digest = tree_digest(target)
            kind = "new" if digest == self.new_digest else "old" if digest == self.old_digest else "other"
        ran = self.payload_pids()
        payload_running = [pid for pid in ran if alive(pid)]
        hosts = [pid for pid, path in process_paths(self.stage)
                 if path == str(target / "Contents/MacOS/FixtureHost") and pid not in ran]
        started = read_mail("fixture-started")
        notice = json.loads(read_mail("fixture-helper-notice") or "null")
        previous = sorted(item.name for item in folder.iterdir()
                          if not item.name.startswith(".") and item.suffix == ".app" and os.lstat(item).st_ino == inode)
        detail = (f"status={phase}:{result.get('failure', result.get('build'))} installed={kind} "
                  f"payload-ran={len(ran)} payload-running={len(payload_running)} hosts={len(hosts)} "
                  f"last-start={started.split()[0] if started else '-'} previous-copy={previous or '-'} "
                  f"notice={notice['title'] + ' / ' + notice['message'] if notice else '-'} "
                  f"shown={read_mail('fixture-helper-notice-shown') or '-'} after-exchange={self.timeline()}")
        if payload_running:
            return None, detail
        if notice:
            title, opening, open_button, close_button = NOTICE.get(
                language, (notice["title"], notice["message"][:4], notice["open"], notice["close"]))
            if (notice["title"], notice["open"], notice["close"]) != (title, open_button, close_button) \
                    or not notice["message"].startswith(opening):
                return None, detail
        if phase == "completed":
            if kind == "new" and hosts and started.startswith("26 ") and not notice:
                return "a", detail
        elif phase == "failed":
            if kind == "old" and ((hosts and started.startswith("25 ")) or notice):
                return "b", detail
            # While the install folder's name is being flipped, the notice can name the copy under the
            # folder's other name (real at that moment) or say that it could not be found.
            named = any(str(where / previous[0]) in notice["message"] for where in (folder, *aliases)) if notice and previous \
                else False
            lost = bool(aliases) and notice and notice["message"].startswith(("The previous version couldn’t", "이전 버전을 찾을"))
            if kind != "old" and notice and previous and not hosts and (named or lost):
                return "c", detail
        return None, detail

    def timeline(self):
        steps = [line.split(" ", 1) for line in read_mail("fixture-updater-timeline").splitlines() if " " in line]
        origin = next((float(at) for at, step in steps if step == "exchanged"), None)
        if origin is None:
            return "-"
        return ", ".join(f"{step} +{float(at) - origin:.0f}" for at, step in steps if float(at) > origin)

    def payload_pids(self):
        try:
            return [int(line) for line in self.marker.read_text().split()]
        except FileNotFoundError:
            return []

    def victim_pids(self):
        try:
            return [int(line) for line in self.victim_marker.read_text().split()]
        except FileNotFoundError:
            return []

    def stop_payloads(self):
        for pid in self.payload_pids() + self.victim_pids():
            try:
                os.kill(pid, signal.SIGKILL)
            except ProcessLookupError:
                pass

    def swap_executable(self, step, target, prepared):
        if step == "prepare":
            prepared["file"] = target.parent / ".payload-exec"
            shutil.copy2(self.payload_binary, prepared["file"])
        else:
            os.rename(prepared["file"], target / "Contents/MacOS/FixtureHost")

    def swap_bundle(self, step, target, prepared):
        if step == "prepare":
            prepared["app"] = target.parent / ".payload.app"
            self.run("ditto", self.payload_app, prepared["app"])
        else:
            os.rename(target, target.parent / "moved.app")
            os.rename(prepared["app"], target)

    def move_stage_name(self, step, target, prepared):
        if step == "fire":
            stage = next(target.parent.glob(".dynamic-continent-update-*"))
            os.rename(stage / APP, stage / "hidden.app")
        self.swap_executable(step, target, prepared)

    def claim_victim_id(self, step, target, prepared):
        if step == "prepare":
            prepared["app"] = target.parent / ".impostor.app"
            self.run("ditto", self.impostor_app, prepared["app"])
        else:
            os.rename(target, target.parent / "moved.app")
            os.rename(prepared["app"], target)

    def link_to_victims(self, step, target, prepared):
        if step == "fire":
            os.rename(target, target.parent / "moved.app")
            os.symlink(self.victims, target)

    def flip_stage_name(self, step, target, prepared):
        """Name the stage's original like a copy in an outside folder, then keep swapping the stage's
        name with a link to that folder. The outside copy must stay where it is."""
        if step == "prepare":
            self.swap_executable(step, target, prepared)
            outside = self.stage / f"FlipOutside{self.runs:02d}"
            outside.mkdir()
            self.run("ditto", self.pristine, outside / "Victim.app")
            inode = os.lstat(outside / "Victim.app").st_ino
            link = target.parent / ".flip"
            os.symlink(outside, link)
            prepared["link"] = link

            def check():
                copy = outside / "Victim.app"
                stayed = copy.is_dir() and not copy.is_symlink() and os.lstat(copy).st_ino == inode
                return stayed, f" outside-copy={'in place' if stayed else 'MOVED'} flips={prepared.get('flips', 0)}"
            prepared["check"] = check
            return
        stage = next(target.parent.glob(".dynamic-continent-update-*"))
        os.rename(stage / APP, stage / "Victim.app")
        self.swap_executable(step, target, prepared)
        self.flip(stage, prepared["link"], prepared, 1.5)

    @staticmethod
    def flip(source, link, prepared, seconds):
        """Swap two names for `seconds`, ending with an even count so each name is back in place."""
        libc = ctypes.CDLL(None, use_errno=True)
        first, second = bytes(source), bytes(link)
        flips, end = 0, time.monotonic() + seconds
        while time.monotonic() < end:
            if libc.renamex_np(first, second, RENAME_SWAP) == 0:
                flips += 1
        for _ in range(1000):
            if flips % 2 == 0:
                break
            if libc.renamex_np(first, second, RENAME_SWAP) == 0:
                flips += 1
        prepared["flips"] = flips

    def outside_link(self, target, prepared, label):
        outside = self.stage / f"{label}{self.runs:02d}"
        outside.mkdir()
        link = self.root / f".flip-{target.parent.name}"
        os.symlink(outside, link)
        prepared["link"] = link
        return outside

    def flip_install_folder(self, step, target, prepared):
        """E12-T1: right after an executable swap in the exchanged candidate, keep swapping the install
        folder's own name with a link to an outside folder that holds a genuine copy. The tampered candidate
        must not stay at the install name, and the outside folder must stay as it was."""
        if step == "prepare":
            self.swap_executable(step, target, prepared)
            outside = self.outside_link(target, prepared, "FolderOutside")
            self.run("ditto", self.pristine, outside / APP)
            inode = os.lstat(outside / APP).st_ino
            prepared["aliases"] = [prepared["link"]]

            def check():
                stop_fixture(self.stage, lambda path: path.startswith(str(outside) + "/"))
                kept = sorted(item.name for item in outside.iterdir()) == [APP] and os.lstat(outside / APP).st_ino == inode
                return kept, f" outside-folder={'unchanged' if kept else 'CHANGED'} flips={prepared.get('flips', 0)}"
            prepared["check"] = check
            return
        self.swap_executable(step, target, prepared)
        self.flip(target.parent, prepared["link"], prepared, 1.5)

    def flip_at_cleanup(self, step, target, prepared):
        """E12-T2: give an outside folder a folder named like the stage, then, once the helper reaches its
        last step ((a), or (b) after an executable swap), keep swapping the install folder's name with a link
        to it. The outside folder must survive and the helper's own stage must be gone."""
        if step == "prepare":
            outside = self.outside_link(target, prepared, "CleanupOutside")

            def check():
                kept = [item.name for item in outside.iterdir() if (item / "keep.txt").is_file()]
                left = sorted(item.name for item in target.parent.glob(".dynamic-continent-update-*"))
                return (len(kept) == 1 and not left,
                        f" outside-stage-named-folder={'kept' if kept else 'DELETED'} stage-left={left or '-'} "
                        f"flips={prepared.get('flips', 0)}")
            prepared["check"] = check
            prepared["outside"] = outside
            if prepared["tamper"]:
                self.swap_executable(step, target, prepared)
            return
        stage = next(target.parent.glob(".dynamic-continent-update-*"))
        (prepared["outside"] / stage.name).mkdir()
        (prepared["outside"] / stage.name / "keep.txt").write_text("outside")
        begin = time.monotonic()
        if prepared["tamper"]:
            while time.monotonic() - begin < 80 and not prepared["finished"].is_set() \
                    and os.lstat(target).st_ino == prepared["inode"]:
                pass
            self.swap_executable(step, target, prepared)
        last = "relaunched the previous version" if prepared["tamper"] else "verified the running update"
        while time.monotonic() - begin < 80 and not prepared["finished"].is_set() \
                and read_mail("fixture-updater-step") != last:
            pass
        self.flip(target.parent, prepared["link"], prepared, 2.0)

    def usage_agent_replaced(self, step, target, prepared):
        """E12-T3: a running, unrelated same-user process whose executable is renamed onto the original's
        Usage agent as the helper asks the host to quit. The helper must not signal it."""
        if step == "prepare":
            folder = self.stage / f"StopOutside{self.runs:02d}"
            folder.mkdir()
            prepared["file"] = folder / "victim"
            shutil.copy2(self.victim_binary, prepared["file"])
            process = subprocess.Popen([prepared["file"]], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)

            def check():
                code = process.poll()
                if code is None:
                    process.kill()
                    process.wait()
                return code is None, f" unrelated-process={'running' if code is None else f'exited {code}'}"
            prepared["check"] = check
            return
        os.rename(prepared["file"], target / USAGE_AGENT)

    def break_original(self, step, target, prepared):
        if step == "fire":
            stage = next(target.parent.glob(".dynamic-continent-update-*"))
            hidden = stage / "hidden.app"
            os.rename(stage / APP, hidden)
            # The signature binds Info.plist; trailing whitespace keeps it readable.
            with open(hidden / "Contents/Info.plist", "ab") as metadata:
                metadata.write(b"\n")
        self.swap_executable(step, target, prepared)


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
            for attempt in range(4):
                try:
                    run("codesign", "--force", "--sign", signer, "--options", "runtime", *flags,
                        "--entitlements", entitlements, path)
                    return
                except RuntimeError as error:
                    # Apple's timestamp service is sometimes briefly unreachable.
                    if "timestamp service is not available" not in str(error) or attempt == 3:
                        raise
                    time.sleep(10)

        def compile(out, sources, *generated, root=ROOT):
            run("xcrun", "swiftc", "-O", "-swift-version", "6", "-parse-as-library",
                "-D", "UPDATE_FIXTURE", *(root / f for f in sources), config, *generated, "-o", out, timeout=600)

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
            if "--positive-only" in sys.argv or POST_EXCHANGE_ONLY:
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
                # The host side of the launch: the app's own updater launch configuration.
                compile(executable, ["Sources/Host/UpdateControl.swift", "QA/UpdateFixtureHost.swift",
                    HOST_SOURCE / "Sources/Host/AppDistribution.swift", "Sources/Host/AppDistributionAPI.swift",
                    "Sources/Host/UpdateValidation.swift", "Sources/Host/DCLocalization.swift"], usage_version)
            old_usage = usage(old, 25, old_binary)
            usage(new, 26, new_binary)
            # The helper reads the app's English table for its own notice, as the app does.
            for app in (old, new):
                tables = app / "Contents/Resources/Localization"
                tables.mkdir(parents=True)
                for table in (ROOT / "Resources/Localization").glob("*-en.json"):
                    shutil.copy2(table, tables / table.name)
            compile(updater_binary, ["Sources/Host/UpdateControl.swift", "Sources/Host/AppDistributionAPI.swift",
                "Sources/Host/UpdateArchive.swift", "Sources/Host/UpdateValidation.swift", "Tools/AppUpdaterMain.swift"],
                root=UPDATER_SOURCE)
            if UPDATER_SOURCE != ROOT:
                print(f"Updater helper built from {UPDATER_SOURCE}", flush=True)
            if HOST_SOURCE != ROOT:
                print(f"Fixture host's AppDistribution.swift built from {HOST_SOURCE}", flush=True)
            sign(updater)
            sign(old, host_entitlements)
            sign(new, host_entitlements)
            run("codesign", "--verify", "--deep", "--strict", old)
            pristine = stage / "Pristine" / APP
            pristine.parent.mkdir()
            run("ditto", old, pristine)
            if WANT_NOTARY:
                candidate_zip = zip_app(new, "notary-submission.zip")
                receipt = run("xcrun", "notarytool", "submit", candidate_zip, "--keychain-profile", "DC_NOTARY",
                              "--output-format", "json", "--wait", timeout=240)
                print(receipt.strip(), flush=True)
                assert json.loads(receipt)["status"] == "Accepted"
                run("xcrun", "stapler", "staple", new)
            good = zip_app(new, ZIP_NAME).read_bytes()
            interference = PostExchange(stage, launch_dir, pristine, new, stage / ZIP_NAME, start, run, envelope(good), good)
            # T32: B carries the updater, as every release does, so the relaunched B can update again to C (27).
            chain_b = stage / "ChainB" / APP
            chain_c = stage / "ChainC" / APP
            for app in (chain_b, chain_c):
                app.parent.mkdir()
                run("ditto", new, app)
            run("ditto", updater, chain_b / "Contents/Helpers/Dynamic Continent Updater.app")
            metadata = chain_c / "Contents/Info.plist"
            write_plist(metadata, {**plistlib.loads(metadata.read_bytes()), "CFBundleVersion": "27",
                                   "CFBundleShortVersionString": "0.3.13"})
            for app in (chain_b, chain_c):
                sign(app, host_entitlements)
                run("codesign", "--verify", "--deep", "--strict", app)
            chain_b_blob = zip_app(chain_b, "chain-b.zip").read_bytes()
            chain_c_zip = zip_app(chain_c, "chain-c.zip")
            interference.prepare_chain(chain_b_blob, envelope(chain_b_blob), chain_c_zip,
                                       envelope(chain_c_zip.read_bytes(), build=27, version="0.3.13"))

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

            if "--positive-only" not in sys.argv:
                interference.run_all()
                if POST_EXCHANGE_ONLY:
                    return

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
            if "interference" in locals():
                interference.stop_payloads()
            if main_login and old.is_dir():
                run("open", "-gnW", old, "--args", "--fixture-login-off")
                print("Fixture main login after unregister:", read_mail("fixture-main-login"), flush=True)
            for identity in [IDENTIFIER, IDENTIFIER + ".Updater", IDENTIFIER + ".UsageSetup", VICTIM_ID]:
                subprocess.run(["tccutil", "reset", "All", identity], capture_output=True)
                for parent in ["Containers", "Application Scripts"]:
                    shutil.rmtree(Path.home() / "Library" / parent / identity, ignore_errors=True)
            shutil.rmtree(MAIL, ignore_errors=True)
            shutil.rmtree(Path.home() / "Library/Application Scripts" / GROUP, ignore_errors=True)
            # Drop the Launch Services records of every fixture bundle this run created.
            bundles = {str(Path(folder)) for folder, _, _ in os.walk(stage) if folder.endswith(".app")}
            dump = subprocess.run([LSREGISTER, "-dump"], capture_output=True, text=True).stdout
            # Bundles that a run moved and then deleted are known only to the database.
            for line in dump.splitlines():
                if line.startswith("path:") and "/dc-update26-" in line:
                    bundles.add(line.split(":", 1)[1].strip().split(" (0x")[0])
            for app in sorted(bundles):
                subprocess.run([LSREGISTER, "-u", app], capture_output=True)
            left = subprocess.run([LSREGISTER, "-dump"], capture_output=True, text=True).stdout.count("/dc-update26-")
            print(f"Launch Services: unregistered {len(bundles)} fixture bundles, {left} records left", flush=True)
            server.shutdown()
            server.server_close()


if __name__ == "__main__":
    main()
