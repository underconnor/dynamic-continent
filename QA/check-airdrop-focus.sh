#!/bin/bash
set -euo pipefail
repo="$(cd "$(dirname "$0")/.." && pwd)"
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT

# Borrow the implementation verbatim and replace only its environment.
# The fixture never calls AppKit, opens windows, or touches sharing or defaults.
/usr/bin/python3 - "$repo" "$work" <<'PY'
from pathlib import Path
import sys

repo, work = map(Path, sys.argv[1:])
model = (repo / "Sources/Host/HostSessionModel.swift").read_text()
fixture = (repo / "QA/AirDropFocusChecks.swift").read_text()

def replace_exactly(source, old, new, count=1):
    if source.count(old) != count:
        raise SystemExit(f"AirDrop focus test seam changed: {old.strip()!r}")
    return source.replace(old, new)

def region(source, start, end):
    if source.count(start) != 1 or source.count(end) != 1 or source.index(end) <= source.index(start):
        raise SystemExit(f"AirDrop focus test region changed: {start.strip()!r}")
    return source[source.index(start):source.index(end)].rstrip()

def unique_line(source, token):
    found = [line for line in source.splitlines() if token in line]
    if len(found) != 1:
        raise SystemExit(f"AirDrop focus integration seam changed: {token!r}")
    return found[0]

prepare = region(model, "    private func prepare(\n", "    private func dropFileError(")
present = region(model, "    private func present(_ batch:", "    private func preparationFailed(")
finish = region(model, "    private func finish(_ id:", "    private func activateForAirDrop(")
methods = region(model, "    private func activateForAirDrop(", "    @discardableResult\n    private func withStore(")
for old, new, count in [
    ("NSApplication.shared", "appFixture", 2),
    ("NSApplication.didResignActiveNotification", "Self.resigned", 1),
    ("NSWorkspace.shared.frontmostApplication", "frontmost", 2),
    ("NSRunningApplication.current", "Self.current", 2),
]:
    methods = replace_exactly(methods, old, new, count)

for marker, source in [
    ("        // @PREPARE_FOCUS@", unique_line(prepare, "clearAirDropFocus()")),
    ("        // @PRESENT_FOCUS@", unique_line(present, "activateForAirDrop(batch.attemptID)")),
    ("        // @FINISH_FOCUS@", region(finish, "        if accepted {", "        if accepted, isDrop {")),
    ("    // @FOCUS_METHODS@", methods),
]:
    fixture = replace_exactly(fixture, marker, source)

(work / "AirDropFocusChecks.swift").write_text(fixture)
PY

xcrun swiftc -swift-version 6 -parse-as-library "$work/AirDropFocusChecks.swift" -o "$work/check"
"$work/check"
