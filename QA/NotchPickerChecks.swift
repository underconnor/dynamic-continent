import AppKit
import ObjectiveC

@MainActor
private final class RecordingPopover: NSPopover {
    var acceptsPresentation = true
    var capturedAnchor: NSWindow?
    var capturedRect = NSRect.zero
    var capturedEdge: NSRectEdge?
    var beforeCloseNotification: (() -> Void)?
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
        beforeCloseNotification?()
        NotificationCenter.default.post(name: NSPopover.didCloseNotification, object: self)
    }
}

@main
@MainActor
enum NotchPickerChecks {
    static var expandedSystemSurface = false
    static var systemIndicatorVisible = false
    static var fixtureNativeIslandControl = false
    static var keyboardAppIsActive = true
    private static var defersActivationForHaptics = false
    static var fixtureMouse = NSPoint.zero
    static var fixtureLeft = false
    static var fixtureOption = false
    static var fixtureScreenRemoved = false
    static var fixtureNotchless = false
    static var fixtureScreenOffset: CGFloat = 10_000
    static var frontmostApplication: NSRunningApplication?
    static var keyWindow: NSWindow?
    private static var activationRequests = 0
    private static var restorationRequests = 0
    private static var restoredApplication: NSRunningApplication?

    static func requestActivation() {
        activationRequests += 1
        guard !defersActivationForHaptics else { return }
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
        let shelf = geometry.shelfFrame(showsFeedback: false,
                                       size: NotchShelfView.bodySize(for: NotchShelfState(), page: .tools))
        check(near.size == NSSize(width: 2, height: 2) && near.midX == shelf.midX,
              "transparent anchor is 2 × 2 pt and centered under the notch")
        check(near.maxY == shelf.maxY && near.maxY + NotchDropGeometry.gapBelowNotch == geometry.dropFrame.maxY - geometry.systemBandHeight,
              "full anchor lies below the camera safe band")
        check(geometry.cameraPopoverFits(NSSize(width: 354, height: 260)) &&
              !geometry.cameraPopoverFits(NSSize(width: 100, height: 10_000)),
              "normal tool fits below notch, undersized display falls back")
        check(NSScreen.screens.allSatisfy { !near.intersects($0.frame) }, "test geometry is offscreen")
        checkHoverGeometry(geometry)
        fixtureNotchless = true
        let fallback = NotchDropGeometry.current()!
        fixtureNotchless = false
        check(fallback.topGuideWidth == 54 && !fallback.allowsIslandClick(at: NSPoint(x: fallback.hoverFrame.midX, y: fallback.hoverFrame.midY)),
              "notchless display keeps fallback hover without treating its menu bar as a physical island")
        checkHoverGeometry(fallback)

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
        let popupBottom = shelf.minY - 65
        let popupFrame = NSRect(x: near.midX - 170, y: popupBottom, width: 340, height: near.minY - popupBottom - 2)
        let fixturePopup = makeFixtureWindow(popupFrame)
        fixturePopup.orderBack(nil)
        sharingTool.contentViewController = fixturePopup.contentViewController
        check(controller.showPopover(sharingTool, closeToCamera: true), "camera tool opens before AirDrop collision")
        let pickerFrame = NSRect(x: near.midX - 150, y: shelf.minY - 48, width: 300, height: 40)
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
        await checkIslandPin(geometry)
        await checkNativeHapticDriver(geometry)
        await checkKeyboardShelf()
        checkNativeToolFocus(geometry)
        checkFirstDropTheme(geometry)
        checkReadingPrompter(geometry)
        await runPickerChecks(geometry)
    }

    private static func checkFirstDropTheme(_ geometry: NotchDropGeometry) {
        let defaults = UserDefaults.standard
        let themeKey = NotchShelfPreferences.themeKey
        let originalTheme = defaults.object(forKey: themeKey)
        defer { defaults.set(originalTheme, forKey: themeKey) }
        defaults.set(NotchShelfTheme.dark.rawValue, forKey: themeKey)
        let controller = NotchDropController(onDrop: { _, _ in nil }, onStore: { _ in nil },
                                              shelfState: { NotchShelfState() }, onShelfAction: { _ in }, performHaptic: { _ in })
        controller.refresh()
        let file = URL(fileURLWithPath: "/tmp/dc-theme-test.txt")
        let target = NSPoint(x: geometry.dropFrame.midX, y: geometry.dropFrame.minY + 40)
        defaults.set(NotchShelfTheme.light.rawValue, forKey: themeKey)
        controller.beginSyntheticDrop(file, at: target)
        check(controller.dropWindowForCheck.isVisible &&
              controller.destinationForCheck.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .aqua,
              "first visible drop guide uses the saved light theme before a shelf refresh")
        controller.resetDragForCheck()
        defaults.set(NotchShelfTheme.island.rawValue, forKey: themeKey)
        controller.beginSyntheticDrop(file, at: target)
        let fill = controller.destinationForCheck.subviews.first?.layer?.backgroundColor
        check(controller.destinationForCheck.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua &&
              fill == NSColor.black.cgColor, "island-black drop guide stays pure black")
        controller.resetDragForCheck()
    }

    private static func checkNativeToolFocus(_ geometry: NotchDropGeometry) {
        guard let priorApp = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.finder").first else {
            fatalError("This focus check requires Finder.")
        }
        let savedForeground = frontmostApplication
        let savedActive = keyboardAppIsActive
        defer { frontmostApplication = savedForeground; keyboardAppIsActive = savedActive; keyWindow = nil }
        var actions: [NotchShelfAction] = []
        let controller = NotchDropController(onDrop: { _, _ in nil }, onStore: { _ in nil },
                                              shelfState: { NotchShelfState() }, onShelfAction: { actions.append($0) })
        controller.refresh()
        for action in [NotchShelfAction.chooseFiles, .sampleColor] {
            frontmostApplication = priorApp
            controller.showShelf(page: .tray)
            controller.settleForCheck()
            let shelf = controller.shelfWindowForCheck
            shelf.selectNextKeyView(nil)
            let focused = shelf.firstResponder
            check(focused is NSView && controller.applicationBeforeKeyboardShelf === priorApp,
                  "keyboard shelf records a control and prior application before the native tool")
            controller.performShelfActionForCheck(action)
            check(actions.last == action && controller.isKeyboardSession,
                  "dispatching a native tool does not destroy the originating keyboard session")
            check(controller.beginNativeTool() && !controller.isShelfVisible && !controller.beginNativeTool(),
                  "native tool suspends the shelf and prevents a second native tool from opening")
            let closingPanel = action == .chooseFiles ? NSOpenPanel() : nil
            keyWindow = closingPanel
            let restorations = restorationRequests
            controller.endNativeTool(closingWindow: closingPanel)
            check(controller.isKeyboardSession && shelf.firstResponder === focused && restorationRequests == restorations,
                  "native completion returns to the same shelf control while the host still owns focus")
            check(controller.applicationBeforeKeyboardShelf === priorApp,
                  "the prior app is retained for Escape after returning to the shelf")
            keyWindow = nil
            controller.dismissForSettings()
        }

        frontmostApplication = priorApp
        keyboardAppIsActive = false
        controller.openPassiveShelfForCheck()
        check(controller.beginNativeTool(), "passive shelf can start a native tool")
        frontmostApplication = .current
        keyboardAppIsActive = true
        let restorations = restorationRequests
        controller.endNativeTool()
        check(!controller.isShelfVisible && restoredApplication === priorApp && restorationRequests == restorations + 1,
              "completing a passive shelf tool restores the prior app instead of opening a keyboard shelf")

        frontmostApplication = priorApp
        controller.showShelf(page: .tray)
        check(controller.beginNativeTool(), "keyboard shelf starts a second native tool")
        keyWindow = makeFixtureWindow(geometry.dropFrame)
        controller.endNativeTool()
        check(!controller.isShelfVisible && restorationRequests == restorations + 1,
              "native completion cannot displace another key window of the host")
        keyWindow = nil

        frontmostApplication = priorApp
        controller.showShelf(page: .tray)
        check(controller.beginNativeTool(), "keyboard shelf starts a native tool before foreground changes")
        frontmostApplication = priorApp
        keyboardAppIsActive = false
        controller.endNativeTool()
        check(!controller.isShelfVisible && restorationRequests == restorations + 1,
              "late native completion does not take focus from an app the user switched to")

        frontmostApplication = priorApp
        controller.showShelf(page: .tray)
        let popover = makePopover()
        check(controller.showPopover(popover), "keyboard shelf opens the ordinary tool before a host window takes focus")
        keyWindow = makeFixtureWindow(geometry.dropFrame)
        popover.close()
        check(!controller.isKeyboardSession && controller.applicationBeforeKeyboardShelf == nil &&
              restorationRequests == restorations + 1,
              "closing an ordinary popover relinquishes the keyboard session if another host window owns focus")
    }

    private static func checkHoverGeometry(_ geometry: NotchDropGeometry) {
        let island = geometry.hoverFrame
        let strip = geometry.belowMenuBarHoverFrame
        let nativeWidth = geometry.topGuideWidth
        let inset = min(8, floor(nativeWidth / 8))
        check(island.midX == geometry.dropFrame.midX && strip.midX == island.midX &&
              island.width == nativeWidth - 2 * inset && island.height == geometry.systemBandHeight + 3 &&
              strip.size == NSSize(width: 94, height: 12) && island.minY == strip.maxY,
              "opening regions stay centered and meet at the narrowed boundary")
        let islandRim = NSPoint(x: island.maxX + 2, y: island.midY)
        let tabShoulder = NSPoint(x: strip.maxX + 3, y: strip.midY)
        let tabRow = NSPoint(x: strip.midX, y: strip.minY - 2)
        check(geometry.allowsHover(at: NSPoint(x: island.midX, y: island.midY), placement: .notch),
              "the physical or fallback island center remains an opening target")
        check(!geometry.allowsHover(at: islandRim, placement: .notch)
              && geometry.allowsHover(at: islandRim, placement: .notch, continuing: true),
              "the trimmed island shoulder still retains an already-open shelf")
        for point in [tabShoulder, tabRow] {
            check(!geometry.allowsHover(at: point, placement: .belowMenuBar)
                  && geometry.allowsHover(at: point, placement: .belowMenuBar, continuing: true)
                  && geometry.approachFrame.contains(point),
                  "trimmed tab-area points keep the old continuation and drag targets")
        }
        check(!geometry.allowsHover(at: NSPoint(x: island.midX, y: island.midY), placement: .manual),
              "manual placement remains inert")
        print("HOVER display guide=\(nativeWidth) original=\(nativeWidth)×\(geometry.systemBandHeight + 7) opening=\(island.width)×\(island.height) below=110×18→94×12")
    }

    private static func checkNativeHapticDriver(_ geometry: NotchDropGeometry) async {
        typealias Pattern = NSHapticFeedbackManager.FeedbackPattern
        typealias Time = NSHapticFeedbackManager.PerformanceTime
        typealias NativePerform = @convention(c) (AnyObject, Selector, Pattern.RawValue, Time.RawValue) -> Void

        // Observe and forward the actual AppKit performer message in this QA process.
        // The controller uses its production default instead of a counted fake.
        let selector = #selector(NSHapticFeedbackPerformer.perform(_:performanceTime:))
        let performer = NSHapticFeedbackManager.defaultPerformer
        guard let performerClass = object_getClass(performer),
              let method = class_getInstanceMethod(performerClass, selector) else {
            fatalError("AppKit haptic performer is unavailable for observation.")
        }
        let implementation = method_getImplementation(method)
        let original = unsafeBitCast(implementation, to: NativePerform.self)
        var patterns: [Pattern] = []
        var times: [Time] = []
        var active: [Bool] = []
        let capture: @convention(block) (AnyObject, Pattern.RawValue, Time.RawValue) -> Void = { target, pattern, time in
            MainActor.assumeIsolated {
                if let pattern = Pattern(rawValue: pattern), let time = Time(rawValue: time) {
                    patterns.append(pattern)
                    times.append(time)
                    active.append(keyboardAppIsActive)
                }
            }
            original(target, selector, pattern, time)
        }
        let proxy = imp_implementationWithBlock(capture)
        method_setImplementation(method, proxy)

        let defaults = UserDefaults.standard
        let haptics = NotchShelfPreferences.openingHapticsKey
        let previousActive = keyboardAppIsActive
        defaults.removeObject(forKey: haptics)
        defer {
            method_setImplementation(method, implementation)
            imp_removeBlock(proxy)
            defaults.removeObject(forKey: haptics)
            keyboardAppIsActive = previousActive
            defersActivationForHaptics = false
            fixtureMouse = .zero
        }
        let controller = NotchDropController(onDrop: { _, _ in nil }, onStore: { _ in nil },
                                             shelfState: { NotchShelfState() }, onShelfAction: { _ in })
        controller.refresh()
        let hover = NSPoint(x: geometry.hoverFrame.midX, y: geometry.hoverFrame.maxY - 10)
        let drag = NSPoint(x: geometry.dropFrame.midX, y: geometry.dropFrame.midY)
        let file = URL(fileURLWithPath: "/tmp/dc-haptic-fixture.txt")

        keyboardAppIsActive = false
        fixtureMouse = hover
        controller.recheckForCheck()
        try? await Task.sleep(for: .milliseconds(95))
        controller.recheckForCheck()
        controller.recheckForCheck()
        check(patterns == [.generic] && active == [false] && controller.isShelfVisible,
              "inactive hover reaches the real AppKit performer exactly once")
        controller.dismissForSettings()

        defersActivationForHaptics = true
        controller.showShelf()
        check(patterns == [.generic], "manual opening waits for activation before requesting the haptic")
        keyboardAppIsActive = true
        controller.focusKeyboardShelfForCheck()
        controller.focusKeyboardShelfForCheck()
        controller.showShelf()
        check(patterns == [.generic, .generic] && active == [false, true],
              "keyboard opening reaches the AppKit performer once after activation")
        controller.dismissForSettings()
        defersActivationForHaptics = false
        keyboardAppIsActive = false

        controller.beginSyntheticTextDragForCheck(at: drag)
        controller.resetDragForCheck()
        check(patterns.count == 2, "text drag produces no haptic")
        controller.beginSyntheticDrop(file, at: drag)
        controller.sampleDropForCheck(at: drag)
        controller.resetDragForCheck()
        check(patterns == [.generic, .generic, .alignment] && active == [false, true, false],
              "visible file guide reaches the AppKit alignment performer once")

        ShelfHapticFeedback.opening.play()
        check(patterns.last == .generic && patterns.count == 4, "settings preview uses the native opening pattern")
        defaults.set(false, forKey: haptics)
        ShelfHapticFeedback.opening.play()
        controller.beginSyntheticDrop(file, at: drag)
        controller.resetDragForCheck()
        check(patterns.count == 4 && times == [.now, .now, .now, .now],
              "disabled feedback is quiet and all enabled requests use immediate timing")
        print("Native AppKit haptic requests: hover, post-activation manual, drag, preview. Actual trackpad sensation requires a physical check.")
    }

    private static func checkDefaultHoverEntry(_ geometry: NotchDropGeometry) async {
        var pulses = 0
        let haptics = NotchShelfPreferences.openingHapticsKey
        UserDefaults.standard.set(true, forKey: haptics)
        defer { UserDefaults.standard.removeObject(forKey: haptics) }
        let controller = NotchDropController(onDrop: { _, _ in nil }, onStore: { _ in nil },
                                             shelfState: { NotchShelfState() }, onShelfAction: { _ in }, performHaptic: { _ in pulses += 1 })
        controller.refresh()
        let island = geometry.hoverFrame
        let requests = activationRequests
        defer { fixtureMouse = .zero; expandedSystemSurface = false; systemIndicatorVisible = false }

        func dwell(at point: NSPoint) async {
            fixtureMouse = point
            controller.recheckForCheck()
            try? await Task.sleep(for: .milliseconds(95))
            controller.recheckForCheck()
        }

        await dwell(at: NSPoint(x: island.maxX + 12, y: island.maxY - 10))
        check(!controller.isShelfVisible, "ordinary menu bar hover does not open the shelf")
        let lane = geometry.belowMenuBarHoverFrame
        let tabCenter = NSPoint(x: lane.midX, y: lane.midY)
        await dwell(at: tabCenter)
        check(!controller.isShelfVisible && pulses == 0, "central tab below the island remains outside default hover entry")
        let formerIslandEdge = NSPoint(x: island.maxX + 2, y: island.midY)
        for point in [formerIslandEdge, NSPoint(x: lane.maxX + 3, y: lane.midY),
                      NSPoint(x: lane.midX, y: lane.minY - 2)] {
            await dwell(at: point)
            check(!controller.isShelfVisible && pulses == 0, "dwelling in a trimmed tab-area point does not open the shelf")
        }
        let center = NSPoint(x: island.midX, y: island.maxY - 10)
        fixtureMouse = center
        controller.recheckForCheck()
        check(!controller.isShelfVisible, "central hover waits for the existing dwell")
        await dwell(at: center)
        check(controller.isShelfVisible && !controller.isKeyboardSession && activationRequests == requests,
              "central island entry opens the default shelf without application activation")
        check(pulses == 1, "opening from hover sends exactly one haptic")
        await dwell(at: formerIslandEdge)
        try? await Task.sleep(for: .milliseconds(335))
        controller.recheckForCheck()
        check(controller.isShelfVisible && pulses == 1, "the old island shoulder holds an already-open shelf past the normal leave grace")
        await dwell(at: center)
        controller.refresh()
        check(pulses == 1, "dwelling and refreshing an open shelf never repeat the haptic")
        systemIndicatorVisible = true
        controller.recheckForCheck()
        check(!controller.isShelfVisible && controller.shelfWindowForCheck.frame.maxY == geometry.shelfTop,
              "a window-backed system indicator closes the passive shelf without moving it")
        systemIndicatorVisible = false
        await dwell(at: center)
        check(!controller.isShelfVisible && pulses == 1, "a stationary pointer cannot reopen after the indicator clears")
        await dwell(at: .zero)
        await dwell(at: center)
        check(controller.isShelfVisible && pulses == 2, "leaving and hovering again opens at the original anchor")
        expandedSystemSurface = true
        await dwell(at: center)
        check(!controller.isShelfVisible && activationRequests == requests,
              "an expanded system surface wins while the pointer is in the island")
        fixtureMouse = .zero
        expandedSystemSurface = false
        controller.recheckForCheck()
        UserDefaults.standard.set(false, forKey: haptics)
        UserDefaults.standard.set(ShelfHoverPlacement.belowMenuBar.rawValue, forKey: ShelfHoverPlacement.defaultsKey)
        defer { UserDefaults.standard.removeObject(forKey: ShelfHoverPlacement.defaultsKey) }
        controller.refresh()
        await dwell(at: tabCenter)
        check(controller.isShelfVisible && pulses == 2 && controller.shelfWindowForCheck.frame.maxY == geometry.shelfTop,
              "the optional below-island hover still opens at the original anchor")
    }

    private static func checkIslandPin(_ geometry: NotchDropGeometry) async {
        let center = NSPoint(x: geometry.hoverFrame.midX, y: geometry.hoverFrame.maxY - 10)
        guard geometry.allowsIslandClick(at: center) else { return }
        let defaults = UserDefaults.standard
        let pageKey = "lastNotchShelfPage"
        let savedPage = defaults.object(forKey: pageKey)
        let savedPlacement = defaults.object(forKey: ShelfHoverPlacement.defaultsKey)
        defaults.removeObject(forKey: pageKey)
        defaults.set(ShelfHoverPlacement.manual.rawValue, forKey: ShelfHoverPlacement.defaultsKey)
        defer {
            defaults.set(savedPage, forKey: pageKey)
            defaults.set(savedPlacement, forKey: ShelfHoverPlacement.defaultsKey)
            fixtureMouse = .zero
            fixtureLeft = false
            fixtureNativeIslandControl = false
        }
        var visibleDashboardUpdates = 0
        var pulses = 0
        let controller = NotchDropController(onDrop: { _, _ in nil }, onStore: { _ in nil },
                                             shelfState: { NotchShelfState() }, onShelfAction: { _ in },
                                             onShelfPresented: { visibleDashboardUpdates += 1 }, performHaptic: { _ in pulses += 1 })
        controller.refresh()
        let requests = activationRequests
        let waitForClick = Duration.milliseconds(130)

        func click(at point: NSPoint, modifiers: NSEvent.ModifierFlags = []) async {
            controller.islandMouseForCheck(.leftMouseDown, at: point, modifiers: modifiers)
            controller.islandMouseForCheck(.leftMouseUp, at: point, modifiers: modifiers)
            try? await Task.sleep(for: waitForClick)
        }

        await click(at: NSPoint(x: geometry.belowMenuBarHoverFrame.midX, y: geometry.belowMenuBarHoverFrame.midY))
        await click(at: center, modifiers: .option)
        fixtureNativeIslandControl = true
        await click(at: center)
        fixtureNativeIslandControl = false
        check(!controller.isShelfVisible && visibleDashboardUpdates == 0, "tab-area, modified and native activity clicks never pin the shelf")
        controller.islandMouseForCheck(.leftMouseDown, at: center)
        controller.islandMouseForCheck(.leftMouseUp, at: center)
        fixtureNativeIslandControl = true
        try? await Task.sleep(for: waitForClick)
        fixtureNativeIslandControl = false
        check(!controller.isShelfVisible && visibleDashboardUpdates == 0,
              "a native activity that appears after mouse-up vetoes the pending pin")

        controller.islandMouseForCheck(.leftMouseDown, at: center)
        controller.islandMouseForCheck(.leftMouseDragged, at: center)
        controller.islandMouseForCheck(.leftMouseUp, at: center)
        try? await Task.sleep(for: waitForClick)
        check(!controller.isShelfVisible, "an island press that becomes a drag never pins the shelf")

        await click(at: center)
        check(controller.isShelfPinned && controller.isDashboardVisible && visibleDashboardUpdates == 1 &&
              pulses == 1 && activationRequests == requests,
              "a completed island click opens and pins the fresh dashboard without activating")
        fixtureMouse = .zero
        controller.recheckForCheck()
        try? await Task.sleep(for: .milliseconds(370))
        controller.recheckForCheck()
        await click(at: .zero)
        check(controller.isShelfPinned && controller.isShelfVisible, "leaving and clicking outside preserve the pinned shelf")

        let ordinaryTool = makePopover()
        check(controller.showPopover(ordinaryTool), "a pinned shelf can open a tool")
        ordinaryTool.close()
        check(controller.isShelfPinned && controller.isShelfVisible, "closing a tool keeps the pinned shelf open")
        await click(at: center)
        check(!controller.isShelfPinned && !controller.isShelfVisible, "a second island click intentionally closes the pinned shelf")

        await click(at: center)
        controller.shelfWindowForCheck.sendEvent(key("\u{1B}", code: 53, to: controller.shelfWindowForCheck))
        check(!controller.isShelfPinned && !controller.isShelfVisible, "Escape intentionally closes a pinned shelf")

        await click(at: center)
        let interruptedTool = makePopover()
        var dashboardVisibleDuringClosure: Bool?
        interruptedTool.beforeCloseNotification = { [weak controller] in
            dashboardVisibleDuringClosure = controller?.isDashboardVisible
        }
        check(controller.showPopover(interruptedTool), "pinned shelf stays open while a tool is presenting")
        controller.setIndicatorFallbackForCheck(true)
        check(!controller.isShelfPinned && !controller.isShelfVisible &&
              controller.shelfWindowForCheck.frame.maxY == geometry.shelfTop,
              "a frame-less indicator actively closes the pin without moving the shelf")
        check(!interruptedTool.isShown && dashboardVisibleDuringClosure == false,
              "indicator dismissal marks the dashboard hidden before the tool can restart its queries")
        await click(at: center)
        check(!controller.isShelfVisible, "a click cannot reopen while a fallback indicator is active")
        controller.setIndicatorFallbackForCheck(false)
        controller.recheckForCheck()
        check(!controller.isShelfVisible && !controller.isShelfPinned, "the pin is not restored when the indicator ends")
        await click(at: center)
        check(controller.isShelfPinned && controller.isDashboardVisible,
              "a fresh explicit island click can reopen after the indicator clears")
        systemIndicatorVisible = true
        controller.recheckForCheck()
        check(!controller.isShelfPinned && !controller.isShelfVisible &&
              controller.shelfWindowForCheck.frame.maxY == geometry.shelfTop,
              "a window-backed indicator also closes a pinned shelf without changing its anchor")
        systemIndicatorVisible = false
        await click(at: center)
        controller.dismissForSettings()
        check(!controller.isShelfPinned && !controller.isShelfVisible, "explicit Settings dismisses the pinned shelf")

        controller.showShelf(page: .dashboard)
        let window = controller.shelfWindowForCheck
        for _ in NotchShelfState().pages { window.selectNextKeyView(nil) }
        guard let pin = window.firstResponder as? NSButton, pin.accessibilityLabel() == "선반 고정" else {
            fatalError("Keyboard navigation did not reach the shelf pin")
        }
        pin.performClick(nil)
        check(controller.isShelfPinned, "the real shelf pin action is reachable from the keyboard")
        pin.performClick(nil)
        check(!controller.isShelfPinned && !controller.isShelfVisible,
              "the focused pin action can explicitly close the shelf")

        if let finder = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.finder").first {
            let previousForeground = frontmostApplication
            let previousActive = keyboardAppIsActive
            frontmostApplication = finder
            controller.showShelf(page: .dashboard)
            pin.performClick(nil)
            let returns = restorationRequests
            controller.setIndicatorFallbackForCheck(true)
            check(!controller.isShelfVisible && !controller.isShelfPinned && restorationRequests == returns + 1 &&
                  restoredApplication === finder, "a volume indicator also returns a keyboard pin to its prior application")
            controller.setIndicatorFallbackForCheck(false)
            frontmostApplication = previousForeground
            keyboardAppIsActive = previousActive
        }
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
        check((window.firstResponder as? NSView)?.accessibilityLabel() == NotchShelfPage.tray.title, "manual shelf focuses the current tab")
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
        let trigger = geometry.hoverFrame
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
        var pulses = 0
        let controller = NotchDropController(onDrop: { _, _ in fatalError("Option drop must store") },
                                             onStore: { files = $0; return nil },
                                             shelfState: { NotchShelfState() }, onShelfAction: { _ in },
                                             shareInProgress: { sharing }, performHaptic: { _ in pulses += 1 })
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
        let beforeCoveredGuide = pulses
        controller.beginSyntheticDrop(fakeFile, at: left)
        check(pulses == beforeCoveredGuide, "a guide suppressed by the AirDrop picker remains silent")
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
        let beforeUncoveredGuide = pulses
        controller.beginSyntheticDrop(fakeFile, at: left)
        controller.sampleDropForCheck(at: left)
        check(pulses == beforeUncoveredGuide + 1, "one haptic per visible drag guide, including repeat samples")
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
