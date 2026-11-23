import AppKit

@MainActor
final class NotchDropController {
    static let enabledDefaultsKey = "notchDropEnabled"

    private let onDrop: ([URL], NSWindow) -> String?
    private let onStore: ([URL]) -> String?
    private let onTray: () -> Void
    private let onTimer: () -> Void
    private let onSettings: () -> Void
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
    private var shelfDismissTask: Task<Void, Never>?
    private var clockTimer: Timer?
    private var timerEnd: Date?
    private var feedback: String?

    private lazy var shelfView = NotchShelfView(
        onTray: { [weak self] in self?.openShelfAction { $0.onTray() } },
        onTimer: { [weak self] in self?.onTimer() },
        onSettings: { [weak self] in self?.openShelfAction { $0.onSettings() } }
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
        onTray: @escaping () -> Void,
        onTimer: @escaping () -> Void,
        onSettings: @escaping () -> Void
    ) {
        self.onDrop = onDrop
        self.onStore = onStore
        self.onTray = onTray
        self.onTimer = onTimer
        self.onSettings = onSettings
        UserDefaults.standard.register(defaults: [Self.enabledDefaultsKey: true])
    }

    isolated deinit {
        monitors.forEach(NSEvent.removeMonitor)
        for (center, observation) in observations { center.removeObserver(observation) }
        pressTimer?.invalidate()
        hoverTimer?.invalidate()
        clockTimer?.invalidate()
        dragHideTask?.cancel()
        shelfHoldTask?.cancel()
        shelfDismissTask?.cancel()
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
            if NSWorkspace.shared.accessibilityDisplayShouldReduceMotion, $0.shelfPanel.isVisible {
                if $0.shelfDismissTask == nil {
                    $0.shelfView.setExpanded(true, animated: false)
                } else {
                    $0.hideShelf()
                }
            }
        }
        updateHoverSampling()
    }

    func refresh() {
        geometry = NotchDropGeometry.current()
        updateHoverSampling()
        guard available, geometry != nil, dropEnabled else {
            cancelInteraction()
            return
        }
        if shelfPanel.isVisible { updateShelf() }
        if pressDragChangeCount != nil { samplePress() }
    }

    func showShelf() {
        showShelfTemporarily(for: .seconds(4))
    }

    func showFeedback(_ message: String) {
        feedback = message
        showShelfTemporarily(for: .seconds(5))
    }

    func setTimerEnd(_ date: Date?) {
        timerEnd = date
        if shelfPanel.isVisible {
            updateShelf()
            updateClock()
        }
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
        guard started, available, dropEnabled, geometry != nil else {
            hoverTimer?.invalidate()
            hoverTimer = nil
            return
        }
        guard hoverTimer == nil else { return }
        // System chrome may not deliver mouse-moved events to the monitor.
        let timer = Timer(timeInterval: 0.16, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.sampleHover() }
        }
        timer.tolerance = 0.035
        RunLoop.main.add(timer, forMode: .common)
        hoverTimer = timer
    }

    private func sampleHover() {
        guard available, dropEnabled, let geometry,
              !leftButtonDown, pressDragChangeCount == nil, dragHideTask == nil else { return }
        let mouse = NSEvent.mouseLocation
        if geometry.hoverFrame.contains(mouse), !shelfPanel.isVisible || shelfDismissTask != nil {
            presentShelf()
        } else if shelfPanel.isVisible, shelfHoldTask == nil, !geometry.keepsShelfOpen(at: mouse) {
            hideShelf(animated: true)
        }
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
        if store { showFeedback("보관함에 담았습니다.") }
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
            feedback = nil
            if dropEnabled, geometry?.keepsShelfOpen(at: NSEvent.mouseLocation) == true {
                updateShelf()
            } else {
                hideShelf(animated: true)
            }
        }
    }

    private func presentShelf() {
        guard geometry != nil, !dropPanel.isVisible else { return }
        let reopening = shelfDismissTask != nil
        shelfDismissTask?.cancel()
        shelfDismissTask = nil
        updateShelf()
        if !shelfPanel.isVisible {
            shelfView.setExpanded(false, animated: false)
            shelfPanel.orderFrontRegardless()
            shelfView.setExpanded(true, animated: true)
        } else if reopening {
            shelfView.setExpanded(true, animated: true)
        }
        updateClock()
    }

    private func updateShelf() {
        guard let geometry else { return }
        shelfView.update(timerEnd: timerEnd, feedback: feedback)
        let frame = geometry.shelfFrame(showsFeedback: feedback != nil)
        if shelfPanel.frame != frame { shelfPanel.setFrame(frame, display: true) }
    }

    private func hideShelf(animated: Bool = false) {
        if animated, shelfDismissTask != nil { return }
        shelfDismissTask?.cancel()
        shelfDismissTask = nil
        if shelfPanel.isVisible {
            let duration = shelfView.setExpanded(false, animated: animated)
            if duration > 0 {
                shelfDismissTask = Task { [weak self] in
                    do { try await Task.sleep(for: .seconds(duration)) } catch { return }
                    self?.shelfPanel.orderOut(nil)
                    self?.shelfDismissTask = nil
                }
            } else {
                shelfPanel.orderOut(nil)
            }
        }
        clockTimer?.invalidate()
        clockTimer = nil
        shelfHoldTask?.cancel()
        shelfHoldTask = nil
        feedback = nil
    }

    private func updateClock() {
        guard let timerEnd, timerEnd > .now else {
            clockTimer?.invalidate()
            clockTimer = nil
            return
        }
        guard clockTimer == nil else { return }
        let timer = Timer(timeInterval: 1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tickClock() }
        }
        timer.tolerance = 0.15
        RunLoop.main.add(timer, forMode: .common)
        clockTimer = timer
    }

    private func tickClock() {
        updateShelf()
        updateClock()
    }

    private func openShelfAction(_ action: (NotchDropController) -> Void) {
        hideShelf()
        action(self)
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
