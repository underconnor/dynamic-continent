#!/usr/bin/env python3
"""Check Settings focus after a second QA process takes real AppKit activation."""

import os
from pathlib import Path
import plistlib
import runpy
import shutil
import signal
import subprocess
import sys
import tempfile


QA = Path(__file__).resolve().parent
HARNESS = runpy.run_path(str(QA / "check-host-usage-wiring.py"))
QA_ID = "kr.flyjung.DynamicContinent.QA.SettingsFocus"


def main():
    with tempfile.TemporaryDirectory(prefix="dc-settings-lifecycle-") as directory:
        staged = Path(directory)
        HARNESS["stage"](staged)
        entitlements = staged / "Config/Host.entitlements"
        entitlements.write_bytes(plistlib.dumps({
            "com.apple.security.app-sandbox": True,
            "com.apple.security.files.user-selected.read-write": True,
        }))
        app = staged / "Sources/Host/DynamicContinentApp.swift"
        root = QA.parent
        app.write_text((root / "Sources/Host/DynamicContinentApp.swift").read_text())
        settings = staged / "Sources/Host/HostSettingsView.swift"
        settings.write_text((root / "Sources/Host/HostSettingsView.swift").read_text())
        replace = HARNESS["replace_once"]
        replace(app, """        let app = NSApplication.shared
        UserDefaults.standard.register(defaults: ["notchDropEnabled": true, "nativeActivityEnabled": false])
        let delegate = HostAppDelegate()
        app.delegate = delegate
        withExtendedLifetime(delegate) { app.run() }""", "        HostAppDelegate.runSettingsLifecycleChecks()")
        replace(app, "import Combine", "import Combine\nimport CoreLocation")
        replace(app, "private let agenda = ShelfAgendaStore()", "private let fixtureAgenda = FixtureAgenda()\n    private lazy var agenda = ShelfAgendaStore(source: fixtureAgenda)")
        replace(app, "private let weather = ShelfWeatherStore()", "private let fixtureLocation = FixtureLocation()\n    private lazy var weather = ShelfWeatherStore(locator: fixtureLocation, currentWeather: { _ in throw CancellationError() })")
        with app.open("a") as source:
            source.write("\n" + (QA / "SettingsLifecycleChecks.swift").read_text())

        derived = staged / "DerivedData"
        subprocess.run([
            "xcodebuild", "-quiet", "-project", staged / "DynamicContinent.xcodeproj", "-scheme", "DynamicContinent",
            "-configuration", "Debug", "-destination", "platform=macOS", "-derivedDataPath", derived,
            f"PRODUCT_BUNDLE_IDENTIFIER={QA_ID}", "DEVELOPMENT_TEAM=", "CODE_SIGN_IDENTITY=-", "build",
        ], check=True)
        fixture = derived / "Build/Products/Debug/Dynamic Continent.app"
        companion = fixture.with_name("Settings Focus Companion.app")
        shutil.copytree(fixture, companion, symlinks=True)
        companion_plist = companion / "Contents/Info.plist"
        info = plistlib.loads(companion_plist.read_bytes())
        info["CFBundleIdentifier"] = QA_ID + ".Companion"
        companion_plist.write_bytes(plistlib.dumps(info))
        subprocess.run(["codesign", "--force", "--sign", "-", "--entitlements",
                        staged / "Config/Host.entitlements", companion], check=True)
        subprocess.run(["codesign", "--verify", "--deep", "--strict", fixture], check=True)
        host_log = staged / "host.log"
        companion_log = staged / "companion.log"
        try:
            subprocess.run(["open", "-gn", "-a", companion, "--stdout", companion_log,
                            "--stderr", companion_log, "--args", "--focus-companion"], check=True)
            command = ["open", "-nW", "-a", fixture, "--stdout", host_log, "--stderr", host_log]
            if sys.argv[1:]:
                command.extend(["--args", *sys.argv[1:]])
            subprocess.run(command, timeout=75, check=True)
            if "PASS Settings focus suite" not in host_log.read_text():
                raise RuntimeError("Settings focus suite did not pass")
        finally:
            for log in [companion_log, host_log]:
                if log.exists():
                    print(log.read_text(), end="", flush=True)
            processes = subprocess.check_output(["ps", "-ax", "-o", "pid=,comm="], text=True)
            executables = {(app / "Contents/MacOS/Dynamic Continent").resolve() for app in (fixture, companion)}
            for line in processes.splitlines():
                fields = line.strip().split(maxsplit=1)
                if len(fields) == 2 and Path(fields[1]) in executables:
                    try:
                        os.kill(int(fields[0]), signal.SIGTERM)
                    except ProcessLookupError:
                        pass


if __name__ == "__main__":
    main()
