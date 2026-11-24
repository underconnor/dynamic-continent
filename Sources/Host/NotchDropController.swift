import AppKit
import CoreAudio
import IOKit.hidsystem
import os

@MainActor
enum ShelfHapticFeedback {
    case opening
    case dragTarget

    private static let log = Logger(subsystem: "kr.flyjung.DynamicContinent", category: "Haptics")

    func play(using request: @MainActor (Self) -> Void = Self.request) {
        guard UserDefaults.standard.object(forKey: NotchShelfPreferences.openingHapticsKey) as? Bool ?? true else { return }
        request(self)
    }

    static func request(_ feedback: Self) {
        let pattern: NSHapticFeedbackManager.FeedbackPattern = feedback == .dragTarget ? .alignment : .generic
        // The shelf and drop guide can be nonactivating and outside normal window drawing.
        NSHapticFeedbackManager.defaultPerformer.perform(pattern, performanceTime: .now)
        log.debug("Requested AppKit haptic pattern \(pattern.rawValue, privacy: .public)")
    }
}

@MainActor
final class NotchDropController {
    static let enabledDefaultsKey = "notchDropEnabled"

    private let onDrop: ([URL], NSWindow) -> String?
    private let onStore: ([URL]) -> String?
    private let shelfState: () -> NotchShelfState
    private let onShelfAction: (NotchShelfAction) -> Void
    private let onShelfPresented: () -> Void
    private let shareInProgress: () -> Bool
    private let performHaptic: @MainActor (ShelfHapticFeedback) -> Void
    private var notifiedDragApproach = false
    private var awaitingKeyboardHaptic = false
    private let dragPasteboard = NSPasteboard(name: .drag)

    private var started = false
    private struct NativeToolSession {
        let returnsToShelf: Bool
        let previousApplication: NSRunningApplication?
        weak var focusedControl: NSView?
        var mayRestoreFocus = true
    }
    private var nativeToolSession: NativeToolSession?
    private var availability = ShelfSessionAvailability()
    private var geometry: NotchDropGeometry?
    private var monitors: [Any] = []
    private var observations: [(NotificationCenter, any NSObjectProtocol)] = []
    private var idleDragChangeCount = 0
    private var pressDragChangeCount: Int?
    private var pressTimer: Timer?
    private var hoverTimer: Timer?
    private var dragHideTask: Task<Void, Never>?
    private var shelfHoldTask: Task<Void, Never>?
    private var hoverPlacement = ShelfHoverPlacement.current()
    private var hoverStarted: TimeInterval?
    private var outsideSince: TimeInterval?
    private var previousPageRegion: (frame: NSRect, expires: TimeInterval)?
    private var keyboardSession = false
    private(set) var applicationBeforeKeyboardShelf: NSRunningApplication?
    private weak var focusBeforePopover: NSView?
    private var ignoreTriggerUntilExit = false
    private var systemPriority = ShelfSystemPriority()
    private var shelfPositionSample: TimeInterval?
    private var transientIndicatorUntil: TimeInterval = 0
    private var audioObservation: ShelfAudioIndicatorObservation?
    private static let pageKey = "lastNotchShelfPage"
    private var shelfPage = UserDefaults.standard.string(forKey: pageKey).flatMap(NotchShelfPage.init(rawValue:)) ?? .tray
    private var isShelfClosing = false
    private var shelfPopover: NSPopover?
    private var cameraPopoverAnchor: NotchPanel?
    private var prompterReading = false
    private var prompterEditingWindowBehavior: NSWindow.CollectionBehavior?
    private var popoverCloseObservation: (any NSObjectProtocol)?
    private var feedback: String?
    private var deferredFeedback: (message: String, page: NotchShelfPage?)?

    private lazy var shelfView = NotchShelfView(
        onAction: { [weak self] in self?.performShelfAction($0) },
        onPage: { [weak self] in self?.selectShelfPage($0) },
        onDismiss: { [weak self] in self?.dismissFromKeyboard() }
    )
    private lazy var shelfPanel = NotchPanel(content: shelfView, level: .floating, acceptsKeyboard: true) { [weak self] in
        guard let self, isShelfVisible, shelfPopover == nil else { return false }
        dismissFromKeyboard()
        return true
    }
    private lazy var dropView = NotchFileDropView(
        onDrop: { [weak self] urls, window, store in self?.deliver(urls, from: window, store: store) ?? false },
        onDragFinished: { [weak self] in self?.finishPress(allowDrop: false) },
        canCommitAt: { [weak self] point in self?.canCommitDrop(at: point) == true }
    )
    // Keep the destination above standard menu windows and below the
    // system's drag-image layer. The idle shelf remains below the menu bar.
    private lazy var dropPanel = NotchPanel(content: dropView, level: .popUpMenu)

    init(
        onDrop: @escaping ([URL], NSWindow) -> String?,
        onStore: @escaping ([URL]) -> String?,
        shelfState: @escaping () -> NotchShelfState,
        onShelfAction: @escaping (NotchShelfAction) -> Void,
        onShelfPresented: @escaping () -> Void = {},
        shareInProgress: @escaping () -> Bool = { false },
        performHaptic: @escaping @MainActor (ShelfHapticFeedback) -> Void = ShelfHapticFeedback.request
    ) {
        self.onDrop = onDrop
        self.onStore = onStore
        self.shelfState = shelfState
        self.onShelfAction = onShelfAction
        self.onShelfPresented = onShelfPresented
        self.shareInProgress = shareInProgress
        self.performHaptic = performHaptic
        UserDefaults.standard.register(defaults: [Self.enabledDefaultsKey: true])
    }

    isolated deinit {
        monitors.forEach(NSEvent.removeMonitor)
        for (center, observation) in observations { center.removeObserver(observation) }
        pressTimer?.invalidate()
        hoverTimer?.invalidate()
        audioObservation?.stop()
        if let popoverCloseObservation { NotificationCenter.default.removeObserver(popoverCloseObservation) }
        shelfPopover?.close()
        cameraPopoverAnchor?.orderOut(nil)
        dragHideTask?.cancel()
        shelfHoldTask?.cancel()
    }

    private var dropEnabled: Bool { UserDefaults.standard.bool(forKey: Self.enabledDefaultsKey) }
    private var available: Bool { availability.allowsInteraction }
    private var leftButtonDown: Bool { NSEvent.pressedMouseButtons & 1 != 0 }

    func start() {
        guard !started else { return }
        started = true
        geometry = NotchDropGeometry.current()
        idleDragChangeCount = dragPasteboard.changeCount
        audioObservation = ShelfAudioIndicatorObservation { [weak self] in self?.reserveIndicatorClearance() }
        audioObservation?.start()

        let events: NSEvent.EventTypeMask = [.mouseMoved, .leftMouseDown, .leftMouseDragged, .leftMouseUp]
        if let monitor = NSEvent.addGlobalMonitorForEvents(matching: events, handler: { [weak self] event in
            self?.handle(event)
        }) {
            monitors.append(monitor)
        }
        if let monitor = NSEvent.addGlobalMonitorForEvents(matching: .systemDefined, handler: { [weak self] event in
            self?.handle(event)
        }) {
            monitors.append(monitor)
        }
        if let monitor = NSEvent.addLocalMonitorForEvents(matching: events.union(.systemDefined), handler: { [weak self] event in
            self?.handle(event)
            return event
        }) {
            monitors.append(monitor)
        }

        observe(NSApplication.didChangeScreenParametersNotification, in: .default) { $0.resetPosition(keepingReader: true) }
        observe(NSApplication.didBecomeActiveNotification, in: .default) { $0.focusKeyboardShelf() }
        observe(NSApplication.didResignActiveNotification, in: .default) {
            if $0.keyboardSession && $0.shelfPopover == nil { $0.hideShelf() }
        }
        let workspace = NSWorkspace.shared.notificationCenter
        observe(NSWorkspace.activeSpaceDidChangeNotification, in: workspace) { $0.resetPosition(keepingReader: true) }
        observe(NSWorkspace.screensDidSleepNotification, in: workspace) { $0.setAvailable(\.screensAwake, false) }
        observe(NSWorkspace.screensDidWakeNotification, in: workspace) { $0.setAvailable(\.screensAwake, true) }
        observe(NSWorkspace.willSleepNotification, in: workspace) { $0.setAvailable(\.systemAwake, false) }
        observe(NSWorkspace.didWakeNotification, in: workspace) { $0.setAvailable(\.systemAwake, true) }
        observe(NSWorkspace.sessionDidResignActiveNotification, in: workspace) { $0.setAvailable(\.sessionActive, false) }
        observe(NSWorkspace.sessionDidBecomeActiveNotification, in: workspace) { $0.setAvailable(\.sessionActive, true) }
        observe(NSWorkspace.accessibilityDisplayOptionsDidChangeNotification, in: workspace) {
            $0.dropView.updateAccessibilityAppearance()
            $0.shelfView.updateAccessibilityAppearance()
        }
        updateHoverSampling()
    }

    func refresh() {
        let nextGeometry = NotchDropGeometry.current()
        if prompterReading && !canKeepReadingPrompter(on: nextGeometry) { hideShelf() }
        geometry = nextGeometry
        hoverPlacement = .current()
        updateDropTheme()
        updateHoverSampling()
        guard available, geometry != nil else {
            cancelInteraction()
            return
        }
        if shelfPanel.isVisible, let geometry {
            let surface = systemSurface(geometry, recheck: true)
            if shelfMustYield(geometry, proposedFrame: proposedShelfFrame(geometry, page: shelfPage, showsFeedback: feedback != nil, surface: surface), surface: surface) {
                hideShelfPreservingFeedback()
            } else { updateShelf(surface: surface) }
        }
        if !dropEnabled {
            finishPress(allowDrop: false)
        } else if pressDragChangeCount != nil {
            samplePress()
        }
    }

    var isShelfVisible: Bool { shelfPanel.isVisible && !isShelfClosing }
    var isKeyboardSession: Bool { keyboardSession && (shelfPanel.isVisible || cameraPopoverAnchor != nil) }
    var isUsagePageVisible: Bool { isShelfVisible && shelfPage == .codex }
    var isNativeToolActive: Bool { nativeToolSession != nil }

    func dismissForSettings() {
        ignoreTriggerUntilExit = true
        hideShelf()
    }

    func beginNativeTool(previousApplication: NSRunningApplication? = nil) -> Bool {
        guard !isNativeToolActive else { return false }
        let foreground = NSWorkspace.shared.frontmostApplication
        let prior = foreground?.processIdentifier == NSRunningApplication.current.processIdentifier
            ? (applicationBeforeKeyboardShelf ?? previousApplication) : foreground
        nativeToolSession = NativeToolSession(returnsToShelf: isKeyboardSession, previousApplication: prior,
                                              focusedControl: focusBeforePopover ?? shelfPanel.firstResponder as? NSView)
        ignoreTriggerUntilExit = true
        finishPress(allowDrop: false)
        hideShelf()
        return true
    }

    func endNativeTool(closingWindow: NSWindow? = nil) {
        guard let session = nativeToolSession else { return }
        nativeToolSession = nil
        guard session.mayRestoreFocus, available, canRestoreFocus(closingWindow: closingWindow) else { return }
        if session.returnsToShelf, presentShelf(recheckSystemPriority: true) {
            keyboardSession = true
            applicationBeforeKeyboardShelf = session.previousApplication
            shelfPanel.makeKeyAndOrderFront(nil)
            restoreShelfResponder(session.focusedControl)
        } else {
            restoreApplicationAfterKeyboardShelf(session.previousApplication, closingWindow: closingWindow)
        }
    }

    func showShelf(page: NotchShelfPage? = nil) {
        guard !isNativeToolActive, available, geometry != nil else { return }
        if cameraPopoverAnchor != nil { dismissShelfPopover() }
        let previousFeedback = feedback
        feedback = nil
        let firstOpening = !shelfPanel.isVisible
        guard presentShelf(page: page, recheckSystemPriority: true) else {
            feedback = previousFeedback
            return
        }
        if let page { UserDefaults.standard.set(page.rawValue, forKey: Self.pageKey) }
        shelfHoldTask?.cancel()
        shelfHoldTask = nil
        if let frontmost = NSWorkspace.shared.frontmostApplication,
           frontmost.processIdentifier != NSRunningApplication.current.processIdentifier {
            applicationBeforeKeyboardShelf = frontmost
        }
        keyboardSession = true
        if firstOpening { awaitingKeyboardHaptic = true }
        NSApp.activate()
        focusKeyboardShelf()
        if isUsagePageVisible { onShelfPresented() }
    }

    private func focusKeyboardShelf() {
        guard keyboardSession, isShelfVisible, shelfPopover == nil else { return }
        shelfPanel.makeKeyAndOrderFront(nil)
        shelfView.focusFirstControl()
        if awaitingKeyboardHaptic && NSApp.isActive {
            awaitingKeyboardHaptic = false
            ShelfHapticFeedback.opening.play(using: performHaptic)
        }
    }

    private func dismissFromKeyboard() {
        let previous = applicationBeforeKeyboardShelf
        ignoreTriggerUntilExit = true
        hideShelf(animated: true)
        // Hover may reverse the visual close, but keyboard ownership ends here.
        restoreApplicationAfterKeyboardShelf(previous)
    }

    func showFeedback(_ message: String, page: NotchShelfPage? = nil) {
        deferredFeedback = (message, page)
        presentDeferredFeedback()
    }

    func showPopover(_ popover: NSPopover, closeToCamera: Bool = false) -> Bool {
        guard available, let geometry, isShelfVisible else { return false }
        let surface = systemSurface(geometry, recheck: true)
        guard !shelfMustYield(geometry, surface: surface) else { return false }
        if closeToCamera && (surface != .clear || !geometry.cameraPopoverFits(popover.contentSize)) { return false }
        dismissShelfPopover()
        shelfPopover = popover
        focusBeforePopover = keyboardSession ? shelfPanel.firstResponder as? NSView : nil
        popoverCloseObservation = NotificationCenter.default.addObserver(
            forName: NSPopover.didCloseNotification, object: popover, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.shelfPopoverDidClose()
            }
        }
        if closeToCamera {
            let anchorView = NSView()
            let anchor = NotchPanel(content: anchorView, level: .floating)
            anchor.ignoresMouseEvents = true
            anchor.acceptsMouseMovedEvents = false
            anchor.setFrame(geometry.cameraPopoverAnchorFrame, display: false)
            cameraPopoverAnchor = anchor
            anchor.orderFrontRegardless()
            popover.show(relativeTo: anchorView.bounds, of: anchorView, preferredEdge: .minY)
            if popover.isShown {
                shelfView.setExpanded(false, animated: false)
                shelfPanel.orderOut(nil)
            }
        } else {
            popover.show(relativeTo: shelfView.popoverAnchor, of: shelfView, preferredEdge: .minY)
        }
        if !popover.isShown { clearShelfPopover() }
        return popover.isShown
    }

    func setPrompterReading(_ reading: Bool, for popover: NSPopover) {
        guard shelfPopover === popover, reading != prompterReading else { return }
        prompterReading = reading
        let window = popover.contentViewController?.view.window
        if reading {
            keyboardSession = false
            focusBeforePopover = nil
            applicationBeforeKeyboardShelf = nil
            if let window {
                prompterEditingWindowBehavior = window.collectionBehavior
                var behavior = window.collectionBehavior
                behavior.subtract([.moveToActiveSpace, .fullScreenPrimary, .fullScreenNone])
                behavior.formUnion([.canJoinAllSpaces, .fullScreenAuxiliary])
                window.collectionBehavior = behavior
            }
        } else if let behavior = prompterEditingWindowBehavior {
            window?.collectionBehavior = behavior
            prompterEditingWindowBehavior = nil
        }
    }

    private func shelfPopoverDidClose() {
        let previous = focusBeforePopover
        let wasNearCamera = cameraPopoverAnchor != nil
        let closingWindow = shelfPopover?.contentViewController?.view.window
        clearShelfPopover()
        guard available, let geometry, !shelfMustYield(geometry) else {
            hideShelfPreservingFeedback()
            return
        }
        if keyboardSession && !canRestoreFocus(closingWindow: closingWindow) {
            keyboardSession = false
            applicationBeforeKeyboardShelf = nil
        }
        let restoreKeyboard = keyboardSession && !leftButtonDown
        if wasNearCamera {
            if restoreKeyboard || (!leftButtonDown && keepsShelfOpen(at: NSEvent.mouseLocation, geometry: geometry)) {
                if !presentShelf() { hideShelfPreservingFeedback() }
            } else {
                hideShelf()
            }
        } else {
            updateShelf()
        }
        if restoreKeyboard && isShelfVisible {
            shelfPanel.makeKey()
            restoreShelfResponder(previous)
        }
        sampleHover()
    }

    private func restoreShelfResponder(_ previous: NSView?) {
        if let previous, previous.window === shelfPanel, !previous.isHiddenOrHasHiddenAncestor {
            shelfPanel.makeFirstResponder(previous)
        } else {
            shelfView.focusFirstControl()
        }
    }

    private func handle(_ event: NSEvent) {
        guard available, geometry != nil else { return }
        switch event.type {
        case .leftMouseDown:
            if isShelfVisible && shelfPopover == nil && !shelfPanel.frame.contains(NSEvent.mouseLocation) {
                keyboardSession = false
                shelfHoldTask?.cancel()
                shelfHoldTask = nil
                hideShelf(animated: true)
            }
            guard dropEnabled else { return }
            finishPress(allowDrop: false)
            let baseline = dragPasteboard.changeCount
            idleDragChangeCount = baseline
            beginPress(baseline: baseline)
        case .leftMouseDragged:
            guard dropEnabled, leftButtonDown else { return }
            if pressDragChangeCount == nil { beginPress(baseline: idleDragChangeCount) }
            samplePress()
        case .leftMouseUp:
            if pressDragChangeCount != nil || dragHideTask != nil {
                if dropPanel.isVisible { dropView.configure(stores: event.modifierFlags.contains(.option)) }
                finishPress(allowDrop: true)
            }
        case .mouseMoved:
            sampleHover()
        case .systemDefined:
            guard Self.isMediaIndicatorKey(event) else { return }
            reserveIndicatorClearance()
        default:
            break
        }
    }

    private func reserveIndicatorClearance() {
        guard available, geometry != nil else { return }
        transientIndicatorUntil = ProcessInfo.processInfo.systemUptime + 1.4
        systemPriority = ShelfSystemPriority()
        sampleHover()
    }

    private static func isMediaIndicatorKey(_ event: NSEvent) -> Bool {
        guard Int32(event.subtype.rawValue) == NX_SUBTYPE_AUX_CONTROL_BUTTONS else { return false }
        let phase = Int32((event.data1 >> 8) & 0xFF)
        guard phase == NX_KEYDOWN || phase == NX_KEYUP else { return false }
        if let cgEvent = event.cgEvent {
            let pid = cgEvent.getIntegerValueField(.eventSourceUnixProcessID)
            if pid != 0 {
                guard let pid = pid_t(exactly: pid), let source = NSRunningApplication(processIdentifier: pid),
                      source.executableURL?.path.hasPrefix("/System/Library/") == true else { return false }
            }
        }
        let key = Int32((event.data1 >> 16) & 0xFFFF)
        switch key {
        case NX_KEYTYPE_SOUND_UP, NX_KEYTYPE_SOUND_DOWN, NX_KEYTYPE_MUTE, NX_KEYTYPE_BRIGHTNESS_UP, NX_KEYTYPE_BRIGHTNESS_DOWN:
            return true
        default:
            return false
        }
    }

    private func updateHoverSampling() {
        guard started, available, geometry != nil else {
            hoverTimer?.invalidate()
            hoverTimer = nil
            return
        }
        guard hoverTimer == nil else { return }
        // System chrome may not deliver mouse-moved events to the monitor.
        let timer = Timer(timeInterval: 1.0 / 30, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.sampleHover() }
        }
        timer.tolerance = 0.008
        RunLoop.main.add(timer, forMode: .common)
        hoverTimer = timer
    }

    private func sampleHover() {
        guard !isNativeToolActive, available, let geometry else { return }
        let mouse = NSEvent.mouseLocation
        let visible = shelfPanel.isVisible || shelfPopover != nil
        let canApproach = hoverPlacement != .manual && geometry.mayShiftHover(to: mouse)
        let surface = visible || canApproach ? systemSurface(geometry, tracking: visible) : .clear
        if visible {
            if shelfMustYield(geometry, surface: surface) {
                hideShelfPreservingFeedback()
                return
            }
            if shelfPanel.isVisible { positionShelf(geometry, surface: surface) }
        }
        if shelfPopover != nil {
            return
        }
        guard !leftButtonDown, pressDragChangeCount == nil, dragHideTask == nil else { return }
        presentDeferredFeedback()
        let inTrigger = geometry.allowsHover(at: mouse, placement: hoverPlacement,
                                             shelfTop: shelfTop(geometry, surface: surface),
                                             continuing: shelfPanel.isVisible)
        if !inTrigger {
            hoverStarted = nil
            if ignoreTriggerUntilExit && !keepsShelfOpen(at: mouse, geometry: geometry) { ignoreTriggerUntilExit = false }
        }
        guard shelfPanel.isVisible || (inTrigger && !ignoreTriggerUntilExit) else { return }
        if surface == .priority {
            hoverStarted = nil
            return
        }
        if shelfView.tracksToolMenu { outsideSince = nil; return }
        let now = ProcessInfo.processInfo.systemUptime
        let location = shelfView.convert(shelfPanel.convertPoint(fromScreen: mouse), from: nil)
        if !shelfPanel.isVisible {
            if hoverStarted == nil { hoverStarted = now }
            if now - (hoverStarted ?? now) >= 0.08 { presentShelf(recheckSystemPriority: true, hapticOnOpening: true) }
        } else if isShelfClosing {
            if !ignoreTriggerUntilExit && (inTrigger || shelfView.containsPresentedPoint(location)) {
                presentShelf(recheckSystemPriority: true)
            }
        } else if keyboardSession {
            outsideSince = nil
        } else if shelfHoldTask == nil {
            let crossingOldPage = previousPageRegion.map { now < $0.expires && $0.frame.contains(mouse) } ?? false
            if inTrigger || crossingOldPage || shelfView.containsPresentedPoint(location) || keepsShelfOpen(at: mouse, geometry: geometry) {
                outsideSince = nil
            } else {
                if outsideSince == nil { outsideSince = now }
                let shelf = geometry.shelfFrame(showsFeedback: feedback != nil, size: shelfView.bodySize, top: shelfPanel.frame.maxY)
                let grace = shelf.insetBy(dx: -54, dy: -48).contains(mouse) ? 0.32 : 0.15
                if now - (outsideSince ?? now) >= grace { hideShelf(animated: true) }
            }
        }
    }

    private var pickerFrames: [NSRect] {
        guard shareInProgress() else { return [] }
        return NSApp.windows.filter { $0.isVisible && $0.title == "AirDrop" }.map(\.frame)
    }

    private func shelfMustYield(_ geometry: NotchDropGeometry, proposedFrame: NSRect? = nil,
                                surface: ShelfSystemSurface? = nil, recheck: Bool = false) -> Bool {
        let surface = surface ?? systemSurface(geometry, recheck: recheck)
        if surface == .priority { return true }
        let top = shelfTop(geometry, surface: surface)
        if cameraPopoverAnchor != nil && top < geometry.shelfTop { return true }
        let visibleShelf = cameraPopoverAnchor == nil && isShelfVisible
            ? geometry.shelfFrame(showsFeedback: feedback != nil, size: shelfView.bodySize, top: shelfPanel.frame.maxY) : nil
        let destination = proposedFrame ?? visibleShelf.map { $0.offsetBy(dx: 0, dy: top - $0.maxY) }
        if let destination, !geometry.fitsShelf(destination) { return true }
        let toolWindow = shelfPopover?.contentViewController?.view.window
        let visibleTool = toolWindow?.isVisible == true ? toolWindow?.frame : nil
        let movingShelf = destination.map { target in visibleShelf?.union(target) ?? target }
        let occupied = [movingShelf, visibleTool].compactMap { $0 }
        return pickerFrames.contains { picker in
            occupied.contains { picker.intersects($0) }
        }
    }

    private func proposedShelfFrame(_ geometry: NotchDropGeometry, page: NotchShelfPage, showsFeedback: Bool,
                                    surface: ShelfSystemSurface) -> NSRect {
        geometry.shelfFrame(showsFeedback: showsFeedback, size: NotchShelfView.bodySize(for: shelfState(), page: page),
                            top: shelfTop(geometry, surface: surface))
    }

    private func systemSurface(_ geometry: NotchDropGeometry, recheck: Bool = false, tracking: Bool = false) -> ShelfSystemSurface {
        let now = ProcessInfo.processInfo.systemUptime
        let surface = systemPriority.current(at: now, recheck: recheck, tracking: tracking, scan: geometry.systemSurface)
        // Some macOS releases expose the HUD only as compositor content.
        if surface == .clear && now < transientIndicatorUntil { return .transient(shelfTop: geometry.shelfTop - 72) }
        return surface
    }

    private func shelfTop(_ geometry: NotchDropGeometry, surface: ShelfSystemSurface) -> CGFloat {
        if case .transient(let top) = surface { return top }
        return geometry.shelfTop
    }

    private func positionShelf(_ geometry: NotchDropGeometry, surface: ShelfSystemSurface) {
        let target = shelfTop(geometry, surface: surface)
        let current = shelfPanel.frame.maxY
        let now = ProcessInfo.processInfo.systemUptime
        let elapsed = now - (shelfPositionSample ?? now)
        shelfPositionSample = now
        // Clearance increases immediately. Ease back when the system surface
        // shrinks, using the current frame so another HUD can interrupt it.
        let top: CGFloat
        if shelfPanel.isVisible, target - current > 1, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            let progress = min(0.5, elapsed / 0.085)
            top = current + max(1, (target - current) * progress)
        } else {
            top = target
        }
        let frame = geometry.shelfFrame(showsFeedback: false, size: NotchShelfView.panelSize, top: top)
        if shelfPanel.frame != frame { shelfPanel.setFrame(frame, display: true) }
    }

    private func canCommitDrop(at point: NSPoint) -> Bool {
        guard available, dropEnabled, dropPanel.isVisible, let geometry else { return false }
        return !pickerFrames.contains { $0.contains(point) } && systemSurface(geometry, recheck: true) == .clear
    }

    private func keepsShelfOpen(at point: NSPoint, geometry: NotchDropGeometry) -> Bool {
        geometry.keepsShelfOpen(at: point, size: shelfView.bodySize, showsFeedback: feedback != nil,
                                top: shelfPanel.isVisible ? shelfPanel.frame.maxY : nil)
    }

    private func beginPress(baseline: Int) {
        notifiedDragApproach = false
        pressDragChangeCount = baseline
        let timer = Timer(timeInterval: 1.0 / 30, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.samplePress() }
        }
        timer.tolerance = 0.005
        RunLoop.main.add(timer, forMode: .common)
        pressTimer = timer
    }

    private func samplePress() {
        guard let baseline = pressDragChangeCount else { return }
        guard !isNativeToolActive, available, dropEnabled, let geometry else {
            finishPress(allowDrop: false)
            return
        }
        guard leftButtonDown else {
            finishPress(allowDrop: true)
            return
        }
        guard dragPasteboard.changeCount != baseline,
              dragPasteboard.availableType(from: [.fileURL]) != nil else {
            hideDropPanel()
            return
        }
        if systemSurface(geometry) != .clear {
            hideDropPanel()
            return
        }
        let mouse = NSEvent.mouseLocation
        let nearNotch = geometry.approachFrame.contains(mouse)
        if prompterReading {
            guard nearNotch else {
                hideDropPanel()
                return
            }
        } else if shelfPanel.isVisible || shelfPopover != nil { hideShelfPreservingFeedback() }
        if !dropPanel.isVisible { updateDropTheme() }
        dropView.setGuideWidth(geometry.topGuideWidth)
        dropView.configure(stores: NSEvent.modifierFlags.contains(.option))
        dropView.updateFileSummary(from: dragPasteboard)
        if dropPanel.frame != geometry.dropFrame {
            dropPanel.setFrame(geometry.dropFrame, display: true)
            dropView.layoutSubtreeIfNeeded()
        }
        let pickers = pickerFrames.filter { $0.intersects(geometry.dropFrame) }
        dropView.setPickerOcclusions(pickers)
        dropPanel.ignoresMouseEvents = pickers.contains { $0.contains(mouse) }
        dropView.setDestinationActive(true)
        let showsGuide = nearNotch && (!prompterReading || geometry.dropFrame.contains(mouse))
        dropView.setGuideVisible(showsGuide)
        // Keep the registered destination ordered throughout the file drag.
        // Approaching or leaving the notch changes only the contents.
        if !dropPanel.isVisible {
            dropPanel.orderFrontRegardless()
        }
        if dropPanel.isVisible && dropView.guideVisible && !notifiedDragApproach && !dropPanel.ignoresMouseEvents {
            notifiedDragApproach = true
            ShelfHapticFeedback.dragTarget.play(using: performHaptic)
        }
    }

    private func updateDropTheme() {
        let theme = NotchShelfTheme.current()
        dropView.applyTheme(prefersDark: theme == .system ? nil : theme != .light, islandBlack: theme == .island)
    }

    private func finishPress(allowDrop: Bool) {
        pressDragChangeCount = nil
        pressTimer?.invalidate()
        pressTimer = nil
        idleDragChangeCount = dragPasteboard.changeCount
        dragHideTask?.cancel()
        // AppKit may deliver the destination callback after the mouse-up monitor.
        if allowDrop, dropPanel.isVisible {
            dragHideTask = Task { [weak self] in
                do { try await Task.sleep(for: .milliseconds(120)) } catch { return }
                self?.hideDropPanel()
            }
        } else {
            hideDropPanel()
        }
    }

    private func hideDropPanel() {
        dragHideTask?.cancel()
        dragHideTask = nil
        if dropPanel.isVisible { dropPanel.orderOut(nil) }
        dropPanel.ignoresMouseEvents = false
        dropView.setPickerOcclusions([])
        dropView.setDestinationActive(false)
        dropView.resetHighlight()
    }

    private func deliver(_ urls: [URL], from window: NSWindow, store: Bool) -> Bool {
        guard available, dropEnabled, dropPanel.isVisible else { return false }
        // Clear the destination before handing off so a second callback cannot resubmit.
        finishPress(allowDrop: false)
        if prompterReading { hideShelfPreservingFeedback() }
        let error = store ? onStore(urls) : onDrop(urls, window)
        if let error {
            showFeedback(error)
            return false
        }
        if store { showFeedback(DCText("보관함에 담았습니다."), page: .tray) }
        return true
    }

    private func presentDeferredFeedback() {
        guard let pending = deferredFeedback, let geometry, shelfPopover == nil,
              !leftButtonDown, pressDragChangeCount == nil, dragHideTask == nil,
              presentShelf(page: pending.page, newFeedback: pending.message) else { return }
        deferredFeedback = nil
        shelfHoldTask?.cancel()
        shelfHoldTask = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(5)) } catch { return }
            guard let self else { return }
            shelfHoldTask = nil
            let keepVisible = shelfPopover != nil || (keyboardSession && shelfPanel.isKeyWindow)
                || keepsShelfOpen(at: NSEvent.mouseLocation, geometry: geometry)
            feedback = nil
            if keepVisible {
                updateShelf()
            } else {
                hideShelf(animated: true)
            }
        }
    }

    @discardableResult
    private func presentShelf(page: NotchShelfPage? = nil, newFeedback: String? = nil,
                              recheckSystemPriority: Bool = false, hapticOnOpening: Bool = false) -> Bool {
        guard !isNativeToolActive, available, let geometry, !dropPanel.isVisible, cameraPopoverAnchor == nil else { return false }
        let page = page ?? shelfPage
        let surface = systemSurface(geometry, recheck: recheckSystemPriority)
        let frame = proposedShelfFrame(geometry, page: page, showsFeedback: newFeedback != nil || feedback != nil, surface: surface)
        guard !shelfMustYield(geometry, proposedFrame: frame, surface: surface) else { return false }
        shelfPage = page
        if let newFeedback { feedback = newFeedback }
        outsideSince = nil
        let firstOpening = !shelfPanel.isVisible
        let reopening = isShelfClosing
        isShelfClosing = false
        updateShelf(animated: !firstOpening, surface: surface)
        if firstOpening {
            shelfView.setExpanded(false, animated: false)
            shelfPanel.orderFrontRegardless()
        }
        if firstOpening || reopening {
            shelfView.setExpanded(true, animated: true)
            if firstOpening && hapticOnOpening && shelfPanel.isVisible {
                ShelfHapticFeedback.opening.play(using: performHaptic)
            }
            onShelfPresented()
        }
        return true
    }

    private func hideShelfPreservingFeedback() {
        if let feedback, deferredFeedback == nil { deferredFeedback = (feedback, shelfPage) }
        hideShelf()
    }

    private func updateShelf(animated: Bool = true, surface: ShelfSystemSurface? = nil) {
        guard let geometry else { return }
        let state = shelfState()
        shelfPage = state.visiblePage(shelfPage)
        positionShelf(geometry, surface: surface ?? systemSurface(geometry))
        shelfView.update(state: state, page: shelfPage, feedback: feedback, animated: animated)
    }

    private func hideShelf(animated: Bool = false) {
        previousPageRegion = nil
        if animated, isShelfClosing { return }
        dismissShelfPopover()
        keyboardSession = false
        awaitingKeyboardHaptic = false
        applicationBeforeKeyboardShelf = nil
        hoverStarted = nil
        outsideSince = nil
        shelfHoldTask?.cancel()
        shelfHoldTask = nil
        feedback = nil
        guard shelfPanel.isVisible else { return }
        isShelfClosing = true
        shelfView.setExpanded(false, animated: animated) { [weak self] in
            guard let self else { return }
            shelfPanel.orderOut(nil)
            isShelfClosing = false
        }
    }

    private func canRestoreFocus(closingWindow: NSWindow? = nil) -> Bool {
        let keyWindow = NSApp.keyWindow
        return NSApp.isActive && (keyWindow == nil || keyWindow === shelfPanel || keyWindow === closingWindow)
            && NSWorkspace.shared.frontmostApplication?.processIdentifier == NSRunningApplication.current.processIdentifier
    }

    private func restoreApplicationAfterKeyboardShelf(_ previous: NSRunningApplication?, closingWindow: NSWindow? = nil) {
        guard let previous, !previous.isTerminated, canRestoreFocus(closingWindow: closingWindow) else { return }
        previous.activate()
    }

    private func clearShelfPopover() {
        if let popoverCloseObservation { NotificationCenter.default.removeObserver(popoverCloseObservation) }
        popoverCloseObservation = nil
        if let shelfPopover { setPrompterReading(false, for: shelfPopover) }
        shelfPopover = nil
        focusBeforePopover = nil
        cameraPopoverAnchor?.orderOut(nil)
        cameraPopoverAnchor = nil
    }

    private func dismissShelfPopover() {
        let popover = shelfPopover
        clearShelfPopover()
        popover?.close()
    }

    private func selectShelfPage(_ page: NotchShelfPage) {
        guard shelfPage != page, let geometry else { return }
        let surface = systemSurface(geometry)
        if shelfMustYield(geometry, proposedFrame: proposedShelfFrame(geometry, page: page, showsFeedback: feedback != nil, surface: surface), surface: surface) {
            hideShelfPreservingFeedback()
            return
        }
        previousPageRegion = (geometry.shelfFrame(showsFeedback: false, size: shelfView.bodySize, top: shelfPanel.frame.maxY),
                              ProcessInfo.processInfo.systemUptime + 0.45)
        outsideSince = nil
        shelfPage = page
        UserDefaults.standard.set(page.rawValue, forKey: Self.pageKey)
        updateShelf(surface: surface)
        if isUsagePageVisible { onShelfPresented() }
    }

    private func performShelfAction(_ action: NotchShelfAction) {
        switch action {
        case .openSettings, .openClock, .openShortcuts, .openMusic:
            ignoreTriggerUntilExit = true
            hideShelf()
        case .sampleColor, .chooseFiles, .openTray, .storeClipboardFiles, .copyLastColor, .openQuickNote, .openCalendar, .openReminders,
             .openChecklist, .openPrompter, .openMirror, .openAntigravity, .openClaude, .openCodex, .openUsageDetails, .convertUnits:
            break
        }
        onShelfAction(action)
    }

    private func observe(
        _ name: Notification.Name, in center: NotificationCenter,
        _ handler: @escaping @MainActor (NotchDropController) -> Void
    ) {
        let token = center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                if let self { handler(self) }
            }
        }
        observations.append((center, token))
    }

    private func resetPosition(keepingReader: Bool = false) {
        let nextGeometry = NotchDropGeometry.current()
        nativeToolSession?.mayRestoreFocus = false
        systemPriority = ShelfSystemPriority()
        shelfPositionSample = nil
        transientIndicatorUntil = 0
        ignoreTriggerUntilExit = false
        if keepingReader && canKeepReadingPrompter(on: nextGeometry) {
            finishPress(allowDrop: false)
        } else {
            cancelInteraction()
        }
        geometry = nextGeometry
        updateHoverSampling()
    }

    private func canKeepReadingPrompter(on next: NotchDropGeometry?) -> Bool {
        guard prompterReading, available, let next, next.displayID == geometry?.displayID,
              let anchor = cameraPopoverAnchor, anchor.frame == next.cameraPopoverAnchorFrame,
              let popover = shelfPopover, next.cameraPopoverFits(popover.contentSize) else { return false }
        if let window = popover.contentViewController?.view.window, window.isVisible,
           !next.containsCameraPopover(window.frame) { return false }
        return !shelfMustYield(next, recheck: true)
    }

    private func setAvailable(_ key: WritableKeyPath<ShelfSessionAvailability, Bool>, _ value: Bool) {
        availability[keyPath: key] = value
        resetPosition()
    }

    private func cancelInteraction() {
        deferredFeedback = nil
        finishPress(allowDrop: false)
        hideShelf()
    }
}

@MainActor
private final class ShelfAudioIndicatorObservation {
    private struct Listener {
        let object: AudioObjectID
        let address: AudioObjectPropertyAddress
        let block: AudioObjectPropertyListenerBlock

        func stop() {
            var property = address
            AudioObjectRemovePropertyListenerBlock(object, &property, .main, block)
        }
    }

    private let changed: @MainActor () -> Void
    private var outputListener: Listener?
    private var volumeListeners: [Listener] = []
    private var observedDevice: AudioDeviceID = kAudioObjectUnknown

    init(changed: @escaping @MainActor () -> Void) { self.changed = changed }

    func start() {
        outputListener = listen(AudioObjectID(kAudioObjectSystemObject), kAudioHardwarePropertyDefaultOutputDevice) { [weak self] in
            self?.updateOutput()
        }
        updateOutput()
    }

    func stop() {
        outputListener?.stop()
        outputListener = nil
        clearVolumeListeners()
    }

    private func clearVolumeListeners() {
        observedDevice = kAudioObjectUnknown
        volumeListeners.forEach { $0.stop() }
        volumeListeners.removeAll()
    }

    private func updateOutput() {
        let system = AudioObjectID(kAudioObjectSystemObject)
        let device = value(of: system, kAudioHardwarePropertyDefaultOutputDevice) ?? kAudioObjectUnknown
        guard device != observedDevice else { return }
        clearVolumeListeners()
        guard device != kAudioObjectUnknown, value(of: device, kAudioDevicePropertyTransportType) == kAudioDeviceTransportTypeBuiltIn else { return }
        observedDevice = device
        for selector in [kAudioDevicePropertyVolumeScalar, kAudioDevicePropertyMute] {
            let changed: @MainActor () -> Void = { [weak self] in
                guard let self, observedDevice == device else { return }
                self.changed()
            }
            if let main = listen(device, selector, scope: kAudioDevicePropertyScopeOutput, changed: changed) {
                volumeListeners.append(main)
            } else {
                for channel: AudioObjectPropertyElement in [1, 2] {
                    if let listener = listen(device, selector, scope: kAudioDevicePropertyScopeOutput, element: channel, changed: changed) {
                        volumeListeners.append(listener)
                    }
                }
            }
        }
    }

    private func listen(_ object: AudioObjectID, _ selector: AudioObjectPropertySelector,
                        scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal,
                        element: AudioObjectPropertyElement = kAudioObjectPropertyElementMain,
                        changed: @escaping @MainActor () -> Void) -> Listener? {
        var address = AudioObjectPropertyAddress(mSelector: selector, mScope: scope, mElement: element)
        guard AudioObjectHasProperty(object, &address) else { return nil }
        let block: AudioObjectPropertyListenerBlock = { _, _ in
            MainActor.assumeIsolated { changed() }
        }
        guard AudioObjectAddPropertyListenerBlock(object, &address, .main, block) == noErr else { return nil }
        return Listener(object: object, address: address, block: block)
    }

    private func value(of object: AudioObjectID, _ selector: AudioObjectPropertySelector) -> UInt32? {
        var address = AudioObjectPropertyAddress(mSelector: selector, mScope: kAudioObjectPropertyScopeGlobal,
                                                 mElement: kAudioObjectPropertyElementMain)
        var value: UInt32 = 0
        var size = UInt32(MemoryLayout.size(ofValue: value))
        guard AudioObjectGetPropertyData(object, &address, 0, nil, &size, &value) == noErr else { return nil }
        return value
    }
}
