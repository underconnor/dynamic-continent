import AppKit

@MainActor
final class NotchDropController {
    static let enabledDefaultsKey = "notchDropEnabled"

    private let onDrop: ([URL], NSWindow) -> String?
    private let onStore: ([URL]) -> String?
    private let shelfState: () -> NotchShelfState
    private let onShelfAction: (NotchShelfAction) -> Void
    private let onShelfPresented: () -> Void
    private let shareInProgress: () -> Bool
    private let dragPasteboard = NSPasteboard(name: .drag)

    private var started = false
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
    private var keyboardSession = false
    private(set) var applicationBeforeKeyboardShelf: NSRunningApplication?
    private weak var focusBeforePopover: NSView?
    private var ignoreTriggerUntilExit = false
    private var systemPriority = ShelfSystemPriority()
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
        shareInProgress: @escaping () -> Bool = { false }
    ) {
        self.onDrop = onDrop
        self.onStore = onStore
        self.shelfState = shelfState
        self.onShelfAction = onShelfAction
        self.onShelfPresented = onShelfPresented
        self.shareInProgress = shareInProgress
        UserDefaults.standard.register(defaults: [Self.enabledDefaultsKey: true])
    }

    isolated deinit {
        monitors.forEach(NSEvent.removeMonitor)
        for (center, observation) in observations { center.removeObserver(observation) }
        pressTimer?.invalidate()
        hoverTimer?.invalidate()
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

        let events: NSEvent.EventTypeMask = [.mouseMoved, .leftMouseDown, .leftMouseDragged, .leftMouseUp]
        if let monitor = NSEvent.addGlobalMonitorForEvents(matching: events, handler: { [weak self] event in
            self?.handle(event)
        }) {
            monitors.append(monitor)
        }
        if let monitor = NSEvent.addLocalMonitorForEvents(matching: events, handler: { [weak self] event in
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
        updateHoverSampling()
        guard available, geometry != nil else {
            cancelInteraction()
            return
        }
        if shelfPanel.isVisible, let geometry {
            if shelfMustYield(geometry, proposedFrame: proposedShelfFrame(geometry, page: shelfPage, showsFeedback: feedback != nil)) {
                hideShelfPreservingFeedback()
            } else { updateShelf() }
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

    func showShelf(page: NotchShelfPage? = nil) {
        guard available, geometry != nil else { return }
        if cameraPopoverAnchor != nil { dismissShelfPopover() }
        let previousFeedback = feedback
        feedback = nil
        guard presentShelf(page: page) else {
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
        NSApp.activate()
        focusKeyboardShelf()
        if isUsagePageVisible { onShelfPresented() }
    }

    private func focusKeyboardShelf() {
        guard keyboardSession, isShelfVisible, shelfPopover == nil else { return }
        shelfPanel.makeKeyAndOrderFront(nil)
        shelfView.focusFirstControl()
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
        guard available, let geometry, isShelfVisible, !shelfMustYield(geometry, recheck: true) else { return false }
        if closeToCamera && !geometry.cameraPopoverFits(popover.contentSize) { return false }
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
        clearShelfPopover()
        guard available, let geometry, !shelfMustYield(geometry) else {
            hideShelfPreservingFeedback()
            return
        }
        let restoreKeyboard = keyboardSession && NSApp.isActive && !leftButtonDown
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
            if let previous, previous.window === shelfPanel, !previous.isHiddenOrHasHiddenAncestor {
                shelfPanel.makeFirstResponder(previous)
            } else { shelfView.focusFirstControl() }
        }
        sampleHover()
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
        default:
            break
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
        guard available, let geometry else { return }
        if shelfPopover != nil {
            if shelfMustYield(geometry) { hideShelfPreservingFeedback() }
            return
        }
        guard !leftButtonDown, pressDragChangeCount == nil, dragHideTask == nil else { return }
        presentDeferredFeedback()
        let mouse = NSEvent.mouseLocation
        let inTrigger = geometry.allowsHover(at: mouse, placement: hoverPlacement)
        if !inTrigger {
            hoverStarted = nil
            if ignoreTriggerUntilExit && !keepsShelfOpen(at: mouse, geometry: geometry) { ignoreTriggerUntilExit = false }
        }
        guard shelfPanel.isVisible || (inTrigger && !ignoreTriggerUntilExit) else { return }
        if shelfMustYield(geometry) {
            if shelfPanel.isVisible { hideShelfPreservingFeedback() }
            hoverStarted = nil
            return
        }
        let now = ProcessInfo.processInfo.systemUptime
        let location = shelfView.convert(shelfPanel.convertPoint(fromScreen: mouse), from: nil)
        if !shelfPanel.isVisible {
            if hoverStarted == nil { hoverStarted = now }
            if now - (hoverStarted ?? now) >= 0.08 { presentShelf(recheckSystemPriority: true) }
        } else if isShelfClosing {
            if !ignoreTriggerUntilExit && (inTrigger || shelfView.containsPresentedPoint(location)) {
                presentShelf(recheckSystemPriority: true)
            }
        } else if keyboardSession {
            outsideSince = nil
        } else if shelfHoldTask == nil {
            if inTrigger || shelfView.containsPresentedPoint(location) || keepsShelfOpen(at: mouse, geometry: geometry) {
                outsideSince = nil
            } else {
                if outsideSince == nil { outsideSince = now }
                let shelf = geometry.shelfFrame(showsFeedback: feedback != nil, size: shelfView.bodySize)
                let grace = shelf.insetBy(dx: -54, dy: -48).contains(mouse) ? 0.32 : 0.15
                if now - (outsideSince ?? now) >= grace { hideShelf(animated: true) }
            }
        }
    }

    private var pickerFrames: [NSRect] {
        guard shareInProgress() else { return [] }
        return NSApp.windows.filter { $0.isVisible && $0.title == "AirDrop" }.map(\.frame)
    }

    private func shelfMustYield(_ geometry: NotchDropGeometry, proposedFrame: NSRect? = nil, recheck: Bool = false) -> Bool {
        let visibleShelf = cameraPopoverAnchor == nil && isShelfVisible
            ? geometry.shelfFrame(showsFeedback: feedback != nil, size: shelfView.bodySize) : nil
        let toolWindow = shelfPopover?.contentViewController?.view.window
        let visibleTool = toolWindow?.isVisible == true ? toolWindow?.frame : nil
        let occupied = [proposedFrame ?? visibleShelf, visibleTool].compactMap { $0 }
        return systemTakesPriority(geometry, overlappingPicker: pickerFrames.contains { picker in
            occupied.contains { picker.intersects($0) }
        }, recheck: recheck)
    }

    private func proposedShelfFrame(_ geometry: NotchDropGeometry, page: NotchShelfPage, showsFeedback: Bool) -> NSRect {
        geometry.shelfFrame(showsFeedback: showsFeedback, size: NotchShelfView.bodySize(for: shelfState(), page: page))
    }

    private func systemTakesPriority(_ geometry: NotchDropGeometry, overlappingPicker: Bool = false, recheck: Bool = false) -> Bool {
        systemPriority.shouldYield(at: ProcessInfo.processInfo.systemUptime, overlappingPicker: overlappingPicker,
                                         committingDrop: recheck, scan: geometry.systemSurfaceIsExpanded)
    }

    private func canCommitDrop(at point: NSPoint) -> Bool {
        guard available, dropEnabled, dropPanel.isVisible, let geometry else { return false }
        return !systemTakesPriority(geometry, overlappingPicker: pickerFrames.contains { $0.contains(point) }, recheck: true)
    }

    private func keepsShelfOpen(at point: NSPoint, geometry: NotchDropGeometry) -> Bool {
        geometry.keepsShelfOpen(at: point, size: shelfView.bodySize, showsFeedback: feedback != nil)
    }

    private func beginPress(baseline: Int) {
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
        guard available, dropEnabled, let geometry else {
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
        if systemTakesPriority(geometry) {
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
        dropView.setGuideVisible(nearNotch && (!prompterReading || geometry.dropFrame.contains(mouse)))
        // Keep the registered destination ordered throughout the file drag.
        // Approaching or leaving the notch changes only the contents.
        if !dropPanel.isVisible {
            dropPanel.orderFrontRegardless()
        }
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
        if store { showFeedback("보관함에 담았습니다.", page: .tray) }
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
                              recheckSystemPriority: Bool = false) -> Bool {
        guard available, let geometry, !dropPanel.isVisible, cameraPopoverAnchor == nil else { return false }
        let page = page ?? shelfPage
        let frame = proposedShelfFrame(geometry, page: page, showsFeedback: newFeedback != nil || feedback != nil)
        guard !shelfMustYield(geometry, proposedFrame: frame, recheck: recheckSystemPriority) else { return false }
        shelfPage = page
        if let newFeedback { feedback = newFeedback }
        outsideSince = nil
        let firstOpening = !shelfPanel.isVisible
        let reopening = isShelfClosing
        isShelfClosing = false
        updateShelf(animated: !firstOpening)
        if firstOpening {
            shelfView.setExpanded(false, animated: false)
            shelfPanel.orderFrontRegardless()
        }
        if firstOpening || reopening {
            shelfView.setExpanded(true, animated: true)
            onShelfPresented()
        }
        return true
    }

    private func hideShelfPreservingFeedback() {
        if let feedback, deferredFeedback == nil { deferredFeedback = (feedback, shelfPage) }
        hideShelf()
    }

    private func updateShelf(animated: Bool = true) {
        guard let geometry else { return }
        let state = shelfState()
        shelfPage = state.visiblePage(shelfPage)
        let frame = geometry.shelfFrame(showsFeedback: false, size: NotchShelfView.panelSize)
        if shelfPanel.frame != frame { shelfPanel.setFrame(frame, display: true) }
        shelfView.update(state: state, page: shelfPage, feedback: feedback, animated: animated)
    }

    private func hideShelf(animated: Bool = false) {
        if animated, isShelfClosing { return }
        dismissShelfPopover()
        keyboardSession = false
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

    private func restoreApplicationAfterKeyboardShelf(_ previous: NSRunningApplication?) {
        let keyWindow = NSApp.keyWindow
        guard let previous, !previous.isTerminated, NSApp.isActive, keyWindow == nil || keyWindow === shelfPanel,
              NSWorkspace.shared.frontmostApplication?.processIdentifier == NSRunningApplication.current.processIdentifier else { return }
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
        if shelfMustYield(geometry, proposedFrame: proposedShelfFrame(geometry, page: page, showsFeedback: feedback != nil)) {
            hideShelfPreservingFeedback()
            return
        }
        shelfPage = page
        UserDefaults.standard.set(page.rawValue, forKey: Self.pageKey)
        updateShelf()
        if isUsagePageVisible { onShelfPresented() }
    }

    private func performShelfAction(_ action: NotchShelfAction) {
        switch action {
        case .openSettings, .openClock, .openShortcuts, .openMusic, .openClaude:
            hideShelf()
        case .openTray, .storeClipboardFiles, .openQuickNote, .openCalendar, .openReminders,
             .openChecklist, .openPrompter, .openMirror, .openAntigravity:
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
        systemPriority = ShelfSystemPriority()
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
