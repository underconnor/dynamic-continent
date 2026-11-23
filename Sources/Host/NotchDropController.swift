import AppKit

@MainActor
final class NotchDropController {
    static let enabledDefaultsKey = "notchDropEnabled"

    private let onDrop: ([URL], NSWindow) -> String?
    private let onStore: ([URL]) -> String?
    private let shelfState: () -> NotchShelfState
    private let onShelfAction: (NotchShelfAction) -> Void
    private let onShelfPresented: () -> Void
    private let dragPasteboard = NSPasteboard(name: .drag)

    private var started = false
    private var screensAsleep = false
    private var sessionInactive = false
    private var geometry: NotchDropGeometry?
    private var monitors: [Any] = []
    private var observations: [(NotificationCenter, any NSObjectProtocol)] = []
    private var idleDragChangeCount = 0
    private var pressDragChangeCount: Int?
    private var pressTimer: Timer?
    private var hoverTimer: Timer?
    private var dragHideTask: Task<Void, Never>?
    private var shelfHoldTask: Task<Void, Never>?
    private var shelfPage = NotchShelfPage.codex
    private var isShelfClosing = false
    private var shelfPopover: NSPopover?
    private var popoverCloseObservation: (any NSObjectProtocol)?
    private var feedback: String?

    private lazy var shelfView = NotchShelfView(
        onAction: { [weak self] in self?.performShelfAction($0) },
        onPage: { [weak self] in self?.selectShelfPage($0) }
    )
    private lazy var shelfPanel = NotchPanel(content: shelfView, level: .floating)
    private lazy var dropView = NotchFileDropView(
        onDrop: { [weak self] urls, window, store in self?.deliver(urls, from: window, store: store) ?? false },
        onDragFinished: { [weak self] in self?.finishPress(allowDrop: false) }
    )
    // Keep the destination above standard menu windows and below the
    // system's drag-image layer. The idle shelf remains below the menu bar.
    private lazy var dropPanel = NotchPanel(content: dropView, level: .popUpMenu)

    init(
        onDrop: @escaping ([URL], NSWindow) -> String?,
        onStore: @escaping ([URL]) -> String?,
        shelfState: @escaping () -> NotchShelfState,
        onShelfAction: @escaping (NotchShelfAction) -> Void,
        onShelfPresented: @escaping () -> Void = {}
    ) {
        self.onDrop = onDrop
        self.onStore = onStore
        self.shelfState = shelfState
        self.onShelfAction = onShelfAction
        self.onShelfPresented = onShelfPresented
        UserDefaults.standard.register(defaults: [Self.enabledDefaultsKey: true])
    }

    isolated deinit {
        monitors.forEach(NSEvent.removeMonitor)
        for (center, observation) in observations { center.removeObserver(observation) }
        pressTimer?.invalidate()
        hoverTimer?.invalidate()
        if let popoverCloseObservation { NotificationCenter.default.removeObserver(popoverCloseObservation) }
        dragHideTask?.cancel()
        shelfHoldTask?.cancel()
    }

    private var dropEnabled: Bool { UserDefaults.standard.bool(forKey: Self.enabledDefaultsKey) }
    private var available: Bool { !screensAsleep && !sessionInactive }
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

        observe(NSApplication.didChangeScreenParametersNotification, in: .default) { $0.resetPosition() }
        let workspace = NSWorkspace.shared.notificationCenter
        observe(NSWorkspace.activeSpaceDidChangeNotification, in: workspace) { $0.resetPosition() }
        observe(NSWorkspace.screensDidSleepNotification, in: workspace) { $0.setScreensAsleep(true) }
        observe(NSWorkspace.screensDidWakeNotification, in: workspace) { $0.setScreensAsleep(false) }
        observe(NSWorkspace.willSleepNotification, in: workspace) { $0.setScreensAsleep(true) }
        observe(NSWorkspace.didWakeNotification, in: workspace) { $0.setScreensAsleep(false) }
        observe(NSWorkspace.sessionDidResignActiveNotification, in: workspace) { $0.setSessionInactive(true) }
        observe(NSWorkspace.sessionDidBecomeActiveNotification, in: workspace) { $0.setSessionInactive(false) }
        observe(NSWorkspace.accessibilityDisplayOptionsDidChangeNotification, in: workspace) {
            $0.dropView.updateAccessibilityAppearance()
            $0.shelfView.updateAccessibilityAppearance()
        }
        updateHoverSampling()
    }

    func refresh() {
        geometry = NotchDropGeometry.current()
        updateHoverSampling()
        guard available, geometry != nil else {
            cancelInteraction()
            return
        }
        if shelfPanel.isVisible { updateShelf() }
        if !dropEnabled {
            finishPress(allowDrop: false)
        } else if pressDragChangeCount != nil {
            samplePress()
        }
    }

    var isShelfVisible: Bool { shelfPanel.isVisible && !isShelfClosing }

    func showShelf(page: NotchShelfPage? = nil) {
        if let page { shelfPage = page }
        showShelfTemporarily(for: .seconds(4))
    }

    func showFeedback(_ message: String, page: NotchShelfPage? = nil) {
        if let page { shelfPage = page }
        feedback = message
        showShelfTemporarily(for: .seconds(5))
    }

    func showPopover(_ popover: NSPopover) -> Bool {
        guard shelfPanel.isVisible, !isShelfClosing else { return false }
        dismissShelfPopover()
        shelfPopover = popover
        popoverCloseObservation = NotificationCenter.default.addObserver(
            forName: NSPopover.didCloseNotification, object: popover, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.clearShelfPopover()
                self?.updateShelf()
                self?.sampleHover()
            }
        }
        popover.show(relativeTo: shelfView.popoverAnchor, of: shelfView, preferredEdge: .minY)
        if !popover.isShown { clearShelfPopover() }
        return popover.isShown
    }

    private func handle(_ event: NSEvent) {
        guard available, geometry != nil else { return }
        switch event.type {
        case .leftMouseDown:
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
        guard available, let geometry, shelfPopover == nil,
              !leftButtonDown, pressDragChangeCount == nil, dragHideTask == nil else { return }
        let mouse = NSEvent.mouseLocation
        let inTrigger = geometry.hoverFrame.contains(mouse)
        let location = shelfView.convert(shelfPanel.convertPoint(fromScreen: mouse), from: nil)
        if !shelfPanel.isVisible {
            if inTrigger { presentShelf() }
        } else if isShelfClosing {
            if inTrigger || shelfView.containsPresentedPoint(location) { presentShelf() }
        } else if shelfHoldTask == nil, !shelfView.containsPresentedPoint(location),
                  !keepsShelfOpen(at: mouse, geometry: geometry) {
            hideShelf(animated: true)
        }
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
        if shelfPanel.isVisible { hideShelf() }
        dropView.setGuideWidth(geometry.topGuideWidth)
        dropView.configure(stores: NSEvent.modifierFlags.contains(.option))
        dropView.updateFileSummary(from: dragPasteboard)
        if dropPanel.frame != geometry.dropFrame {
            dropPanel.setFrame(geometry.dropFrame, display: true)
            dropView.layoutSubtreeIfNeeded()
        }
        dropView.setDestinationActive(true)
        dropView.setGuideVisible(geometry.approachFrame.contains(NSEvent.mouseLocation))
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
        dropView.setDestinationActive(false)
        dropView.resetHighlight()
    }

    private func deliver(_ urls: [URL], from window: NSWindow, store: Bool) -> Bool {
        guard available, dropEnabled, dropPanel.isVisible else { return false }
        // Clear the destination before handing off so a second callback cannot resubmit.
        finishPress(allowDrop: false)
        let error = store ? onStore(urls) : onDrop(urls, window)
        if let error {
            showFeedback(error)
            return false
        }
        if store { showFeedback("보관함에 담았습니다.", page: .tray) }
        return true
    }

    private func showShelfTemporarily(for duration: Duration) {
        guard available else { return }
        presentShelf()
        shelfHoldTask?.cancel()
        shelfHoldTask = Task { [weak self] in
            do { try await Task.sleep(for: duration) } catch { return }
            guard let self else { return }
            shelfHoldTask = nil
            let keepVisible = shelfPopover != nil || geometry.map {
                keepsShelfOpen(at: NSEvent.mouseLocation, geometry: $0)
            } == true
            feedback = nil
            if keepVisible {
                updateShelf()
            } else {
                hideShelf(animated: true)
            }
        }
    }

    private func presentShelf() {
        guard geometry != nil, !dropPanel.isVisible else { return }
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
    }

    private func updateShelf(animated: Bool = true) {
        guard let geometry else { return }
        let frame = geometry.shelfFrame(showsFeedback: false, size: NotchShelfView.panelSize)
        if shelfPanel.frame != frame { shelfPanel.setFrame(frame, display: true) }
        shelfView.update(state: shelfState(), page: shelfPage, feedback: feedback, animated: animated)
    }

    private func hideShelf(animated: Bool = false) {
        if animated, isShelfClosing { return }
        dismissShelfPopover()
        shelfHoldTask?.cancel()
        shelfHoldTask = nil
        feedback = nil
        guard shelfPanel.isVisible else { return }
        isShelfClosing = true
        shelfView.setExpanded(false, animated: animated) { [weak self] in
            self?.shelfPanel.orderOut(nil)
            self?.isShelfClosing = false
        }
    }

    private func clearShelfPopover() {
        if let popoverCloseObservation { NotificationCenter.default.removeObserver(popoverCloseObservation) }
        popoverCloseObservation = nil
        shelfPopover = nil
    }

    private func dismissShelfPopover() {
        let popover = shelfPopover
        clearShelfPopover()
        popover?.close()
    }

    private func selectShelfPage(_ page: NotchShelfPage) {
        guard shelfPage != page else { return }
        shelfPage = page
        updateShelf()
    }

    private func performShelfAction(_ action: NotchShelfAction) {
        switch action {
        case .openTray, .openSettings, .openClock:
            hideShelf()
        case .connectCodex, .refreshCodex, .storeClipboardFiles, .openQuickNote:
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

    private func resetPosition() {
        cancelInteraction()
        geometry = NotchDropGeometry.current()
        updateHoverSampling()
    }

    private func setScreensAsleep(_ value: Bool) {
        screensAsleep = value
        resetPosition()
    }

    private func setSessionInactive(_ value: Bool) {
        sessionInactive = value
        resetPosition()
    }

    private func cancelInteraction() {
        finishPress(allowDrop: false)
        hideShelf()
    }
}
