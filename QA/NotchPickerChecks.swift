import AppKit

@MainActor
private final class RecordingPopover: NSPopover {
    var acceptsPresentation = true
    var capturedAnchor: NSWindow?
    var capturedRect = NSRect.zero
    var capturedEdge: NSRectEdge?
    override var isShown: Bool { showing }
    private var showing = false

    override func show(relativeTo positioningRect: NSRect, of positioningView: NSView, preferredEdge: NSRectEdge) {
        capturedAnchor = positioningView.window
        capturedRect = positioningRect
        capturedEdge = preferredEdge
        showing = acceptsPresentation
    }

    override func close() {
        guard showing else { return }
        showing = false
        NotificationCenter.default.post(name: NSPopover.didCloseNotification, object: self)
    }
}

@main
@MainActor
enum NotchPickerChecks {
    static var expandedSystemSurface = false
    static var keyboardAppIsActive = true
    static var fixtureMouse = NSPoint.zero
    static var fixtureLeft = false
    static var fixtureOption = false
    static var fixtureScreenRemoved = false
    static var fixtureScreenOffset: CGFloat = 10_000
    static var frontmostApplication: NSRunningApplication?
    static var keyWindow: NSWindow?
    private static var activationRequests = 0
    private static var restorationRequests = 0
    private static var restoredApplication: NSRunningApplication?

    static func requestActivation() {
        activationRequests += 1
        frontmostApplication = .current
        keyboardAppIsActive = true
    }

    static func restoreApplication(_ previous: NSRunningApplication) {
        restorationRequests += 1
        restoredApplication = previous
        frontmostApplication = previous
        keyboardAppIsActive = false
    }

    static func main() {
        let prefix = "kr.flyjung.DynamicContinent.QA.NotchPicker."
        guard let bundleID = Bundle.main.bundleIdentifier, bundleID.hasPrefix(prefix),
              UUID(uuidString: String(bundleID.dropFirst(prefix.count))) != nil else {
            fatalError("Run QA/check-notch-picker.sh.")
        }
        let app = NSApplication.shared
        app.setActivationPolicy(.prohibited)
        Task { @MainActor in
            await run()
            UserDefaults.standard.removePersistentDomain(forName: bundleID)
            exit(EXIT_SUCCESS)
        }
        app.run()
    }

    private static func run() async {
        let geometry = NotchDropGeometry.current()!
        let near = geometry.cameraPopoverAnchorFrame
        let shelf = geometry.shelfFrame(showsFeedback: false, size: NotchShelfView.panelSize)
        check(near.size == NSSize(width: 2, height: 2) && near.midX == shelf.midX,
              "transparent anchor is 2 × 2 pt and centered under the notch")
        check(near.maxY == shelf.maxY && near.maxY + NotchDropGeometry.gapBelowNotch == geometry.dropFrame.maxY - geometry.systemBandHeight,
              "full anchor lies below the camera safe band")
        check(geometry.cameraPopoverFits(NSSize(width: 354, height: 260)) &&
              !geometry.cameraPopoverFits(NSSize(width: 100, height: 10_000)),
              "normal tool fits below notch, undersized display falls back")
        check(NSScreen.screens.allSatisfy { !near.intersects($0.frame) }, "test geometry is offscreen")

        var sharing = false
        let controller = NotchDropController(onDrop: { _, _ in nil }, onStore: { _ in nil },
                                             shelfState: { NotchShelfState() }, onShelfAction: { _ in },
                                             shareInProgress: { sharing })
        controller.refresh()
        controller.showShelf(page: .tools)
        controller.settleForCheck()
        check(controller.isShelfVisible && controller.isKeyboardSession, "keyboard shelf opens")

        let regular = makePopover()
        check(controller.showPopover(regular), "ordinary popover presents")
        let shelfWindow = regular.capturedAnchor!
        let regularTipY = shelfWindow.frame.minY + regular.capturedRect.minY
        check(shelfWindow.canBecomeKey && !shelfWindow.ignoresMouseEvents && regular.capturedEdge == .minY,
              "ordinary tools still anchor below the interactive shelf")
        check(near.minY - regularTipY >= 190, "camera placement removes the tall Tools shelf from the eye line")
        regular.close()

        let oversized = makePopover()
        oversized.contentSize = NSSize(width: 300, height: 10_000)
        check(!controller.showPopover(oversized, closeToCamera: true) && oversized.capturedAnchor == nil && controller.isShelfVisible,
              "oversized camera popover falls back before opening any anchor")

        let refused = makePopover()
        refused.acceptsPresentation = false
        check(!controller.showPopover(refused, closeToCamera: true) && refused.capturedAnchor?.isVisible == false && controller.isShelfVisible,
              "synthetic presentation failure orders out its anchor and leaves shelf visible")

        let camera = makePopover()
        let originalFocus = shelfWindow.firstResponder
        check(controller.showPopover(camera, closeToCamera: true), "camera popover presents")
        let anchor = camera.capturedAnchor!
        check(anchor.isVisible && anchor.frame == near && anchor.ignoresMouseEvents && !anchor.canBecomeKey &&
              camera.capturedEdge == .minY && camera.capturedRect == NSRect(origin: .zero, size: near.size),
              "presentation uses isolated mouse-transparent anchor and opens downward")
        check(!shelfWindow.isVisible && !controller.isShelfVisible && controller.isKeyboardSession,
              "populated shelf tucks away while keyboard session remains active")
        camera.close()
        check(!anchor.isVisible && controller.isShelfVisible && shelfWindow.firstResponder === originalFocus,
              "closing camera popover restores shelf and previous keyboard focus")

        let interrupted = makePopover()
        check(controller.showPopover(interrupted, closeToCamera: true), "camera tool reopens cleanly")
        controller.showShelf(page: .tools)
        check(!interrupted.isShown && interrupted.capturedAnchor?.isVisible == false && controller.isShelfVisible,
              "explicit shelf reopen closes camera popup and anchor")

        let collision = makePopover()
        check(controller.showPopover(collision, closeToCamera: true), "camera tool opens before system collision")
        expandedSystemSurface = true
        controller.recheckForCheck()
        check(!collision.isShown && collision.capturedAnchor?.isVisible == false && !controller.isShelfVisible,
              "expanded system surface closes camera tool and does not reopen shelf")
        expandedSystemSurface = false
        controller.recheckForCheck()
        controller.showShelf(page: .tools)

        let shortTool = makePopover()
        let shortFrame = NSRect(x: near.midX - 170, y: near.minY - 136, width: 340, height: 134)
        let shortPopup = makeFixtureWindow(shortFrame)
        shortTool.contentViewController = shortPopup.contentViewController
        check(controller.showPopover(shortTool, closeToCamera: true), "short camera tool opens before testing hidden shelf overlap")
        let tuckedFrame = NSRect(x: near.midX - 150, y: near.minY - 211, width: 300, height: 24)
        check(tuckedFrame.intersects(shelf) && !tuckedFrame.intersects(shortFrame), "fixture overlaps only the tucked shelf")
        let tuckedPicker = makeFixtureWindow(tuckedFrame)
        tuckedPicker.title = "AirDrop"
        tuckedPicker.orderFrontRegardless()
        sharing = true
        controller.recheckForCheck()
        check(shortTool.isShown, "picker outside the tool does not collide with a tucked shelf")
        tuckedPicker.orderOut(nil)
        sharing = false
        shortTool.close()

        let sharingTool = makePopover()
        let popupFrame = NSRect(x: near.midX - 170, y: near.minY - 318, width: 340, height: 316)
        let fixturePopup = makeFixtureWindow(popupFrame)
        fixturePopup.orderBack(nil)
        sharingTool.contentViewController = fixturePopup.contentViewController
        check(controller.showPopover(sharingTool, closeToCamera: true), "camera tool opens before AirDrop collision")
        let pickerFrame = NSRect(x: near.midX - 150, y: near.minY - 300, width: 300, height: 40)
        check(pickerFrame.intersects(popupFrame) && !pickerFrame.intersects(shelf), "fixture overlaps only the tool")
        let picker = makeFixtureWindow(pickerFrame)
        picker.title = "AirDrop"
        picker.orderFrontRegardless()
        sharing = true
        controller.recheckForCheck()
        check(!sharingTool.isShown && sharingTool.capturedAnchor?.isVisible == false,
              "picker-overlap logic checks the visible tool frame beyond shelf")
        picker.orderOut(nil)
        sharing = false

        controller.showShelf(page: .tools)
        let sleeping = makePopover()
        check(controller.showPopover(sleeping, closeToCamera: true), "camera tool opens before session interruption")
        controller.suspendForCheck()
        check(!sleeping.isShown && sleeping.capturedAnchor?.isVisible == false && !controller.isKeyboardSession,
              "sleep or session suspension clears tool, anchor and keyboard session")
        await checkDefaultHoverEntry(geometry)
        await checkKeyboardShelf()
        checkReadingPrompter(geometry)
        await runPickerChecks(geometry)
    }

    private static func checkDefaultHoverEntry(_ geometry: NotchDropGeometry) async {
        let controller = NotchDropController(onDrop: { _, _ in nil }, onStore: { _ in nil },
                                             shelfState: { NotchShelfState() }, onShelfAction: { _ in })
        controller.refresh()
        let island = geometry.hoverFrame
        let requests = activationRequests
        defer { fixtureMouse = .zero; expandedSystemSurface = false }

        func dwell(at point: NSPoint) async {
            fixtureMouse = point
            controller.recheckForCheck()
            try? await Task.sleep(for: .milliseconds(95))
            controller.recheckForCheck()
        }

        await dwell(at: NSPoint(x: island.maxX + 12, y: island.maxY - 10))
        check(!controller.isShelfVisible, "ordinary menu bar hover does not open the shelf")
        let center = NSPoint(x: island.midX, y: island.maxY - 10)
        await dwell(at: center)
        check(controller.isShelfVisible && !controller.isKeyboardSession && activationRequests == requests,
              "central island entry opens the default shelf without application activation")
        expandedSystemSurface = true
        await dwell(at: center)
        check(!controller.isShelfVisible && activationRequests == requests,
              "an expanded system surface wins while the pointer is in the island")
    }

    private static func checkReadingPrompter(_ geometry: NotchDropGeometry) {
        var received: [URL] = []
        let controller = NotchDropController(onDrop: { _, _ in nil }, onStore: { received = $0; return nil },
                                             shelfState: { NotchShelfState() }, onShelfAction: { _ in })
        controller.refresh()
        let anchor = geometry.cameraPopoverAnchorFrame
        let window = makeFixtureWindow(NSRect(x: anchor.midX - 190, y: anchor.minY - 286, width: 380, height: 284))
        let editorBehavior: NSWindow.CollectionBehavior = [.moveToActiveSpace, .fullScreenPrimary]
        window.collectionBehavior = editorBehavior
        window.orderBack(nil)
        defer { window.orderOut(nil); fixtureMouse = .zero }

        func open(_ reading: Bool = true) -> RecordingPopover {
            controller.showShelf(page: .tools)
            let popover = makePopover()
            popover.contentViewController = window.contentViewController
            precondition(controller.isKeyboardSession && controller.showPopover(popover, closeToCamera: true))
            if reading { controller.setPrompterReading(true, for: popover) }
            return popover
        }

        let previous = NSWorkspace.shared.runningApplications.first {
            !$0.isTerminated && $0.processIdentifier != NSRunningApplication.current.processIdentifier
        }!
        frontmostApplication = previous
        keyboardAppIsActive = false
        let popover = open(false)
        controller.setPrompterReading(true, for: makePopover())
        check(controller.isKeyboardSession && controller.hasSavedPopoverFocusForCheck && controller.applicationBeforeKeyboardShelf == previous,
              "a stale popover cannot relinquish the current shelf's keyboard ownership")
        controller.setPrompterReading(true, for: popover)
        check(!controller.isKeyboardSession && !controller.hasSavedPopoverFocusForCheck && controller.applicationBeforeKeyboardShelf == nil,
              "starting to read relinquishes keyboard session, saved popover focus and prior app ownership")
        check(window.collectionBehavior.contains([.canJoinAllSpaces, .fullScreenAuxiliary]) &&
              !window.collectionBehavior.contains(.moveToActiveSpace), "reader window may join the current Space")
        controller.setPrompterReading(false, for: makePopover())
        controller.changeSpaceForCheck()
        check(popover.isShown && popover.capturedAnchor?.isVisible == true,
              "ordinary Space change and stale reading callbacks leave the aligned reader open")

        let file = FileManager.default.temporaryDirectory.appendingPathComponent("synthetic-notched-reading-drop.txt")
        controller.beginSyntheticDrop(file, at: .zero)
        check(popover.isShown && !controller.dropWindowForCheck.isVisible, "an unrelated drag away from the notch preserves reading")
        let point = NSPoint(x: geometry.dropFrame.midX, y: geometry.dropFrame.minY + 45)
        controller.sampleDropForCheck(at: point)
        check(popover.isShown && controller.dropWindowForCheck.isVisible, "approaching the notch arms a drop without dismissing reading")
        let drop = controller.dropWindowForCheck
        let input = SyntheticDrag(drop, at: drop.convertPoint(fromScreen: point), board: controller.boardForCheck)
        check(controller.destinationForCheck.performDragOperation(input) && received == [file] && !popover.isShown,
              "a committed Option drop still closes the reader and stores the file")
        controller.resetDragForCheck()

        let editor = open()
        controller.setPrompterReading(false, for: editor)
        check(window.collectionBehavior == editorBehavior && !controller.isKeyboardSession,
              "returning to edit restores normal window behavior without reclaiming the old shelf session")
        controller.changeSpaceForCheck()
        check(!editor.isShown, "editing or a transient tool keeps its existing Space dismissal behavior")

        let overlap = open()
        expandedSystemSurface = true
        controller.changeSpaceForCheck()
        check(!overlap.isShown, "expanded system activity still closes an active reader")
        expandedSystemSurface = false
        controller.recheckForCheck()

        let moved = open()
        fixtureScreenOffset += 200
        controller.changeSpaceForCheck()
        check(!moved.isShown, "reader is retired when the camera anchor no longer matches the screen")
        fixtureScreenOffset -= 200
        controller.changeSpaceForCheck()

        let disconnected = open()
        fixtureScreenRemoved = true
        controller.changeSpaceForCheck()
        check(!disconnected.isShown, "reader closes when its screen disappears")
        fixtureScreenRemoved = false
        controller.changeSpaceForCheck()

        let locked = open()
        controller.suspendForCheck()
        check(!locked.isShown && !controller.isKeyboardSession, "session lock closes reading and leaves no stale ownership")
    }

    private static func checkKeyboardShelf() async {
        let controller = NotchDropController(onDrop: { _, _ in nil }, onStore: { _ in nil },
                                             shelfState: { NotchShelfState() }, onShelfAction: { _ in })
        controller.refresh()
        let priorApp = NSWorkspace.shared.runningApplications.first {
            !$0.isTerminated && $0.processIdentifier != NSRunningApplication.current.processIdentifier
        }!
        frontmostApplication = priorApp
        keyboardAppIsActive = false
        let initialRequests = activationRequests
        controller.openPassiveShelfForCheck()
        check(controller.isShelfVisible && !controller.isKeyboardSession && activationRequests == initialRequests,
              "passively opened shelf never requests activation")
        controller.showShelf(page: .tray)
        check(controller.isKeyboardSession && activationRequests == initialRequests + 1 &&
              controller.applicationBeforeKeyboardShelf == priorApp,
              "explicit menu intent requests host activation and records the prior app")
        controller.settleForCheck()
        let window = controller.shelfWindowForCheck
        check((window.firstResponder as? NSView)?.accessibilityLabel() == "파일 보관함", "manual shelf focuses the current tab")
        window.selectNextKeyView(nil)
        check((window.firstResponder as? NSView)?.accessibilityLabel() == "도구", "AppKit's next-key traversal reaches the next control")

        let geometry = NotchDropGeometry.current()!
        let body = geometry.shelfFrame(showsFeedback: false, size: NotchShelfView.bodySize(for: NotchShelfState(), page: .tray))
        fixtureMouse = NSPoint(x: body.midX, y: body.midY)
        window.sendEvent(key("\u{1B}", code: 53, to: window))
        controller.recheckForCheck()
        check(!controller.isKeyboardSession && !controller.isShelfVisible, "Escape from a focused control closes manual shelf")
        await finishKeyboardDismissal(controller)
        check(!controller.isShelfVisible, "the pointer over the body does not reopen the closing shelf")
        check(restoredApplication == priorApp, "Escape returns focus to the recorded application")

        restoredApplication = nil
        fixtureMouse = .zero
        controller.showShelf(page: .tray)
        controller.settleForCheck()
        frontmostApplication = priorApp
        keyboardAppIsActive = false
        window.sendEvent(key("\u{1B}", code: 53, to: window))
        await finishKeyboardDismissal(controller)
        check(restoredApplication == nil, "dismissal never reactivates an app after the user switches away")

        controller.showShelf(page: .tray)
        controller.settleForCheck()
        keyWindow = window
        let priorRestorationRequests = restorationRequests
        window.sendEvent(key("\u{1B}", code: 53, to: window))
        fixtureMouse = .zero
        controller.recheckForCheck()
        try? await Task.sleep(for: .milliseconds(62))
        controller.stepShelfMotionForCheck()
        let trigger = geometry.belowMenuBarHoverFrame
        fixtureMouse = NSPoint(x: trigger.midX, y: trigger.midY)
        controller.recheckForCheck()
        check(controller.isShelfVisible && !controller.isKeyboardSession, "pointer reentry reverses the Escape close as a passive shelf")
        check(restoredApplication == priorApp && restorationRequests == priorRestorationRequests + 1,
              "passive reopening cannot cancel or duplicate the previous app's focus restoration")
        fixtureMouse = .zero

        controller.showShelf(page: .tray)
        controller.settleForCheck()
        try? await Task.sleep(for: .milliseconds(220))
        check(controller.isKeyboardSession && frontmostApplication == .current && restorationRequests == priorRestorationRequests + 1,
              "a later explicit reopening keeps its new keyboard session")

        keyWindow = makeFixtureWindow(body)
        window.sendEvent(key("\u{1B}", code: 53, to: window))
        await finishKeyboardDismissal(controller)
        check(restorationRequests == priorRestorationRequests + 1, "dismissal does not steal focus from another host window")
        keyWindow = nil
    }

    private static func finishKeyboardDismissal(_ controller: NotchDropController) async {
        for _ in 0..<60 {
            if !controller.shelfWindowForCheck.isVisible { return }
            try? await Task.sleep(for: .milliseconds(17))
            controller.stepShelfMotionForCheck()
        }
        preconditionFailure("Shelf motion did not complete")
    }

    private static func key(_ character: String, code: UInt16, to window: NSWindow) -> NSEvent {
        NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
                         windowNumber: window.windowNumber, context: nil, characters: character,
                         charactersIgnoringModifiers: character, isARepeat: false, keyCode: code)!
    }

    private static func runPickerChecks(_ geometry: NotchDropGeometry) async {
        var sharing = true
        var files: [URL] = []
        let controller = NotchDropController(onDrop: { _, _ in fatalError("Option drop must store") },
                                             onStore: { files = $0; return nil },
                                             shelfState: { NotchShelfState() }, onShelfAction: { _ in },
                                             shareInProgress: { sharing })
        controller.refresh()
        let body = geometry.shelfFrame(showsFeedback: false, size: NotchShelfView.bodySize(for: NotchShelfState(), page: .tray))
        let transparentPanel = geometry.shelfFrame(showsFeedback: false, size: NotchShelfView.panelSize)
        let picker = makeFixtureWindow(body.offsetBy(dx: 500, dy: 0))
        picker.title = "AirDrop"
        picker.orderBack(nil)
        controller.showShelf(page: .tray)
        check(controller.isShelfVisible, "far AirDrop picker leaves Files shelf available")

        let blank = NSRect(x: body.midX - 100, y: body.minY - 60, width: 200, height: 20)
        check(blank.intersects(transparentPanel) && !blank.intersects(body), "fixture overlaps only transparent panel reserve")
        picker.setFrame(blank, display: false)
        controller.recheckForCheck()
        check(controller.isShelfVisible, "picker overlapping only blank panel leaves visible shelf alone")
        controller.showShelf(page: .tray)
        check(controller.isShelfVisible, "picker overlapping only blank panel does not block explicit opening")

        let blocked = NSRect(x: body.midX - 90, y: body.minY + 20, width: 180, height: 28)
        picker.setFrame(blocked, display: false)
        controller.recheckForCheck()
        controller.showShelf(page: .tray)
        check(!controller.isShelfVisible, "picker overlapping proposed shelf body blocks opening")

        let banner = NSRect(x: body.midX - 90, y: body.minY - 30, width: 180, height: 12)
        picker.setFrame(banner, display: false)
        controller.showFeedback("합성 보관 오류", page: .tray)
        check(controller.shownMessageForCheck == nil && controller.queuedMessageForCheck == "합성 보관 오류" &&
              !controller.feedbackHoldStartedForCheck, "feedback covered by picker is queued without starting its timeout")
        controller.showShelf(page: .tray)
        check(controller.isShelfVisible, "ordinary shelf body can display while only the feedback strip is covered")
        picker.orderOut(nil)
        controller.recheckForCheck()
        check(controller.shownMessageForCheck == "합성 보관 오류" && controller.queuedMessageForCheck == nil &&
              controller.feedbackHoldStartedForCheck, "clearing picker restores queued feedback and starts the short display")
        picker.orderBack(nil)
        controller.recheckForCheck()
        check(!controller.isShelfVisible && controller.queuedMessageForCheck == "합성 보관 오류",
              "picker covering an active feedback strip defers the displayed message")
        picker.orderOut(nil)
        controller.recheckForCheck()
        check(controller.shownMessageForCheck == "합성 보관 오류" && controller.feedbackHoldStartedForCheck,
              "interrupted feedback receives a new display window")

        let target = geometry.dropFrame
        let left = NSPoint(x: target.midX - 70, y: target.minY + 42)
        let right = NSPoint(x: target.midX + 70, y: target.minY + 42)
        let camera = NSPoint(x: target.midX, y: target.maxY - 2)
        let clippedHalf = NSRect(x: target.midX + 10, y: target.minY, width: 150, height: 82)
        picker.setFrame(clippedHalf, display: false)
        picker.orderBack(nil)
        let fakeFile = FileManager.default.temporaryDirectory.appendingPathComponent("synthetic-notch-option-file.txt")
        controller.beginSyntheticDrop(fakeFile, at: left)
        let destination = controller.destinationForCheck
        let window = controller.dropWindowForCheck
        let leftLocal = window.convertPoint(fromScreen: left)
        let rightLocal = window.convertPoint(fromScreen: right)
        let cameraLocal = window.convertPoint(fromScreen: camera)
        let backing = destination.layer!.sublayers!.compactMap { $0 as? CAShapeLayer }.first!
        let visibleGuide = destination.subviews[0].layer!
        destination.setGuideVisible(true, animated: false)
        check(window.isVisible && !window.ignoresMouseEvents && visibleGuide.opacity == 0 &&
              destination.hitTest(leftLocal) === destination && destination.hitTest(cameraLocal) === destination,
              "partially covered capsule suppresses guide and preserves unrelated lower and camera destinations")
        check(backing.path!.contains(leftLocal) && !backing.path!.contains(rightLocal) &&
              destination.hitTest(rightLocal) == nil && !controller.canCommitForCheck(at: right),
              "picker rectangle is removed from translucent ink, hit-test and live commit")
        controller.sampleDropForCheck(at: right)
        check(window.ignoresMouseEvents, "pointer inside picker yields to the actual picker window")
        controller.sampleDropForCheck(at: left)
        check(!window.ignoresMouseEvents && controller.canCommitForCheck(at: left),
              "continuing to the uncovered region re-arms the same Finder drag")

        let covered = SyntheticDrag(window, at: rightLocal, board: controller.boardForCheck)
        destination.setPickerOcclusions([])
        precondition(destination.prepareForDragOperation(covered))
        check(!destination.performDragOperation(covered) && files.isEmpty,
              "final drop rejects actual picker overlap even if earlier hit paths are stale")
        controller.sampleDropForCheck(at: left)
        let info = SyntheticDrag(window, at: leftLocal, board: controller.boardForCheck)
        check(destination.performDragOperation(info) && files == [fakeFile], "Option drop commits to storage while picker remains open")
        controller.resetDragForCheck()

        let onlyCamera = NSRect(x: target.midX - 30, y: target.maxY - 22, width: 60, height: 24)
        picker.setFrame(onlyCamera, display: false)
        controller.beginSyntheticDrop(fakeFile, at: left)
        destination.setGuideVisible(true, animated: false)
        check(visibleGuide.opacity == 1 && destination.hitTest(leftLocal) === destination &&
              destination.hitTest(cameraLocal) == nil && !controller.canCommitForCheck(at: camera),
              "camera-only picker blocks that target while the capsule and its full guide remain usable")
        expandedSystemSurface = true
        controller.sampleDropForCheck(at: left)
        check(!window.isVisible && !controller.canCommitForCheck(at: left), "expanded system surface hides all app drop targets and rejects commit")
        expandedSystemSurface = false
        controller.resetDragForCheck()
        picker.orderOut(nil)
        sharing = false
        controller.recheckForCheck()
        controller.showFeedback("합성 짧은 상태", page: .tray)
        precondition(controller.shownMessageForCheck == "합성 짧은 상태" && controller.feedbackHoldStartedForCheck)
        // The five-second hold belongs to the visible banner, not the queue.
        for _ in 0..<60 {
            if controller.shownMessageForCheck == nil { break }
            try? await Task.sleep(for: .milliseconds(100))
        }
        check(controller.shownMessageForCheck == nil && !controller.feedbackHoldStartedForCheck,
              "short feedback expires after presentation")
    }

    private static func check(_ condition: @autoclosure () -> Bool, _ message: String) {
        precondition(condition(), message)
        print("PASS \(message)")
    }

    private static func makePopover() -> RecordingPopover {
        let popover = RecordingPopover()
        popover.contentSize = NSSize(width: 354, height: 248)
        return popover
    }

    private static func makeFixtureWindow(_ frame: NSRect) -> NotchPanel {
        let view = NSView()
        let window = NotchPanel(content: view, level: .floating)
        let controller = NSViewController()
        controller.view = view
        window.contentViewController = controller
        window.setFrame(frame, display: false)
        return window
    }
}

@MainActor
private final class SyntheticDrag: NSObject, NSDraggingInfo {
    let draggingDestinationWindow: NSWindow?
    let draggingLocation: NSPoint
    let draggingPasteboard: NSPasteboard
    let draggingSourceOperationMask: NSDragOperation = .copy
    let draggedImageLocation: NSPoint = .zero
    nonisolated var draggedImage: NSImage? { nil }
    let draggingSource: Any? = nil
    let draggingSequenceNumber = 1
    var draggingFormation: NSDraggingFormation = .default
    var animatesToDestination = false
    var numberOfValidItemsForDrop = 1
    let springLoadingHighlight: NSSpringLoadingHighlight = .none

    init(_ window: NSWindow, at location: NSPoint, board: NSPasteboard) {
        draggingDestinationWindow = window
        draggingLocation = location
        draggingPasteboard = board
    }

    func slideDraggedImage(to screenPoint: NSPoint) {}
    nonisolated override func namesOfPromisedFilesDropped(atDestination dropDestination: URL) -> [String]? { nil }
    func enumerateDraggingItems(options enumOpts: NSDraggingItemEnumerationOptions, for view: NSView?,
                                classes classArray: [AnyClass], searchOptions: [NSPasteboard.ReadingOptionKey: Any] = [:],
                                using block: (NSDraggingItem, Int, UnsafeMutablePointer<ObjCBool>) -> Void) {}
    func resetSpringLoading() {}
}
