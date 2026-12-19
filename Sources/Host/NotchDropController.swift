import AppKit
import CoreAudio
import IOKit.hidsystem
import QuartzCore
import SwiftUI

@MainActor
final class NotchDropController {
    static let enabledDefaultsKey = "notchDropEnabled"
    private static let inputModifiers: NSEvent.ModifierFlags = [.command, .control, .option, .shift]
    private static let islandClickTolerance: CGFloat = 5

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
        let restoresDashboardEditing: Bool
        weak var focusedControl: NSView?
        var wasPinned: Bool
        var mayRestoreFocus = true
    }
    private struct IslandPress {
        let point: NSPoint
        let foregroundPID: pid_t?
        let openState: PressOpen
    }
    private enum PressOpen {
        case waitingForPointer(at: NSPoint), pointerEntered
    }
    private struct InlineDetail {
        let view: NSView
        let title: String
        let symbol: String
        var size: NSSize
        let minimumSize: NSSize
        let focusesInput: Bool
        let onDismiss: (() -> Void)?
        weak var focusedControl: NSView?
        var reading = false
        var held = false
        var keepsWorkVisible = false
        var hadKeyboard = false
    }
    private struct InlineReturn {
        weak var focusedControl: NSView?
        let hadKeyboard: Bool
    }
    private struct InlineMotion {
        let from: NSRect
        let to: NSRect
        let started: TimeInterval
        let revealStarted: TimeInterval
        let velocity: CGSize
        let progressed: ((CGFloat) -> Void)?
        let finished: () -> Void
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
    private var islandPress: IslandPress?
    private var pressOpen: PressOpen?
    private var islandClickTask: Task<Void, Never>?
    private(set) var isShelfPinned = false {
        didSet {
            if oldValue != isShelfPinned { shelfView.setPinned(isShelfPinned) }
        }
    }
    private var keyboardSession = false
    private(set) var applicationBeforeKeyboardShelf: NSRunningApplication?
    private var ignoreTriggerUntilExit = false
    private var requiresFreshHoverAfterSystemSurface = false
    private var systemSurfaceWasBlockingHover = false
    private var systemPriority = ShelfSystemPriority()
    private var transientIndicatorUntil: TimeInterval = 0
    private var audioObservation: ShelfAudioIndicatorObservation?
    private static let pageKey = "lastNotchShelfPage"
    private var shelfPage = UserDefaults.standard.string(forKey: pageKey).flatMap(NotchShelfPage.init(rawValue:)) ?? .dashboard
    private var isShelfClosing = false
    private var lastOpeningHapticAt: TimeInterval?
    private var feedback: String?
    private var deferredFeedback: (message: String, page: NotchShelfPage?)?
    private var inlineDetails: [InlineDetail] = []
    private var inlineReturn: InlineReturn?
    private weak var mountingInlineDetail: NSView?
    private var inlineMotion: InlineMotion?
    private var inlineDisplayLink: CADisplayLink?
    private var inlineMotionCompletion: Task<Void, Never>?
    private static let inlineSpring = Spring(duration: 0.20, bounce: 0)
    private static let inlineDuration: TimeInterval = 0.24
    private var isReturningFromInline = false

    private lazy var shelfView: NotchShelfView = {
        let view = NotchShelfView(
            onAction: { [weak self] in self?.performShelfAction($0) },
            onPage: { [weak self] in self?.selectShelfPage($0) },
            onDismiss: { [weak self] in self?.dismissFromKeyboard() },
            onTogglePin: { [weak self] in self?.toggleShelfPin() }
        )
        view.onShowCatalog = { [weak self] kind in self?.showCatalog(kind) }
        view.onConfigureWorldClock = { [weak self] clock in self?.showWorldClockPicker(clock: clock) }
        return view
    }()
    private lazy var inlineView = NotchInlineDetailView { [weak self] in self?.hideInlineDetail() }
    private lazy var shelfContainer: NotchShelfPanelRoot = {
        let container = NotchShelfPanelRoot()
        container.autoresizesSubviews = true
        for view in [shelfView, inlineView] {
            view.autoresizingMask = [.width, .height]
            container.addSubview(view)
        }
        inlineView.isHidden = true
        return container
    }()
    private lazy var shelfPanel = NotchPanel(content: shelfContainer, level: .floating, acceptsKeyboard: true,
                                            onBacktab: { [weak self] in self?.inlineView.focusBackFromFirstDetailControl() == true }) { [weak self] in
        guard let self, isShelfVisible else { return false }
        handleShelfEscape()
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
        // Versions through 0.3.7 also saved the nested tool. Only the tab survives a close.
        UserDefaults.standard.removeObject(forKey: "lastNotchShelfDetail")
        UserDefaults.standard.register(defaults: [Self.enabledDefaultsKey: true])
    }

    isolated deinit {
        monitors.forEach(NSEvent.removeMonitor)
        for (center, observation) in observations { center.removeObserver(observation) }
        pressTimer?.invalidate()
        hoverTimer?.invalidate()
        islandClickTask?.cancel()
        audioObservation?.stop()
        inlineDisplayLink?.invalidate()
        inlineMotionCompletion?.cancel()
        for detail in inlineDetails.reversed() { detail.onDismiss?() }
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
        audioObservation = ShelfAudioIndicatorObservation { [weak self] in self?.handleTransientIndicator() }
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
        if AXIsProcessTrusted(), let monitor = NSEvent.addGlobalMonitorForEvents(matching: .keyDown, handler: { [weak self] event in
            self?.handleGlobalKey(event)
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
        for name in [Notification.Name.NSCalendarDayChanged, .NSSystemClockDidChange, .NSSystemTimeZoneDidChange] {
            observe(name, in: .default) {
                guard $0.isDashboardVisible else { return }
                $0.refresh()
                if $0.isDashboardVisible { $0.onShelfPresented() }
            }
        }
        observe(NSApplication.didBecomeActiveNotification, in: .default) { $0.focusKeyboardShelf() }
        observe(NSApplication.didResignActiveNotification, in: .default) {
            guard $0.keyboardSession, !$0.inlineInteractionHeld else { return }
            if $0.isShelfPinned || $0.keepsInlineWorkVisible {
                $0.keyboardSession = false
                $0.awaitingKeyboardHaptic = false
                $0.applicationBeforeKeyboardShelf = nil
            } else {
                $0.hideShelf()
            }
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
            if $0.isInlineDetailVisible || $0.isReturningFromInline {
                $0.inlineView.applyTheme($0.shelfState().theme)
                if NSWorkspace.shared.accessibilityDisplayShouldReduceMotion { $0.finishInlineMotion() }
            }
        }
        updateHoverSampling()
    }

    func refresh() {
        let nextGeometry = NotchDropGeometry.current()
        if (inlineDetails.last?.reading == true) && !canKeepReadingPrompter(on: nextGeometry) { hideShelf() }
        geometry = nextGeometry
        hoverPlacement = .current()
        updateDropTheme()
        updateHoverSampling()
        guard available, geometry != nil else {
            cancelInteraction()
            return
        }
        if shelfPanel.isVisible, let geometry {
            let wasDashboardVisible = isDashboardVisible
            let surface = systemSurface(geometry, recheck: true)
            if surface != .clear {
                dismissForSystemSurface(surface)
            } else if shelfMustYield(geometry, proposedFrame: activeShelfFrame(geometry), surface: surface) {
                hideShelfPreservingFeedback()
            } else {
                updateShelf()
                if !wasDashboardVisible && isDashboardVisible { onShelfPresented() }
            }
        }
        if !dropEnabled {
            finishPress(allowDrop: false)
        } else if pressDragChangeCount != nil {
            samplePress()
        }
    }

    var isShelfVisible: Bool { shelfPanel.isVisible && !isShelfClosing }
    var isKeyboardSession: Bool { keyboardSession && isShelfVisible }
    var isUsagePageVisible: Bool { isShelfVisible && !isInlineDetailVisible && !isReturningFromInline && shelfPage == .codex }
    var visibleInlineUsageProviders: [ShelfProvider]? { (inlineDetails.last?.view as? ShelfUsageSummary)?.providers }
    var isDashboardVisible: Bool { isShelfVisible && !isInlineDetailVisible && !isReturningFromInline && shelfPage == .dashboard }
    var isNativeToolActive: Bool { nativeToolSession != nil }
    var isInlineDetailVisible: Bool { isShelfVisible && !inlineDetails.isEmpty }
    private var inlineInteractionHeld: Bool { inlineDetails.last.map { $0.reading || $0.held } ?? false }
    private var keepsInlineWorkVisible: Bool { inlineDetails.last?.keepsWorkVisible == true }

    func isCurrentInlineDetail(_ view: NSView) -> Bool { isInlineDetailVisible && inlineDetails.last?.view === view }
    func isCurrentInlineDetail(id: NSUserInterfaceItemIdentifier) -> Bool { isInlineDetailVisible && inlineDetails.last?.view.identifier == id }

    func dismissForSettings() {
        ignoreTriggerUntilExit = true
        hideShelf()
    }

    func beginNativeTool(previousApplication: NSRunningApplication? = nil, returningToShelf: Bool = false) -> Bool {
        guard !isNativeToolActive else { return false }
        let foreground = NSWorkspace.shared.frontmostApplication
        let prior = foreground?.processIdentifier == NSRunningApplication.current.processIdentifier
            ? (applicationBeforeKeyboardShelf ?? previousApplication) : foreground
        nativeToolSession = NativeToolSession(returnsToShelf: returningToShelf || isKeyboardSession || isInlineDetailVisible,
                                              previousApplication: prior,
                                              restoresDashboardEditing: returningToShelf && shelfView.isEditingDashboardWidgets,
                                              focusedControl: inlineReturn?.focusedControl ?? focusedShelfControl,
                                              wasPinned: isShelfPinned)
        ignoreTriggerUntilExit = true
        finishPress(allowDrop: false)
        hideShelf()
        return true
    }

    func endNativeTool(closingWindow: NSWindow? = nil, restoresShelf: Bool = true) {
        guard let session = nativeToolSession else { return }
        nativeToolSession = nil
        guard session.mayRestoreFocus, available, canRestoreFocus(closingWindow: closingWindow) else { return }
        if restoresShelf, (session.returnsToShelf || session.wasPinned), presentShelf(recheckSystemPriority: true) {
            isShelfPinned = session.wasPinned
            if session.restoresDashboardEditing { shelfView.restoreDashboardEditing() }
            if session.returnsToShelf {
                keyboardSession = true
                applicationBeforeKeyboardShelf = session.previousApplication
                shelfPanel.makeKeyAndOrderFront(nil)
                restoreShelfResponder(session.focusedControl)
                return
            }
        }
        restoreApplicationAfterKeyboardShelf(session.previousApplication, closingWindow: closingWindow)
    }

    func showShelf(page: NotchShelfPage? = nil, usingOpeningPreference: Bool = true) {
        guard !isNativeToolActive, available, geometry != nil else { return }
        if page != nil { returnToShelfImmediately() }
        let previousFeedback = feedback
        feedback = nil
        let opening = !isShelfVisible
        guard presentShelf(page: page, recheckSystemPriority: true, usingOpeningPreference: usingOpeningPreference) else {
            feedback = previousFeedback
            return
        }
        if page != nil {
            UserDefaults.standard.set(shelfPage.rawValue, forKey: Self.pageKey)
        }
        shelfHoldTask?.cancel()
        shelfHoldTask = nil
        if let frontmost = NSWorkspace.shared.frontmostApplication,
           frontmost.processIdentifier != NSRunningApplication.current.processIdentifier {
            applicationBeforeKeyboardShelf = frontmost
        }
        keyboardSession = true
        if opening { awaitingKeyboardHaptic = true }
        NSApp.activate()
        focusKeyboardShelf()
    }

    private func focusKeyboardShelf() {
        guard keyboardSession, isShelfVisible, !inlineInteractionHeld, !isReturningFromInline else { return }
        shelfPanel.makeKeyAndOrderFront(nil)
        if let detail = inlineDetails.last {
            inlineView.focusDetail(prefersInput: detail.focusesInput, restoring: focusedShelfControl ?? detail.focusedControl)
        } else {
            shelfView.focusFirstControl()
        }
        if awaitingKeyboardHaptic && NSApp.isActive {
            awaitingKeyboardHaptic = false
            playOpeningHaptic()
        }
    }

    private func playOpeningHaptic() {
        let now = ProcessInfo.processInfo.systemUptime
        if let lastOpeningHapticAt, now - lastOpeningHapticAt < 0.15 { return }
        ShelfHapticFeedback.opening.play { event in
            lastOpeningHapticAt = now
            performHaptic(event)
        }
    }

    private func dismissFromKeyboard() {
        let previous = applicationBeforeKeyboardShelf
        ignoreTriggerUntilExit = true
        hideShelf(animated: true)
        // Hover may reverse the visual close, but keyboard ownership ends here.
        restoreApplicationAfterKeyboardShelf(previous)
    }

    private func handleShelfEscape() {
        if isInlineDetailVisible {
            if inlineDetails.last?.held != true { hideInlineDetail() }
        } else {
            dismissFromKeyboard()
        }
    }

    private func handleGlobalKey(_ event: NSEvent) {
        guard event.keyCode == 53, event.modifierFlags.intersection(Self.inputModifiers).isEmpty,
              isShelfVisible, isShelfPinned || pressOpen != nil, !inlineInteractionHeld else { return }
        handleShelfEscape()
    }

    // Size includes the 42-point navigation area and 12-point side and bottom insets.
    @discardableResult
    func showInlineDetail(_ view: NSView, title: String, symbol: String, size requestedSize: NSSize,
                          focusesInput: Bool = false, onDismiss: (() -> Void)? = nil, pushes: Bool = false,
                          keepsSourceHeight: Bool = true, keepsSourceWidth: Bool = true) -> Bool {
        guard isShelfVisible, available, !isNativeToolActive, !dropPanel.isVisible, let geometry else { return false }
        if isCurrentInlineDetail(view) { return true }
        guard !inlineDetails.contains(where: { $0.view === view }), view.superview == nil else { return false }
        // The idle panel reserves invisible space below the shelf. Only the visible
        // page, or its parent detail for a push, contributes a minimum reading size.
        var minimum = inlineDetails.last?.size ?? normalShelfFrame(geometry).size
        if !keepsSourceHeight { minimum.height = 0 }
        if !keepsSourceWidth { minimum.width = 0 }
        guard let size = roundedInlineDetailSize(requestedSize, minimum: minimum, geometry: geometry) else { return false }
        let frame = geometry.shelfFrame(showsFeedback: false, size: size)
        guard !shelfMustYield(geometry, proposedFrame: frame, recheck: true) else { return false }

        if inlineReturn == nil {
            inlineReturn = InlineReturn(focusedControl: focusedShelfControl, hadKeyboard: keyboardSession)
        }
        if let index = inlineDetails.indices.last { inlineDetails[index].focusedControl = focusedShelfControl }
        // A tool opened from search returns to the same results and scroll position.
        let retainsParent = pushes || (inlineDetails.last?.view as? ShelfCatalogView)?.kind == .toolFinder
        let discarded = retainsParent ? [] : inlineDetails
        if !retainsParent { inlineDetails.removeAll() }
        inlineDetails.append(InlineDetail(view: view, title: title, symbol: symbol, size: size, minimumSize: minimum,
                                          focusesInput: focusesInput, onDismiss: onDismiss))
        mountInlineDetail(inlineDetails.last!, frame: frame, geometry: geometry)
        for detail in discarded.reversed() { detail.onDismiss?() }
        return true
    }

    func hideInlineDetail() {
        guard isInlineDetailVisible, let geometry, let outgoing = inlineDetails.popLast() else { return }
        let surface = systemSurface(geometry, recheck: true)
        if surface != .clear {
            dismissForSystemSurface(surface)
        } else if let detail = inlineDetails.last {
            let frame = geometry.shelfFrame(showsFeedback: false, size: detail.size)
            if shelfMustYield(geometry, proposedFrame: frame, surface: surface) {
                hideShelfPreservingFeedback()
            } else {
                mountInlineDetail(detail, frame: frame, geometry: geometry)
                if let catalog = detail.view as? ShelfCatalogView {
                    catalog.update(entries: catalog.kind.entries(in: shelfState()))
                } else if let summary = detail.view as? ShelfUsageSummary {
                    updateUsageSummary(summary, state: shelfState())
                }
            }
        } else {
            let frame = proposedShelfFrame(geometry, page: shelfPage, showsFeedback: feedback != nil)
            if shelfMustYield(geometry, proposedFrame: frame, surface: surface) {
                hideShelfPreservingFeedback()
            } else {
                prepareInlineBack()
                moveInlinePanel(to: frame, progressed: { [weak self] progress in
                    self?.setInlineBackOpacity(min(1, progress * 1.6))
                }, finished: { [weak self] in self?.finishInlineBack() })
            }
        }
        outgoing.onDismiss?()
    }

    func setInlineReading(_ reading: Bool, for view: NSView) {
        guard isCurrentInlineDetail(view), let index = inlineDetails.indices.last,
              reading != inlineDetails[index].reading else { return }
        inlineDetails[index].reading = reading
        if reading {
            inlineDetails[index].focusedControl = focusedShelfControl
            inlineDetails[index].hadKeyboard = keyboardSession
            keyboardSession = false
            awaitingKeyboardHaptic = false
            applicationBeforeKeyboardShelf = nil
            shelfPanel.resignKey()
        } else {
            focusMountedInlineDetail(inlineDetails[index])
        }
    }

    func setInlineInteractionHeld(_ held: Bool, for view: NSView) {
        guard isCurrentInlineDetail(view), let index = inlineDetails.indices.last else { return }
        inlineDetails[index].held = held
        if !held { outsideSince = nil }
    }

    func setInlineWorkVisible(_ visible: Bool, for view: NSView) {
        guard isCurrentInlineDetail(view), let index = inlineDetails.indices.last else { return }
        inlineDetails[index].keepsWorkVisible = visible
        if !visible { outsideSince = nil }
    }

    func resizeInlineDetail(_ view: NSView, to requestedSize: NSSize) {
        guard isCurrentInlineDetail(view), let index = inlineDetails.indices.last, let geometry,
              let size = roundedInlineDetailSize(requestedSize, minimum: inlineDetails[index].minimumSize, geometry: geometry),
              inlineDetails[index].size != size else { return }
        let frame = geometry.shelfFrame(showsFeedback: false, size: size)
        guard !shelfMustYield(geometry, proposedFrame: frame, recheck: true) else { return }
        previousPageRegion = (shelfPanel.frame, ProcessInfo.processInfo.systemUptime + 0.45)
        inlineDetails[index].size = size
        inlineView.setDestinationSize(size, contentInsets: (view as? ShelfUsageSummary)?.inlineInsets)
        if mountingInlineDetail === view { return }
        let previous = inlineMotion
        moveInlinePanel(to: frame, revealStarted: previous?.revealStarted, progressed: previous?.progressed,
                        finished: previous?.finished ?? {})
    }

    private func roundedInlineDetailSize(_ requested: NSSize, minimum: NSSize, geometry: NotchDropGeometry) -> NSSize? {
        guard let allowed = geometry.inlineDetailSize(requested) else { return nil }
        let preferred = NSSize(width: max(allowed.width, minimum.width), height: max(allowed.height, minimum.height))
        guard let size = geometry.inlineDetailSize(preferred) else { return nil }
        let scale = shelfPanel.backingScaleFactor
        return NSSize(width: floor(size.width * scale) / scale, height: floor(size.height * scale) / scale)
    }

    private var focusedShelfControl: NSView? {
        if let editor = shelfPanel.firstResponder as? NSTextView, editor.isFieldEditor,
           let field = editor.delegate as? NSView { return field }
        return shelfPanel.firstResponder as? NSView
    }

    private func mountInlineDetail(_ detail: InlineDetail, frame: NSRect, geometry: NotchDropGeometry) {
        let showsInlineChrome = !inlineView.isHidden
        let startingFrame = showsInlineChrome ? shelfPanel.frame : normalShelfFrame(geometry)
        let showsOrigin = !showsInlineChrome || isReturningFromInline
        let velocity = inlineVelocity(at: CACurrentMediaTime())
        cancelInlineMotion()
        isReturningFromInline = false
        hoverStarted = nil
        outsideSince = nil
        previousPageRegion = (startingFrame, ProcessInfo.processInfo.systemUptime + 0.45)
        shelfHoldTask?.cancel()
        shelfHoldTask = nil
        feedback = nil

        shelfPanel.makeFirstResponder(nil)
        shelfView.isHidden = !showsOrigin
        shelfView.setAccessibilityHidden(true)
        setInlineBackOpacity(nil)
        if showsOrigin {
            inlineView.setSurfaceVisible(false)
            inlineView.alphaValue = 0
        }
        inlineView.applyTheme(shelfState().theme)
        inlineView.isHidden = false
        shelfContainer.activeDetailSurface = inlineView
        setShelfInteractionEnabled(true)
        mountingInlineDetail = detail.view
        inlineView.setDestinationSize(frame.size, contentInsets: (detail.view as? ShelfUsageSummary)?.inlineInsets
                                       ?? NotchInlineDetailView.defaultContentInsets)
        inlineView.display(detail.view, title: detail.title, symbol: detail.symbol)
        if !showsOrigin { inlineView.setDetailOpacity(0) }
        setShelfPanelFrame(startingFrame)
        shelfPanel.recalculateKeyViewLoop()
        if mountingInlineDetail === detail.view { mountingInlineDetail = nil }
        guard let mounted = inlineDetails.last, mounted.view === detail.view, isShelfVisible else { return }
        let destination = geometry.shelfFrame(showsFeedback: false, size: mounted.size)
        moveInlinePanel(to: destination, velocity: velocity, progressed: { [weak self] progress in
            guard let self else { return }
            if showsOrigin {
                shelfView.setInlineReturnContentOpacity(max(0, 1 - progress * 2.5))
                inlineView.setSurfaceVisible(false)
                inlineView.alphaValue = min(1, max(0, (progress - 0.12) / 0.88))
            } else {
                inlineView.setDetailOpacity(progress)
            }
        }, finished: { [weak self] in
            guard let self else { return }
            shelfView.isHidden = true
            setInlineBackOpacity(nil)
            inlineView.setDetailOpacity(1)
            NSAccessibility.post(element: inlineView, notification: .layoutChanged)
        })
        focusMountedInlineDetail(detail)
    }

    private func focusMountedInlineDetail(_ detail: InlineDetail) {
        guard !detail.reading && !detail.held else { return }
        if detail.focusesInput || detail.hadKeyboard {
            if let frontmost = NSWorkspace.shared.frontmostApplication,
               frontmost.processIdentifier != NSRunningApplication.current.processIdentifier {
                applicationBeforeKeyboardShelf = frontmost
            }
            keyboardSession = true
            NSApp.activate()
        }
        if keyboardSession {
            shelfPanel.makeKeyAndOrderFront(nil)
        } else {
            // A deliberate detail click needs Escape and Tab even on a passive shelf.
            shelfPanel.makeKey()
        }
        inlineView.focusDetail(prefersInput: detail.focusesInput, restoring: detail.focusedControl)
    }

    private func normalShelfFrame(_ geometry: NotchDropGeometry) -> NSRect {
        geometry.shelfFrame(showsFeedback: feedback != nil && shelfPage != .tools, size: shelfView.bodySize)
    }

    private func activeShelfFrame(_ geometry: NotchDropGeometry) -> NSRect {
        if let detail = inlineDetails.last {
            return geometry.shelfFrame(showsFeedback: false, size: detail.size)
        }
        return proposedShelfFrame(geometry, page: shelfPage, showsFeedback: feedback != nil)
    }

    private func prepareInlineBack() {
        shelfPanel.makeFirstResponder(nil)
        shelfContainer.activeDetailSurface = nil
        inlineView.detachDetail()
        isReturningFromInline = true
        setShelfInteractionEnabled(false)
        shelfView.setAccessibilityHidden(false)
        setInlineBackOpacity(0)
        shelfView.isHidden = false
        updateNormalShelf(state: shelfState(), animated: false)
        outsideSince = nil
        previousPageRegion = (shelfPanel.frame, ProcessInfo.processInfo.systemUptime + 0.45)
    }

    private func setInlineBackOpacity(_ progress: CGFloat?) {
        // The normal shelf draws the panel's only surface during the resize.
        shelfView.setInlineReturnContentOpacity(progress)
        inlineView.setSurfaceVisible(progress == nil)
        inlineView.alphaValue = progress.map { 1 - $0 } ?? 1
    }

    private func finishInlineBack(notify: Bool = true) {
        guard isReturningFromInline else { return }
        isReturningFromInline = false
        inlineView.isHidden = true
        setInlineBackOpacity(nil)
        setShelfInteractionEnabled(true)
        updateShelf(animated: false)
        let result = inlineReturn
        inlineReturn = nil
        let previous = applicationBeforeKeyboardShelf
        let canReturnKeyboard = canRestoreFocus()
        keyboardSession = result?.hadKeyboard == true && canReturnKeyboard
        let shelfKeepsKey = shelfPanel.isKeyWindow && (NSApp.keyWindow == nil || NSApp.keyWindow === shelfPanel)
        if keyboardSession || shelfKeepsKey {
            restoreShelfResponder(result?.focusedControl)
        }
        if !keyboardSession {
            applicationBeforeKeyboardShelf = nil
            restoreApplicationAfterKeyboardShelf(previous)
        }
        NSAccessibility.post(element: shelfView, notification: .layoutChanged)
        if notify && (isDashboardVisible || isUsagePageVisible) { onShelfPresented() }
    }

    private func returnToShelfImmediately() {
        guard isInlineDetailVisible || isReturningFromInline else { return }
        cancelInlineMotion()
        let discarded = inlineDetails
        inlineDetails.removeAll()
        prepareInlineBack()
        finishInlineBack(notify: false)
        for detail in discarded.reversed() { detail.onDismiss?() }
    }

    private func setShelfPanelFrame(_ frame: NSRect) {
        if shelfPanel.frame != frame { shelfPanel.setFrame(frame, display: true) }
        shelfContainer.layoutSubtreeIfNeeded()
    }

    private func setShelfInteractionEnabled(_ enabled: Bool) {
        shelfContainer.acceptsShelfClicks = enabled
        shelfPanel.ignoresMouseEvents = !enabled
    }

    private func inlineVelocity(at time: TimeInterval) -> CGSize {
        guard let motion = inlineMotion else { return .zero }
        let elapsed = max(0, time - motion.started)
        return CGSize(width: Self.inlineSpring.velocity(target: motion.to.width - motion.from.width,
                                                        initialVelocity: motion.velocity.width, time: elapsed),
                      height: Self.inlineSpring.velocity(target: motion.to.height - motion.from.height,
                                                         initialVelocity: motion.velocity.height, time: elapsed))
    }

    private func moveInlinePanel(to frame: NSRect, revealStarted: TimeInterval? = nil, velocity: CGSize? = nil,
                                 progressed: ((CGFloat) -> Void)? = nil,
                                 finished: @escaping () -> Void = {}) {
        let now = CACurrentMediaTime()
        let speed = velocity ?? inlineVelocity(at: now)
        cancelInlineMotion()
        let from = shelfPanel.frame
        guard (from != frame || progressed != nil), !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else {
            setShelfPanelFrame(frame)
            progressed?(1)
            finished()
            return
        }
        inlineMotion = InlineMotion(from: from, to: frame, started: now, revealStarted: revealStarted ?? now,
                                   velocity: speed, progressed: progressed, finished: finished)
        guard let screen = shelfPanel.screen ?? NSScreen.main else { finishInlineMotion(); return }
        let link = screen.displayLink(target: self, selector: #selector(inlineDisplayTick(_:)))
        link.add(to: .main, forMode: .common)
        inlineDisplayLink = link
        // AppKit can suspend display callbacks when another surface occludes this
        // nonactivating panel. Commit its final layout even if the last frame is skipped.
        inlineMotionCompletion = Task { [weak self] in
            try? await Task.sleep(for: .seconds(Self.inlineDuration))
            if !Task.isCancelled { self?.finishInlineMotion() }
        }
        stepInlineMotion()
    }

    @objc private func inlineDisplayTick(_ link: CADisplayLink) { stepInlineMotion() }

    private func stepInlineMotion() {
        guard let motion = inlineMotion else { return }
        let now = CACurrentMediaTime()
        let elapsed = max(0, now - motion.started)
        if elapsed >= Self.inlineDuration {
            finishInlineMotion()
        } else {
            func length(_ from: CGFloat, _ to: CGFloat, velocity: CGFloat) -> CGFloat {
                let position = from + Self.inlineSpring.value(target: to - from, initialVelocity: velocity, time: elapsed)
                return min(max(from, to), max(min(from, to), position))
            }
            // Keeping both horizontal edges on whole points prevents the window
            // server from rounding only one side and shifting the visual center.
            let width = length(motion.from.width, motion.to.width, velocity: motion.velocity.width)
            let height = length(motion.from.height, motion.to.height, velocity: motion.velocity.height)
            let size = NSSize(width: (width / 2).rounded() * 2, height: height.rounded())
            setShelfPanelFrame(NSRect(x: motion.to.midX - size.width / 2, y: motion.to.maxY - size.height,
                                      width: size.width, height: size.height))
            let reveal = min(1, max(0, (now - motion.revealStarted) / 0.18))
            motion.progressed?(reveal * reveal * (3 - 2 * reveal))
        }
    }

    private func finishInlineMotion() {
        guard let motion = inlineMotion else { return }
        cancelInlineMotion()
        setShelfPanelFrame(motion.to)
        motion.progressed?(1)
        motion.finished()
    }

    private func cancelInlineMotion() {
        inlineDisplayLink?.invalidate()
        inlineDisplayLink = nil
        inlineMotionCompletion?.cancel()
        inlineMotionCompletion = nil
        inlineMotion = nil
    }

    func showFeedback(_ message: String, page: NotchShelfPage? = nil) {
        deferredFeedback = (message, page)
        presentDeferredFeedback()
    }

    private func restoreShelfResponder(_ previous: NSView?) {
        if let previous, previous.window === shelfPanel, !previous.isHiddenOrHasHiddenAncestor {
            shelfPanel.makeFirstResponder(previous)
        } else {
            shelfView.focusFirstControl()
        }
    }

    private func handle(_ event: NSEvent) {
        guard available, let geometry else { return }
        switch event.type {
        case .leftMouseDown:
            let point = screenLocation(of: event)
            let isIsland = geometry.allowsIslandClick(at: point)
            if isIsland && event.modifierFlags.intersection(Self.inputModifiers).isEmpty {
                beginIslandPress(at: point, pointer: NSEvent.mouseLocation, geometry: geometry)
            } else {
                cancelIslandClick()
            }
            if hoverPlacement == .wideIsland, geometry.allowsHover(at: point, placement: .wideIsland),
               !geometry.allowsHover(at: point, placement: .notch) {
                // A menu-bar press in the extra area requires a new hover entry.
                ignoreTriggerUntilExit = true
                hoverStarted = nil
            }
            if isShelfVisible && !isShelfPinned && !inlineInteractionHeld && !keepsInlineWorkVisible
                && !isIsland && !shelfPanel.frame.contains(point) {
                ignoreTriggerUntilExit = true
                hideShelf(animated: true)
            }
            guard dropEnabled else { return }
            finishPress(allowDrop: false)
            let baseline = dragPasteboard.changeCount
            idleDragChangeCount = baseline
            beginPress(baseline: baseline)
        case .leftMouseDragged:
            cancelIslandClick()
            guard dropEnabled, leftButtonDown else { return }
            if pressDragChangeCount == nil { beginPress(baseline: idleDragChangeCount) }
            samplePress()
        case .leftMouseUp:
            let didDrag = dropPanel.isVisible || pressDragChangeCount.map { dragPasteboard.changeCount != $0 } == true
            if pressDragChangeCount != nil || dragHideTask != nil {
                if dropPanel.isVisible { dropView.configure(stores: event.modifierFlags.contains(.option)) }
                finishPress(allowDrop: true)
            }
            if didDrag {
                cancelIslandClick()
            } else {
                finishIslandPress(at: screenLocation(of: event), geometry: geometry)
            }
        case .mouseMoved:
            sampleHover()
        case .systemDefined:
            guard Self.isMediaIndicatorKey(event) else { return }
            handleTransientIndicator()
        default:
            break
        }
    }

    private func screenLocation(of event: NSEvent) -> NSPoint {
        // Mouse-compatible touchscreen taps can arrive without relocating the pointer.
        // The global monitor supplies screen coordinates when it cannot resolve the other app's window.
        let location = event.locationInWindow
        return event.window?.convertPoint(toScreen: location) ?? location
    }

    private func beginIslandPress(at point: NSPoint, pointer: NSPoint, geometry: NotchDropGeometry) {
        islandPress = nil
        guard !isNativeToolActive, systemSurface(geometry, recheck: true) == .clear,
              !geometry.nativeIslandControlContains(point) else {
            cancelIslandClick()
            return
        }
        let foreground = NSWorkspace.shared.frontmostApplication?.processIdentifier
        let cursorDistance = hypot(point.x - pointer.x, point.y - pointer.y)
        let openState: PressOpen = cursorDistance > Self.islandClickTolerance ? .waitingForPointer(at: pointer) : .pointerEntered
        islandPress = IslandPress(point: point, foregroundPID: foreground, openState: openState)
    }

    private func finishIslandPress(at point: NSPoint, geometry: NotchDropGeometry) {
        guard let press = islandPress else { return }
        islandPress = nil
        guard geometry.allowsIslandClick(at: point),
              hypot(press.point.x - point.x, press.point.y - point.y) <= Self.islandClickTolerance else { return }
        guard islandClickTask == nil else { return }
        islandClickTask = Task { [weak self] in
            // Give native island controls the click and time to present their own UI.
            do { try await Task.sleep(for: .milliseconds(90)) } catch { return }
            guard let self else { return }
            islandClickTask = nil
            guard available, !isNativeToolActive, NSWorkspace.shared.frontmostApplication?.processIdentifier == press.foregroundPID,
                  let geometry = self.geometry, geometry.allowsIslandClick(at: point),
                  systemSurface(geometry, recheck: true) == .clear, !geometry.nativeIslandControlContains(point) else { return }
            let wasVisible = isShelfVisible
            if presentShelf(recheckSystemPriority: true, hapticOnOpening: true, usingOpeningPreference: true) {
                if !wasVisible { pressOpen = press.openState }
                systemSurfaceWasBlockingHover = false
                requiresFreshHoverAfterSystemSurface = false
                ignoreTriggerUntilExit = false
            }
        }
    }

    private func toggleShelfPin() {
        if isShelfPinned {
            isShelfPinned = false
            outsideSince = nil
        } else if presentShelf(recheckSystemPriority: true, hapticOnOpening: true) {
            systemSurfaceWasBlockingHover = false
            requiresFreshHoverAfterSystemSurface = false
            ignoreTriggerUntilExit = false
            isShelfPinned = true
        }
    }

    private func cancelIslandClick() {
        islandPress = nil
        islandClickTask?.cancel()
        islandClickTask = nil
    }

    private func handleTransientIndicator() {
        guard available, geometry != nil else { return }
        transientIndicatorUntil = ProcessInfo.processInfo.systemUptime + 1.4
        systemPriority = ShelfSystemPriority()
        dismissForSystemSurface(.indicator)
    }

    private func dismissForSystemSurface(_ surface: ShelfSystemSurface) {
        if !systemSurfaceWasBlockingHover, let geometry {
            let mouse = NSEvent.mouseLocation
            requiresFreshHoverAfterSystemSurface = geometry.allowsHover(at: mouse, placement: hoverPlacement)
                || geometry.allowsIslandClick(at: mouse)
        }
        systemSurfaceWasBlockingHover = true
        hoverStarted = nil
        cancelIslandClick()
        nativeToolSession?.wasPinned = false
        if dropPanel.isVisible { hideDropPanel() }
        if surface == .indicator {
            deferredFeedback = nil
            if shelfPanel.isVisible {
                let previous = applicationBeforeKeyboardShelf
                hideShelf()
                restoreApplicationAfterKeyboardShelf(previous)
            }
        } else if shelfPanel.isVisible {
            hideShelfPreservingFeedback()
        }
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

    private func sampleHover(at sampleTime: TimeInterval? = nil) {
        guard available, let geometry else { return }
        let mouse = NSEvent.mouseLocation
        let inOpeningZone = geometry.allowsHover(at: mouse, placement: hoverPlacement)
        let inClickZone = geometry.allowsIslandClick(at: mouse)
        if !inOpeningZone && !inClickZone {
            if ignoreTriggerUntilExit && (!isShelfClosing || !keepsShelfOpen(at: mouse, geometry: geometry)) {
                ignoreTriggerUntilExit = false
            }
            requiresFreshHoverAfterSystemSurface = false
        }
        guard !isNativeToolActive else { return }
        let visible = shelfPanel.isVisible
        let inTrigger = visible ? geometry.allowsHover(at: mouse, placement: hoverPlacement, continuing: true) : inOpeningZone
        let checksSystem = visible || systemSurfaceWasBlockingHover || (inTrigger && !requiresFreshHoverAfterSystemSurface)
        let surface = checksSystem ? systemSurface(geometry, tracking: visible) : .clear
        if surface != .clear {
            dismissForSystemSurface(surface)
            return
        }
        systemSurfaceWasBlockingHover = false
        if visible { requiresFreshHoverAfterSystemSurface = false }
        if requiresFreshHoverAfterSystemSurface { return }
        if visible && shelfMustYield(geometry, proposedFrame: activeShelfFrame(geometry), surface: surface) {
            hideShelfPreservingFeedback()
            return
        }
        guard !leftButtonDown, pressDragChangeCount == nil, dragHideTask == nil else {
            hoverStarted = nil
            outsideSince = nil
            return
        }
        presentDeferredFeedback()
        if !inTrigger { hoverStarted = nil }
        guard shelfPanel.isVisible || (inTrigger && !ignoreTriggerUntilExit) else { return }
        if !isInlineDetailVisible && shelfView.tracksToolMenu { outsideSince = nil; return }
        let now = sampleTime ?? ProcessInfo.processInfo.systemUptime
        let windowPoint = shelfPanel.convertPoint(fromScreen: mouse)
        let inPresentedShelf = inlineView.isHidden
            ? shelfView.containsPresentedPoint(shelfView.convert(windowPoint, from: nil))
            : inlineView.containsPresentedPoint(inlineView.convert(windowPoint, from: nil))
        if case let .waitingForPointer(start) = pressOpen, mouse != start,
           inOpeningZone || inClickZone || inPresentedShelf {
            pressOpen = .pointerEntered
        }
        if !shelfPanel.isVisible {
            if hoverStarted == nil { hoverStarted = now }
            if now - (hoverStarted ?? now) >= ShelfHoverSensitivity.current().dwell {
                presentShelf(recheckSystemPriority: true, hapticOnOpening: true, usingOpeningPreference: true)
            }
        } else if isShelfClosing {
            if !ignoreTriggerUntilExit && (inTrigger || inPresentedShelf) {
                presentShelf(recheckSystemPriority: true, hapticOnOpening: true)
            }
        } else if keyboardSession || isShelfPinned || inlineInteractionHeld || keepsInlineWorkVisible || isReturningFromInline {
            outsideSince = nil
        } else if case .waitingForPointer = pressOpen {
            outsideSince = nil
        } else if shelfHoldTask == nil {
            let crossingOldPage = previousPageRegion.map { now < $0.expires && $0.frame.contains(mouse) } ?? false
            if inTrigger || crossingOldPage || inPresentedShelf || keepsShelfOpen(at: mouse, geometry: geometry) {
                outsideSince = nil
            } else {
                if outsideSince == nil { outsideSince = now }
                let shelf = activeShelfFrame(geometry)
                let nearShelf = shelf.insetBy(dx: -54, dy: -48).contains(mouse)
                let grace = ShelfCloseDelay.current().duration(nearShelf: nearShelf)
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
        if surface != .clear { return true }
        let visibleShelf = isShelfVisible
            ? (inlineView.isHidden ? normalShelfFrame(geometry) : shelfPanel.frame) : nil
        let destination = proposedFrame ?? visibleShelf
        if let destination, !geometry.fitsShelf(destination) { return true }
        let occupied = [visibleShelf, destination].compactMap { $0 }
        return pickerFrames.contains { picker in
            occupied.contains { picker.intersects($0) }
        }
    }

    private func proposedShelfFrame(_ geometry: NotchDropGeometry, page: NotchShelfPage, showsFeedback: Bool) -> NSRect {
        geometry.shelfFrame(showsFeedback: showsFeedback && page != .tools, size: NotchShelfView.bodySize(for: shelfState(), page: page))
    }

    private func systemSurface(_ geometry: NotchDropGeometry, recheck: Bool = false, tracking: Bool = false) -> ShelfSystemSurface {
        let now = ProcessInfo.processInfo.systemUptime
        let surface = systemPriority.current(at: now, recheck: recheck, tracking: tracking, scan: geometry.systemSurface)
        // Some macOS releases expose the HUD only as compositor content.
        if surface == .clear && now < transientIndicatorUntil { return .indicator }
        return surface
    }

    private func canCommitDrop(at point: NSPoint) -> Bool {
        guard available, dropEnabled, dropPanel.isVisible, let geometry else { return false }
        return !pickerFrames.contains { $0.contains(point) } && systemSurface(geometry, recheck: true) == .clear
    }

    private func keepsShelfOpen(at point: NSPoint, geometry: NotchDropGeometry) -> Bool {
        let size = inlineDetails.last?.size ?? shelfView.bodySize
        return geometry.keepsShelfOpen(at: point, size: size, showsFeedback: feedback != nil && shelfPage != .tools)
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
        let reading = inlineDetails.last?.reading == true
        if reading {
            guard nearNotch else {
                hideDropPanel()
                return
            }
        } else if (nearNotch || !isShelfPinned) && (shelfPanel.isVisible) {
            hideShelfPreservingFeedback()
        }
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
        let showsGuide = nearNotch && (!reading || geometry.dropFrame.contains(mouse))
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
        if inlineDetails.last?.reading == true { hideShelfPreservingFeedback() }
        let error = store ? onStore(urls) : onDrop(urls, window)
        if let error {
            showFeedback(error)
            return false
        }
        if store { showFeedback(DCText("보관함에 담았습니다."), page: .tray) }
        return true
    }

    private func presentDeferredFeedback() {
        guard let pending = deferredFeedback, let geometry, !isInlineDetailVisible, !isReturningFromInline,
              !requiresFreshHoverAfterSystemSurface, !leftButtonDown, pressDragChangeCount == nil, dragHideTask == nil,
              presentShelf(page: pending.page, newFeedback: pending.message) else { return }
        deferredFeedback = nil
        shelfHoldTask?.cancel()
        shelfHoldTask = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(5)) } catch { return }
            guard let self else { return }
            shelfHoldTask = nil
            let keepVisible = isShelfPinned || (keyboardSession && shelfPanel.isKeyWindow)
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
                              recheckSystemPriority: Bool = false, hapticOnOpening: Bool = false,
                              usingOpeningPreference: Bool = false) -> Bool {
        guard !isNativeToolActive, available, let geometry, !dropPanel.isVisible else { return false }
        if isInlineDetailVisible || isReturningFromInline {
            guard !shelfMustYield(geometry, proposedFrame: activeShelfFrame(geometry), recheck: recheckSystemPriority) else { return false }
            outsideSince = nil
            return true
        }
        let opening = usingOpeningPreference && page == nil && !isShelfVisible
        let opensHome = opening && ShelfOpeningScreen.current == .home
        let lastPage = opening
            ? UserDefaults.standard.string(forKey: Self.pageKey).flatMap(NotchShelfPage.init(rawValue:)) ?? shelfPage
            : shelfPage
        let page = page ?? (opensHome ? .dashboard : lastPage)
        let surface = systemSurface(geometry, recheck: recheckSystemPriority)
        let frame = proposedShelfFrame(geometry, page: page, showsFeedback: newFeedback != nil || feedback != nil)
        guard !shelfMustYield(geometry, proposedFrame: frame, surface: surface) else { return false }
        let previousPage = shelfPage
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
            if hapticOnOpening && shelfPanel.isVisible {
                playOpeningHaptic()
            }
        }
        if opening {
            UserDefaults.standard.set(shelfPage.rawValue, forKey: Self.pageKey)
        }
        if firstOpening || reopening || (previousPage != shelfPage && (isDashboardVisible || isUsagePageVisible)) {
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
        if !inlineView.isHidden {
            inlineView.applyTheme(state.theme)
            if let catalog = inlineDetails.last?.view as? ShelfCatalogView {
                catalog.update(entries: catalog.kind.entries(in: state))
            } else if let summary = inlineDetails.last?.view as? ShelfUsageSummary {
                updateUsageSummary(summary, state: state)
            }
            if isReturningFromInline { updateNormalShelf(state: state, animated: false) }
            if let detail = inlineDetails.last, inlineMotion == nil {
                setShelfPanelFrame(geometry.shelfFrame(showsFeedback: false, size: detail.size))
            }
            return
        }
        let frame = geometry.shelfFrame(showsFeedback: false, size: NotchShelfView.panelSize)
        if shelfPanel.frame != frame { shelfPanel.setFrame(frame, display: true) }
        updateNormalShelf(state: state, animated: animated)
    }

    private func updateNormalShelf(state: NotchShelfState, animated: Bool) {
        shelfPage = state.visiblePage(shelfPage)
        shelfView.update(state: state, page: shelfPage, feedback: feedback, animated: animated)
    }

    private func hideShelf(animated: Bool = false) {
        isShelfPinned = false
        cancelIslandClick()
        pressOpen = nil
        previousPageRegion = nil
        if animated, isShelfClosing { return }
        let wasVisible = shelfPanel.isVisible
        // Mark pages hidden before a detail releases its tool session.
        isShelfClosing = wasVisible
        let discarded = inlineDetails
        let hadInline = !inlineView.isHidden
        cancelInlineMotion()
        inlineDetails.removeAll()
        inlineReturn = nil
        isReturningFromInline = false
        if hadInline {
            shelfContainer.activeDetailSurface = nil
            shelfPanel.makeFirstResponder(nil)
            inlineView.detachDetail()
            inlineView.isHidden = true
            setInlineBackOpacity(nil)
            shelfView.isHidden = false
            shelfView.setAccessibilityHidden(false)
            setShelfInteractionEnabled(true)
        }
        keyboardSession = false
        shelfPanel.setKeyboardFocusVisible(false)
        awaitingKeyboardHaptic = false
        applicationBeforeKeyboardShelf = nil
        hoverStarted = nil
        outsideSince = nil
        shelfHoldTask?.cancel()
        shelfHoldTask = nil
        feedback = nil
        if wasVisible {
            shelfView.setExpanded(false, animated: animated && !hadInline) { [weak self] in
                guard let self else { return }
                shelfPanel.orderOut(nil)
                isShelfClosing = false
            }
        }
        for detail in discarded.reversed() { detail.onDismiss?() }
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

    private func selectShelfPage(_ page: NotchShelfPage) {
        guard !isInlineDetailVisible, !isReturningFromInline, shelfPage != page, let geometry else { return }
        let surface = systemSurface(geometry)
        if surface != .clear {
            dismissForSystemSurface(surface)
            return
        }
        if shelfMustYield(geometry, proposedFrame: proposedShelfFrame(geometry, page: page, showsFeedback: feedback != nil), surface: surface) {
            hideShelfPreservingFeedback()
            return
        }
        previousPageRegion = (geometry.shelfFrame(showsFeedback: false, size: shelfView.bodySize),
                              ProcessInfo.processInfo.systemUptime + 0.45)
        outsideSince = nil
        shelfPage = page
        UserDefaults.standard.set(page.rawValue, forKey: Self.pageKey)
        updateShelf()
        if isDashboardVisible || isUsagePageVisible { onShelfPresented() }
    }

    private func performShelfAction(_ action: NotchShelfAction) {
        switch action {
        case .openUsageSummary:
            showUsageSummary()
            return
        case .openSettings, .openClock, .openShortcuts, .openMusic:
            ignoreTriggerUntilExit = true
            hideShelf()
        case .openSystemCapture, .sampleColor, .chooseFiles, .openTray, .storeClipboardFiles, .copyLastColor, .openQuickNote, .openCalendar, .openWeather, .openReminders,
             .openChecklist, .openPrompter, .openMirror, .openAntigravity, .openClaude, .openCodex, .openUsageDetails, .convertUnits, .setMusicPlayer,
             .openPackingList, .openShelfMap, .openTranslator, .openAskAI, .chooseWidgetPhoto, .setWidgets, .setTools:
            break
        }
        onShelfAction(action)
    }

    func showUsageSummary() {
        if !isShelfVisible { showShelf(usingOpeningPreference: false) }
        let state = shelfState()
        let summary = ShelfUsageSummary { [weak self] action in self?.performShelfAction(action) }
        summary.update(state: state, providers: state.inlineUsageProviders)
        let tool = NotchShelfTool.aiUsage
        if showInlineDetail(summary, title: tool.title, symbol: tool.symbol, size: summary.inlineSize,
                            keepsSourceHeight: false, keepsSourceWidth: false) {
            onShelfPresented()
        }
    }

    private func updateUsageSummary(_ summary: ShelfUsageSummary, state: NotchShelfState) {
        summary.update(state: state, providers: state.inlineUsageProviders)
        resizeInlineDetail(summary, to: summary.inlineSize)
    }

    private func showCatalog(_ kind: ShelfCatalogKind) {
        let catalog = ShelfCatalogView(kind: kind, entries: kind.entries(in: shelfState())) { [weak self] item in
            self?.selectCatalogItem(item)
        }
        catalog.onReadingSizeChange = { [weak self, weak catalog] size in
            guard let catalog else { return }
            self?.resizeInlineDetail(catalog, to: size)
        }
        showInlineDetail(catalog, title: kind.title, symbol: kind.symbol,
                         size: catalog.readingSize, focusesInput: true, keepsSourceHeight: kind != .toolFinder)
    }

    private func selectCatalogItem(_ item: ShelfCatalogItem) {
        guard let catalog = inlineDetails.last?.view as? ShelfCatalogView else { return }
        let state = shelfState()
        guard catalog.kind.entries(in: state).contains(where: { $0.item == item && !$0.isAdded }) else { return }
        if catalog.kind == .toolFinder, case .tool(let tool) = item {
            if tool == .copyLastColor { hideInlineDetail() }
            performShelfAction(tool.action)
            return
        }
        switch item {
        case .tool(let tool): onShelfAction(.setTools(NotchShelfPreferences.validTools(state.tools + [tool])))
        case .widget(let widget): onShelfAction(.setWidgets(NotchShelfPreferences.validWidgets(state.widgets + [widget])))
        case .worldClock: showWorldClockPicker(clock: nil, pushes: true)
        case .photo: onShelfAction(.chooseWidgetPhoto(nil))
        }
    }

    private func showWorldClockPicker(clock: ShelfWorldClock?, pushes: Bool = false) {
        let picker = ShelfWorldClockPicker(clock: clock) { [weak self] city in
            guard let self, inlineDetails.last?.view is ShelfWorldClockPicker else { return }
            if let widgets = ShelfWorldClock.setZone(city.zoneIdentifier, cityIdentifier: city.cityIdentifier,
                                                    for: clock, in: shelfState().widgets) {
                onShelfAction(.setWidgets(widgets))
            }
            hideInlineDetail()
        }
        picker.onReadingSizeChange = { [weak self, weak picker] size in
            guard let picker else { return }
            self?.resizeInlineDetail(picker, to: size)
        }
        let title = clock == nil ? DCText("세계 시계 추가") : DCText("세계 시계 편집")
        showInlineDetail(picker, title: title, symbol: "globe", size: picker.readingSize,
                         focusesInput: true, pushes: pushes, keepsSourceHeight: false)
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
        transientIndicatorUntil = 0
        ignoreTriggerUntilExit = false
        requiresFreshHoverAfterSystemSurface = false
        systemSurfaceWasBlockingHover = false
        cancelIslandClick()
        if keepingReader && canKeepReadingPrompter(on: nextGeometry) {
            finishPress(allowDrop: false)
        } else {
            cancelInteraction()
        }
        geometry = nextGeometry
        updateHoverSampling()
    }

    private func canKeepReadingPrompter(on next: NotchDropGeometry?) -> Bool {
        guard available, let next, let geometry, next.displayID == geometry.displayID,
              let detail = inlineDetails.last, detail.reading else { return false }
        let frame = next.shelfFrame(showsFeedback: false, size: detail.size)
        return frame == activeShelfFrame(geometry) && !shelfMustYield(next, proposedFrame: frame, recheck: true)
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
