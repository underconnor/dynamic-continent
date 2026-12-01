#!/usr/bin/env python3
"""Build and run the real settings and usage routes in an offscreen QA host."""

from pathlib import Path
import plistlib
import shutil
import subprocess
import tempfile


ROOT = Path(__file__).resolve().parent.parent
QA_ID = "kr.flyjung.DynamicContinent.QA.HostUsageWiring"


def replace_once(path, original, replacement):
    source = path.read_text()
    if source.count(original) != 1:
        raise RuntimeError(f"Expected one QA seam in {path.name}: {original}")
    path.write_text(source.replace(original, replacement, 1))


def stage(root):
    project = ROOT / "DynamicContinent.xcodeproj"
    shutil.copytree(project, root / project.name, ignore=shutil.ignore_patterns("xcuserdata"))
    for name in ("Config", "Sources"):
        shutil.copytree(ROOT / name, root / name)
    shutil.copy2(ROOT / "Package.swift", root / "Package.swift")
    (root / "Resources").symlink_to(ROOT / "Resources", target_is_directory=True)

    plist = root / "Config/Host-Info.plist"
    info = plistlib.loads(plist.read_bytes())
    for key in ("CFBundleURLTypes", "NSServices"):
        info.pop(key, None)
    plist.write_bytes(plistlib.dumps(info))
    # Deny provider networking, external helper connections and personal data access.
    (root / "Config/Host.entitlements").write_bytes(plistlib.dumps({"com.apple.security.app-sandbox": True}))

    host = root / "Sources/Host"
    app = host / "DynamicContinentApp.swift"
    replace_once(app, """        let app = NSApplication.shared
        UserDefaults.standard.register(defaults: ["notchDropEnabled": true, "nativeActivityEnabled": false])
        let delegate = HostAppDelegate()
        app.delegate = delegate
        withExtendedLifetime(delegate) { app.run() }""", "        HostAppDelegate.runUsageWiringChecks()")
    # Mount the real selected detail in one offscreen SwiftUI host, keeping the
    # enclosing settings change handlers. The test style exposes the live Toggle binding.
    settings = host / "HostSettingsView.swift"
    source = settings.read_text()
    sidebar = source.index("        NavigationSplitView(columnVisibility:")
    detail_end = source.index(r"        .environment(\.locale, language.locale)", sidebar)
    settings.write_text(source[:sidebar] + "        detail\n" + source[detail_end:])
    replace_once(app, """            let controller = NSHostingController(rootView: view)
            let window = NSWindow(contentViewController: controller)""",
                 """            let window = OffscreenSettingsWindow(contentRect: NSRect(x: 50_000, y: 0, width: 750, height: 540),
                                                 styleMask: [], backing: .buffered, defer: false)
            window.contentView = NSHostingView(rootView: view.toggleStyle(UsageWiringToggleStyle()))""")
    replace_once(app, "            window.center()\n            window.setFrameAutosaveName(\"DynamicContinentSettings\")", "")
    replace_once(app, "        NSApp.activate()\n        settingsWindow?.makeKeyAndOrderFront(nil)", """        if let window = settingsWindow {
            precondition(NSScreen.screens.allSatisfy { !$0.frame.intersects(window.frame) }, "Settings must stay offscreen")
            window.orderBack(nil)
        }""")
    with app.open("a") as output:
        output.write("\n" + (ROOT / "QA/HostUsageWiringChecks.swift").read_text())

    panels = host / "NotchDropPanels.swift"
    replace_once(panels, "let frame = screen.frame", "let frame = screen.frame.offsetBy(dx: 50_000, dy: 0)")
    replace_once(panels, "visibleFrame = screen.visibleFrame", "visibleFrame = screen.visibleFrame.offsetBy(dx: 50_000, dy: 0)")
    replace_once(panels, "center = (left.maxX + right.minX) / 2", "center = (left.maxX + right.minX) / 2 + 50_000")
    controller = host / "NotchDropController.swift"
    replace_once(controller, "scan: geometry.systemSurface", "scan: { .clear }")
    with controller.open("a") as output:
        output.write("""
extension NotchDropController {
    func openToolsForUsageWiringCheck() {
        refresh()
        precondition(presentShelf(page: .tools))
        shelfView.setExpanded(true, animated: false)
    }

    var usageWiringWindow: NSWindow { shelfPanel }
}
""")


def main():
    with tempfile.TemporaryDirectory(prefix="dc-host-usage-qa-") as directory:
        root = Path(directory)
        stage(root)
        derived = root / "DerivedData"
        subprocess.run([
            "xcodebuild", "-quiet", "-project", root / "DynamicContinent.xcodeproj",
            "-scheme", "DynamicContinent", "-configuration", "Debug", "-destination", "platform=macOS",
            "-derivedDataPath", derived, f"PRODUCT_BUNDLE_IDENTIFIER={QA_ID}",
            "DEVELOPMENT_TEAM=", "CODE_SIGN_IDENTITY=-", "build",
        ], check=True)
        app = derived / "Build/Products/Debug/Dynamic Continent.app"
        subprocess.run(["codesign", "--verify", "--deep", "--strict", app], check=True)
        subprocess.run([app / "Contents/MacOS/Dynamic Continent"], timeout=25, check=True)


if __name__ == "__main__":
    main()
