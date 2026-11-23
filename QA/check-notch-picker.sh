#!/bin/bash
set -euo pipefail
repo="$(cd "$(dirname "$0")/.." && pwd)"
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
app="$work/NotchPickerChecks.app/Contents"
bundle_id="kr.flyjung.DynamicContinent.QA.NotchPicker.$(uuidgen)"
mkdir -p "$app/MacOS"
cat > "$app/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>$bundle_id</string>
<key>CFBundleExecutable</key><string>NotchPickerChecks</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>LSBackgroundOnly</key><true/>
</dict></plist>
PLIST

# Stage the production sources with only environmental inputs replaced.
# No real dragging session, finder board, system preference or camera is used.
/usr/bin/python3 - "$repo" "$work" <<'PY'
from pathlib import Path
import sys

repo, work = map(Path, sys.argv[1:])
host = repo / "Sources" / "Host"

def replace(source, old, new):
    if old not in source:
        raise SystemExit("Notch test seam missing: " + old)
    return source.replace(old, new)

panels = (host / "NotchDropPanels.swift").read_text()
start = panels.index("    func systemSurfaceIsExpanded() -> Bool {")
end = panels.index("    static let shelfFeedbackHeight", start)
panels = panels[:start] + "    func systemSurfaceIsExpanded() -> Bool { NotchPickerChecks.expandedSystemSurface }\n\n" + panels[end:]
panels = replace(panels, "guard let screen = builtIn ?? screens.first", "guard !NotchPickerChecks.fixtureScreenRemoved, let screen = builtIn ?? screens.first")
panels = replace(panels, "let frame = screen.frame", "let frame = screen.frame.offsetBy(dx: NotchPickerChecks.fixtureScreenOffset, dy: 0)")
panels = replace(panels, "visibleFrame = screen.visibleFrame", "visibleFrame = screen.visibleFrame.offsetBy(dx: NotchPickerChecks.fixtureScreenOffset, dy: 0)")
panels = replace(panels, "center = (left.maxX + right.minX) / 2", "center = (left.maxX + right.minX) / 2 + NotchPickerChecks.fixtureScreenOffset")
(work / "NotchDropPanels.swift").write_text(panels)

controller = (host / "NotchDropController.swift").read_text()
for original, fixture in [
    ("NSApp.isActive", "NotchPickerChecks.keyboardAppIsActive"),
    ("NSApp.keyWindow", "NotchPickerChecks.keyWindow"),
    ("NSApp.activate()", "NotchPickerChecks.requestActivation()"),
    ("NSWorkspace.shared.frontmostApplication", "NotchPickerChecks.frontmostApplication"),
    ("previous.activate()", "NotchPickerChecks.restoreApplication(previous)"),
    ("NSEvent.mouseLocation", "NotchPickerChecks.fixtureMouse"),
    ("NSEvent.pressedMouseButtons & 1 != 0", "NotchPickerChecks.fixtureLeft"),
    ("NSEvent.modifierFlags.contains(.option)", "NotchPickerChecks.fixtureOption"),
    ("NSPasteboard(name: .drag)", "NSPasteboard.withUniqueName()"),
]:
    controller = replace(controller, original, fixture)
controller += r"""
extension NotchDropController {
    func settleForCheck() { shelfView.setExpanded(true, animated: false) }
    func recheckForCheck() { systemPriority = ShelfSystemPriority(); sampleHover() }
    func suspendForCheck() { setAvailable(\.sessionActive, false) }
    var shownMessageForCheck: String? { feedback }
    var queuedMessageForCheck: String? { deferredFeedback?.message }
    var feedbackHoldStartedForCheck: Bool { shelfHoldTask != nil }
    var dropWindowForCheck: NSWindow { dropPanel }
    var destinationForCheck: NotchFileDropView { dropView }
    var boardForCheck: NSPasteboard { dragPasteboard }
    var shelfWindowForCheck: NSWindow { shelfPanel }
    var hasSavedPopoverFocusForCheck: Bool { focusBeforePopover != nil }
    func openPassiveShelfForCheck() { presentShelf() }
    func changeSpaceForCheck() { resetPosition(keepingReader: true) }

    func stepShelfMotionForCheck() {
        let link = Mirror(reflecting: shelfView).children.first { $0.label == "displayLink" }?.value as? CADisplayLink
        if let link { _ = shelfView.perform(NSSelectorFromString("stepMotion:"), with: link) }
    }

    func sampleDropForCheck(at point: NSPoint) {
        NotchPickerChecks.fixtureMouse = point
        systemPriority = ShelfSystemPriority()
        samplePress()
    }

    func beginSyntheticDrop(_ file: URL, at point: NSPoint) {
        pressDragChangeCount = dragPasteboard.changeCount
        dragPasteboard.clearContents()
        precondition(dragPasteboard.writeObjects([file as NSURL]))
        NotchPickerChecks.fixtureLeft = true
        NotchPickerChecks.fixtureOption = true
        sampleDropForCheck(at: point)
    }

    func resetDragForCheck() {
        NotchPickerChecks.fixtureLeft = false
        NotchPickerChecks.fixtureOption = false
        finishPress(allowDrop: false)
    }

    func canCommitForCheck(at point: NSPoint) -> Bool { canCommitDrop(at: point) }
}
"""
(work / "NotchDropController.swift").write_text(controller)
PY

binary="$app/MacOS/NotchPickerChecks"
xcrun swiftc -swift-version 6 "$repo/Sources/Host/NotchShelfView.swift" "$work/NotchDropPanels.swift" \
    "$work/NotchDropController.swift" "$repo/QA/NotchPickerChecks.swift" -o "$binary"
"$binary"
