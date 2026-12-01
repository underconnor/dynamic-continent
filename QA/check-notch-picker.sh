#!/bin/bash
set -euo pipefail
repo="$(cd "$(dirname "$0")/.." && pwd)"
work="$(mktemp -d)"
app="$work/NotchPickerChecks.app/Contents"
bundle_id="kr.flyjung.DynamicContinent.QA.NotchPicker.$(uuidgen)"
cleanup() {
    # Clearing the domain in Swift can still leave an empty plist after exit.
    /usr/bin/defaults delete "$bundle_id" 2>/dev/null || true
    rm -f "$HOME/Library/Preferences/$bundle_id.plist"
    rm -rf "$work"
}
trap cleanup EXIT
mkdir -p "$app/MacOS" "$app/Resources/Localization"
cp "$repo"/Resources/Localization/*-en.json "$app/Resources/Localization/"
cp "$repo"/Resources/Localization/WorldClockCities.json "$app/Resources/Localization/"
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
for name in ("NotchShelfView.swift", "NotchShelfDashboard.swift", "NotchShelfTools.swift", "AIProviderMark.swift"):
    (work / name).write_text((host / name).read_text())
with (work / "NotchShelfView.swift").open("a") as shelf:
    shelf.write("""
extension NotchShelfView {
    var contentOpacityForCheck: CGFloat { CGFloat(content.layer?.opacity ?? 0) }
}
""")

def replace(source, old, new):
    if old not in source:
        raise SystemExit("Notch test seam missing: " + old)
    return source.replace(old, new)

panels = (host / "NotchDropPanels.swift").read_text()
start = panels.index("    func systemSurface() -> ShelfSystemSurface {")
end = panels.index("    func isTransientSystemSurface", start)
panels = panels[:start] + """    func systemSurface() -> ShelfSystemSurface {
        if NotchPickerChecks.expandedSystemSurface { return .priority }
        if NotchPickerChecks.systemIndicatorVisible { return .indicator }
        return .clear
    }

    func nativeIslandControlContains(_ point: NSPoint) -> Bool { NotchPickerChecks.fixtureNativeIslandControl }

""" + panels[end:]
panels = replace(panels, "guard let screen = builtIn ?? screens.first", "guard !NotchPickerChecks.fixtureScreenRemoved, let screen = builtIn ?? screens.first")
panels = replace(panels, "let frame = screen.frame", "let frame = screen.frame.offsetBy(dx: NotchPickerChecks.fixtureScreenOffset, dy: 0)")
panels = replace(panels, "visibleFrame = screen.visibleFrame", "visibleFrame = screen.visibleFrame.offsetBy(dx: NotchPickerChecks.fixtureScreenOffset, dy: 0)")
panels = replace(panels, "center = (left.maxX + right.minX) / 2", "center = (left.maxX + right.minX) / 2 + NotchPickerChecks.fixtureScreenOffset")
panels = replace(panels, "if let left = screen.auxiliaryTopLeftArea,", "if !NotchPickerChecks.fixtureNotchless, let left = screen.auxiliaryTopLeftArea,")
panels = replace(panels, "let safeTop = screen.safeAreaInsets.top",
                 "let safeTop = NotchPickerChecks.fixtureNotchless ? 0 : screen.safeAreaInsets.top")
panels = replace(panels, "    override var canBecomeKey: Bool { acceptsKeyboard }", """    private var sizingFixtureVisible = false
    override var isVisible: Bool {
        NotchPickerChecks.initialSizesOnly ? sizingFixtureVisible : super.isVisible
    }
    override func orderFrontRegardless() {
        if NotchPickerChecks.initialSizesOnly { sizingFixtureVisible = true }
        else { super.orderFrontRegardless() }
    }
    override func orderOut(_ sender: Any?) {
        if NotchPickerChecks.initialSizesOnly { sizingFixtureVisible = false }
        else { super.orderOut(sender) }
    }
    override func makeKey() {
        if !NotchPickerChecks.initialSizesOnly { super.makeKey() }
    }
    override func makeKeyAndOrderFront(_ sender: Any?) {
        if !NotchPickerChecks.initialSizesOnly { super.makeKeyAndOrderFront(sender) }
    }
    @discardableResult override func makeFirstResponder(_ responder: NSResponder?) -> Bool {
        !NotchPickerChecks.initialSizesOnly && super.makeFirstResponder(responder)
    }
    override var canBecomeKey: Bool { !NotchPickerChecks.initialSizesOnly && acceptsKeyboard }""")
(work / "NotchDropPanels.swift").write_text(panels)

controller = (host / "NotchDropController.swift").read_text()
for original, fixture in [
    ("NSApp.isActive", "NotchPickerChecks.keyboardAppIsActive"),
    ("NSApp.keyWindow", "NotchPickerChecks.keyWindow"),
    ("NSWorkspace.shared.accessibilityDisplayShouldReduceMotion", "NotchPickerChecks.reducesMotion"),
    ("CACurrentMediaTime()", "NotchPickerChecks.inlineClock()"),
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
    func sampleHoverForCheck(at time: TimeInterval) { systemPriority = ShelfSystemPriority(); sampleHover(at: time) }
    func globalKeyForCheck(_ event: NSEvent) { handleGlobalKey(event) }
    func togglePinForCheck() { toggleShelfPin() }
    var activeShelfFrameForCheck: NSRect { activeShelfFrame(geometry!) }
    func setHoverPollingForCheck(_ enabled: Bool) {
        started = enabled
        updateHoverSampling()
    }
    func setIndicatorFallbackForCheck(_ visible: Bool) {
        if visible { handleTransientIndicator() }
        else { transientIndicatorUntil = 0 }
    }
    func islandMouseForCheck(_ type: NSEvent.EventType, at point: NSPoint, modifiers: NSEvent.ModifierFlags = []) {
        NotchPickerChecks.fixtureMouse = point
        NotchPickerChecks.fixtureLeft = type != .leftMouseUp
        let event = NSEvent.mouseEvent(with: type, location: point, modifierFlags: modifiers, timestamp: 0,
                                      windowNumber: 0, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!
        handle(event)
    }
    func islandTouchClickForCheck(_ type: CGEventType, at point: NSPoint, pointer: NSPoint) {
        NotchPickerChecks.fixtureMouse = pointer
        NotchPickerChecks.fixtureLeft = type == .leftMouseDown
        let screenTop = NSScreen.screens.first!.frame.maxY
        let location = CGPoint(x: point.x, y: screenTop - point.y)
        let click = CGEvent(mouseEventSource: nil, mouseType: type, mouseCursorPosition: location, mouseButton: .left)!
        click.setIntegerValueField(.mouseEventSubtype, value: Int64(NSEvent.EventSubtype.touch.rawValue))
        let event = NSEvent(cgEvent: click)!
        precondition(event.subtype == .touch && event.locationInWindow == point)
        handle(event)
    }
    func shelfMouseForCheck(_ type: NSEvent.EventType, at location: NSPoint, pointer: NSPoint) {
        NotchPickerChecks.fixtureMouse = pointer
        NotchPickerChecks.fixtureLeft = type == .leftMouseDown
        let event = NSEvent.mouseEvent(with: type, location: location, modifierFlags: [], timestamp: 0,
                                      windowNumber: shelfPanel.windowNumber, context: nil,
                                      eventNumber: 0, clickCount: 1, pressure: 1)!
        precondition(event.window === shelfPanel)
        handle(event)
    }
    func suspendForCheck() { setAvailable(\.sessionActive, false) }
    var shownMessageForCheck: String? { feedback }
    var queuedMessageForCheck: String? { deferredFeedback?.message }
    var feedbackHoldStartedForCheck: Bool { shelfHoldTask != nil }
    var dropWindowForCheck: NSWindow { dropPanel }
    var destinationForCheck: NotchFileDropView { dropView }
    var boardForCheck: NSPasteboard { dragPasteboard }
    var shelfWindowForCheck: NSWindow { shelfPanel }
    var inlineMotionInProgressForCheck: Bool { inlineMotion != nil }
    var inlineTargetForCheck: NSRect { inlineMotion?.to ?? shelfPanel.frame }
    var detailOpacityForCheck: CGFloat { inlineView.alphaValue * (inlineView.detail?.superview?.alphaValue ?? 0) }
    var normalShelfOpacityForCheck: CGFloat { shelfView.isHidden ? 0 : shelfView.contentOpacityForCheck }
    var normalSurfaceForCheck: CALayer { shelfView.layer! }
    var inlineSurfaceForCheck: CALayer { inlineView.layer! }
    var shelfAcceptsClicksForCheck: Bool { shelfContainer.acceptsShelfClicks }
    func sampleInlineMotionForCheck(after elapsed: TimeInterval) {
        guard let motion = inlineMotion else { return }
        NotchPickerChecks.inlineClockOverride = motion.started + elapsed
        stepInlineMotion()
        NotchPickerChecks.inlineClockOverride = nil
    }
    func openPassiveShelfForCheck(page: NotchShelfPage? = nil) { presentShelf(page: page) }
    func focusKeyboardShelfForCheck() { focusKeyboardShelf() }
    func performShelfActionForCheck(_ action: NotchShelfAction) { performShelfAction(action) }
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
        beginPress(baseline: dragPasteboard.changeCount)
        dragPasteboard.clearContents()
        precondition(dragPasteboard.writeObjects([file as NSURL]))
        NotchPickerChecks.fixtureLeft = true
        NotchPickerChecks.fixtureOption = true
        sampleDropForCheck(at: point)
    }

    func beginSyntheticTextDragForCheck(at point: NSPoint) {
        beginPress(baseline: dragPasteboard.changeCount)
        dragPasteboard.clearContents()
        precondition(dragPasteboard.writeObjects(["non-file" as NSString]))
        NotchPickerChecks.fixtureLeft = true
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
xcrun swiftc -swift-version 6 "$repo/Sources/Host/DCLocalization.swift" "$work/AIProviderMark.swift" \
    "$work/NotchShelfView.swift" "$work/NotchShelfDashboard.swift" "$work/NotchShelfTools.swift" "$repo/Sources/Host/ShelfCatalog.swift" "$work/NotchDropPanels.swift" \
    "$work/NotchDropController.swift" "$repo/Sources/Host/ShelfToolSession.swift" "$repo/Sources/Host/ShelfInteractionPreferences.swift" \
    "$repo/Sources/Host/ShelfAgenda.swift" "$repo/Sources/Host/ShelfWritingTools.swift" \
    "$repo/Sources/Host/ShelfWorldClock.swift" "$repo/Sources/Host/ShelfWorldClockPicker.swift" "$repo/Sources/Host/ShelfPhotoWidget.swift" \
    "$repo/QA/NotchPickerChecks.swift" -o "$binary"
"$binary" "$@"
