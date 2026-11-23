#!/usr/bin/env python3
"""Add render fixtures to a disposable copy of the host source."""

import sys
from pathlib import Path
from tempfile import gettempdir


def insert(text, line, extra):
    if text.count(line) != 1:
        raise ValueError(f"Fixture insertion point changed: {line.strip()}")
    return text.replace(line, line + "\n" + extra, 1)


if len(sys.argv) != 2:
    sys.exit("Usage: fixture-next-host.py QA_TEMP_DIRECTORY/source")

snapshot = Path(sys.argv[1]).resolve()
if (
    snapshot.name != "source"
    or not snapshot.parent.name.startswith("dynamic-continent-next.")
    or snapshot.parent.parent != Path(gettempdir()).resolve()
):
    sys.exit("Use a temporary dynamic-continent-next.*/source copy.")

host = snapshot / "Sources/Host"
delegate = host / "DynamicContinentApp.swift"
shelf = host / "NotchShelfView.swift"
drop = host / "NotchDropPanels.swift"
if any(path.resolve() != path for path in (delegate, shelf, drop)):
    sys.exit("Fixture inputs must be regular source files inside the snapshot.")

application = delegate.read_text(encoding="utf-8")
application = "import AVFoundation\nimport EventKit\n" + application
application = insert(application, "        let app = NSApplication.shared", r'''        if UserDefaults.standard.object(forKey: "qaHideCodex") != nil {
            let hide = UserDefaults.standard.bool(forKey: "qaHideCodex")
            UserDefaults.standard.set(!hide, forKey: "showCodexInShelf")
        }
        if let fixtureStyle = UserDefaults.standard.string(forKey: "qaAppearance") {
            app.appearance = NSAppearance(named: fixtureStyle == "light" ? .aqua : .darkAqua)
        }
        if UserDefaults.standard.bool(forKey: "qaPermissionProbe") {
            let camera = AVCaptureDevice.authorizationStatus(for: .video).rawValue
            let calendar = EKEventStore.authorizationStatus(for: .event).rawValue
            let reminders = EKEventStore.authorizationStatus(for: .reminder).rawValue
            let calendarEnabled = UserDefaults.standard.bool(forKey: "shelfAgendaCalendarEnabled")
            let remindersEnabled = UserDefaults.standard.bool(forKey: "shelfAgendaRemindersEnabled")
            let message = "QA_PERMISSION pid=\(ProcessInfo.processInfo.processIdentifier) camera=\(camera) calendar=\(calendar) reminders=\(reminders) calendarEnabled=\(calendarEnabled) remindersEnabled=\(remindersEnabled)\n"
            FileHandle.standardError.write(Data(message.utf8))
        }''')
application = insert(application, "            let window = NSWindow(contentViewController: controller)", '''            if let fixtureStyle = UserDefaults.standard.string(forKey: "qaAppearance") {
                window.appearance = NSAppearance(named: fixtureStyle == "light" ? .aqua : .darkAqua)
            }''')


def fixture_display(text):
    for source in ("NSWorkspace.shared", "workspace"):
        text = text.replace(
            source + ".accessibilityDisplayShouldReduceMotion", "NotchQAAccessibility.reduceMotion"
        )
        text = text.replace(
            source + ".accessibilityDisplayShouldIncreaseContrast", "NotchQAAccessibility.highContrast"
        )
    return text


shelf_contents = fixture_display(shelf.read_text(encoding="utf-8"))
shelf_contents = insert(shelf_contents, "    private func retarget(animated: Bool) {", r'''        if NotchQAAccessibility.usesFixture {
            let message = "QA_ACCESSIBILITY animating=\(animated) expanded=\(expanded) reduceMotion=\(reduceMotion) highContrast=\(NotchQAAccessibility.highContrast) outlineAlpha=\(outline.strokeColor?.alpha ?? 0) appearance=\(appearance?.name.rawValue ?? "none")\n"
            FileHandle.standardError.write(Data(message.utf8))
        }''')
shelf_contents += '''

@MainActor
enum NotchQAAccessibility {
    static var usesFixture: Bool {
        UserDefaults.standard.object(forKey: "qaReduceMotion") != nil
            || UserDefaults.standard.object(forKey: "qaHighContrast") != nil
    }

    static var reduceMotion: Bool {
        UserDefaults.standard.object(forKey: "qaReduceMotion") == nil
            ? NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
            : UserDefaults.standard.bool(forKey: "qaReduceMotion")
    }

    static var highContrast: Bool {
        UserDefaults.standard.object(forKey: "qaHighContrast") == nil
            ? NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast
            : UserDefaults.standard.bool(forKey: "qaHighContrast")
    }
}
'''
drop_contents = fixture_display(drop.read_text(encoding="utf-8"))
delegate.write_text(application, encoding="utf-8")
shelf.write_text(shelf_contents, encoding="utf-8")
drop.write_text(drop_contents, encoding="utf-8")
