import AppKit
import QuartzCore

enum NotchShelfAction {
    case openTray
    case openSettings
    case connectCodex
    case refreshCodex
    case storeClipboardFiles
    case openQuickNote
    case openClock
}

enum NotchShelfPage {
    case codex
    case tray
}

enum NotchCodexUsage: Equatable {
    case disconnected
    case loading
    case unavailable
    case ready(fiveHourRemaining: Int?, weeklyRemaining: Int?, observedAt: Date, isStale: Bool)
}

struct NotchShelfState: Equatable {
    var codex: NotchCodexUsage = .disconnected
    var usageSource = ""
    var trayCount = 0
    var canStoreClipboardFiles = false
    var note = ""
}

@MainActor
final class NotchShelfView: NSView {
    static let panelSize = NSSize(width: 356, height: 156)

    private static let collapsedSize = NSSize(width: 78, height: 0)
    private let mask = CAShapeLayer()
    private let outline = CAShapeLayer()
    private let content = NSView()
    private let headerLabel = NSTextField(labelWithString: "")
    private let headerIcon = NSImageView()
    private let pageChoices = NSView()
    private let codexPage = ShelfControl(icon: "chart.bar.xaxis", label: "Codex 사용량")
    private let trayPage = ShelfControl(icon: "tray", label: "파일 보관함")
    private let settings = ShelfControl(icon: "gearshape", label: "설정")
    private let codexContent = NSView()
    private let codexDetails = NSView()
    private let codexStatus = NSView()
    private let fiveHour = ShelfUsageGauge(title: "5시간")
    private let weekly = ShelfUsageGauge(title: "주간")
    private let timestamp = NSTextField(labelWithString: "")
    private let refresh = ShelfControl(icon: "arrow.clockwise", label: "Codex 사용량 새로 고침")
    private let codexMessage = NSTextField(labelWithString: "")
    private let codexAction = ShelfControl(title: "Codex 연결", icon: "chevron.right", label: "Codex 연결")
    private let trayContent = NSView()
    private let trayRow = NSView()
    private let trayCount = NSTextField(labelWithString: "")
    private let traySubtitle = NSTextField(labelWithString: "보관 중인 파일")
    private let openTray = ShelfControl(icon: "arrow.up.right", label: "보관함 열기")
    private let pasteFiles = ShelfControl(icon: "document.on.clipboard", label: "복사한 파일 담기")
    private let noteRule = NSBox()
    private let noteButton = ShelfControl(title: "빠른 메모", icon: "square.and.pencil", label: "빠른 메모 열기")
    private let clock = ShelfControl(icon: "clock", label: "시계 열기")
    private let feedback = NSTextField(labelWithString: "")

    private let onAction: (NotchShelfAction) -> Void
    private let onPage: (NotchShelfPage) -> Void
    private var state = NotchShelfState()
    private var page = NotchShelfPage.codex
    private var message: String?
    private var scrollDelta: CGFloat = 0
    private var switchedDuringScroll = false

    private var width = ShelfSpring(value: collapsedSize.width)
    private var height = ShelfSpring(value: collapsedSize.height)
    private var expanded = false
    private var displayLink: CADisplayLink?
    private var previousFrameTime: CFTimeInterval?
    private var dissolveTask: Task<Void, Never>?
    private var dissolveTarget: Bool?
    private var reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
    private var motionFinished: (() -> Void)?
    private var shapePath = CGPath(rect: .zero, transform: nil)

    init(onAction: @escaping (NotchShelfAction) -> Void, onPage: @escaping (NotchShelfPage) -> Void) {
        self.onAction = onAction
        self.onPage = onPage
        super.init(frame: .zero)
        wantsLayer = true
        layer?.backgroundColor = NSColor.black.cgColor
        mask.fillColor = NSColor.black.cgColor
        layer?.mask = mask
        outline.fillColor = NSColor.clear.cgColor
        outline.lineWidth = 2
        layer?.addSublayer(outline)

        content.wantsLayer = true
        addSubview(content)
        configureHeader()
        configureCodex()
        configureTray()
        configureLabel(feedback, size: 11, color: .secondaryLabelColor)
        feedback.setAccessibilityRole(.staticText)
        content.addSubview(feedback)

        codexPage.handler = { [weak self] in self?.onPage(.codex) }
        trayPage.handler = { [weak self] in self?.onPage(.tray) }
        settings.handler = { [weak self] in self?.onAction(.openSettings) }
        refresh.handler = { [weak self] in self?.onAction(.refreshCodex) }
        openTray.handler = { [weak self] in self?.onAction(.openTray) }
        pasteFiles.handler = { [weak self] in self?.onAction(.storeClipboardFiles) }
        noteButton.handler = { [weak self] in self?.onAction(.openQuickNote) }
        clock.handler = { [weak self] in self?.onAction(.openClock) }

        updateAccessibilityAppearance()
        update(state: state, page: page, feedback: nil, animated: false)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    var bodySize: NSSize {
        switch page {
        case .codex:
            if case .ready = state.codex { return NSSize(width: 340, height: 136) }
            return NSSize(width: 328, height: 106)
        case .tray:
            return NSSize(width: 356, height: 134)
        }
    }

    private var expandedSize: NSSize {
        NSSize(width: bodySize.width,
               height: bodySize.height + (message == nil ? 0 : NotchDropGeometry.shelfFeedbackHeight))
    }

    var popoverAnchor: NSRect {
        NSRect(x: bounds.midX - 1, y: bounds.maxY - max(height.value, 1), width: 2, height: 2)
    }

    private var targetSize: NSSize { expanded ? expandedSize : Self.collapsedSize }

    func update(state: NotchShelfState, page: NotchShelfPage, feedback message: String?, animated: Bool) {
        let previous = targetSize
        let pageChanged = self.page != page
        self.state = state
        self.page = page
        self.message = message
        headerLabel.stringValue = page == .codex ? "Codex 사용량" : "파일 보관함"
        headerIcon.image = NSImage(systemSymbolName: page == .codex ? "gauge.with.dots.needle.67percent" : "tray.full",
                                  accessibilityDescription: nil)
        headerIcon.contentTintColor = page == .codex ? .systemTeal : .systemBlue
        codexPage.selected = page == .codex
        trayPage.selected = page == .tray
        codexContent.isHidden = page != .codex
        trayContent.isHidden = page != .tray
        feedback.stringValue = message ?? ""
        feedback.toolTip = message
        feedback.isHidden = message == nil

        updateCodex()
        updateTray()
        needsLayout = true
        layoutSubtreeIfNeeded()

        if previous != targetSize { retarget(animated: animated) }
        if pageChanged, animated, expanded, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            let current = page == .codex ? codexContent : trayContent
            let settle = CABasicAnimation(keyPath: "opacity")
            settle.fromValue = 0.55
            settle.toValue = 1
            settle.timingFunction = CAMediaTimingFunction(name: .easeOut)
            settle.duration = 0.14
            current.layer?.add(settle, forKey: "page")
        }
    }

    func setExpanded(_ expanded: Bool, animated: Bool, completion: (() -> Void)? = nil) {
        self.expanded = expanded
        motionFinished = completion
        layoutSubtreeIfNeeded()
        retarget(animated: animated)
    }

    func updateAccessibilityAppearance() {
        let highContrast = NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast
        appearance = NSAppearance(named: highContrast ? .accessibilityHighContrastDarkAqua : .darkAqua)
        outline.strokeColor = NSColor.white.withAlphaComponent(highContrast ? 0.68 : 0.12).cgColor
        let previous = reduceMotion
        reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        if previous != reduceMotion, displayLink != nil || dissolveTask != nil {
            retarget(animated: true)
        }
    }

    func containsPresentedPoint(_ point: NSPoint) -> Bool {
        shapePath.contains(point)
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        let location = convert(point, from: superview)
        guard containsPresentedPoint(location) else { return nil }
        return super.hitTest(point)
    }

    override func scrollWheel(with event: NSEvent) {
        // A trackpad stroke advances once, even when its momentum continues.
        guard event.momentumPhase.isEmpty, abs(event.scrollingDeltaX) > abs(event.scrollingDeltaY) else {
            super.scrollWheel(with: event)
            return
        }
        if event.phase.contains(.began) || event.phase.isEmpty {
            scrollDelta = 0
            switchedDuringScroll = false
        }
        guard !switchedDuringScroll else { return }
        scrollDelta += event.scrollingDeltaX
        let threshold: CGFloat = event.hasPreciseScrollingDeltas ? 24 : 2
        guard abs(scrollDelta) >= threshold else { return }
        switchedDuringScroll = true
        onPage(scrollDelta < 0 ? .tray : .codex)
    }

    override func layout() {
        super.layout()
        let size = expandedSize
        let bodyHeight = bodySize.height
        content.frame = NSRect(x: bounds.midX - size.width / 2, y: bounds.maxY - size.height,
                               width: size.width, height: size.height)
        place(headerIcon, x: 24, top: 17, width: 18, height: 18)
        place(headerLabel, x: 49, top: 15, width: size.width - 171, height: 22)
        place(pageChoices, x: size.width - 118, top: 10, width: 65, height: 32)
        place(codexPage, x: 0, top: 0, width: 32, height: 32)
        place(trayPage, x: 33, top: 0, width: 32, height: 32)
        place(settings, x: size.width - 51, top: 10, width: 32, height: 32)
        place(codexContent, x: 0, top: 42, width: size.width, height: bodyHeight - 42)
        place(trayContent, x: 0, top: 42, width: size.width, height: bodyHeight - 42)
        place(feedback, x: 28, top: bodyHeight - 1, width: size.width - 56, height: 16)
        layoutCodex(width: size.width)
        layoutTray(width: size.width)
        drawPresentation()
    }

    private func configureHeader() {
        configureLabel(headerLabel, size: 14, weight: .semibold, color: .labelColor)
        headerIcon.symbolConfiguration = .init(pointSize: 15, weight: .medium)
        headerIcon.imageScaling = .scaleProportionallyDown
        [headerIcon, headerLabel, pageChoices, settings].forEach { content.addSubview($0) }
        pageChoices.addSubview(codexPage)
        pageChoices.addSubview(trayPage)
        pageChoices.setAccessibilityElement(true)
        pageChoices.setAccessibilityRole(.radioGroup)
        pageChoices.setAccessibilityLabel("노치 페이지")
        pageChoices.setAccessibilityChildren([codexPage, trayPage])
        codexPage.setAccessibilityRole(.radioButton)
        trayPage.setAccessibilityRole(.radioButton)
    }

    private func configureCodex() {
        codexContent.wantsLayer = true
        content.addSubview(codexContent)
        codexContent.addSubview(codexDetails)
        codexContent.addSubview(codexStatus)
        configureLabel(timestamp, size: 10, color: .secondaryLabelColor)
        configureLabel(codexMessage, size: 12, color: .secondaryLabelColor)
        [fiveHour, weekly, timestamp, refresh].forEach { codexDetails.addSubview($0) }
        [codexMessage, codexAction].forEach { codexStatus.addSubview($0) }
    }

    private func configureTray() {
        trayContent.wantsLayer = true
        content.addSubview(trayContent)
        configureLabel(trayCount, size: 23, weight: .semibold, color: .labelColor)
        trayCount.font = .monospacedDigitSystemFont(ofSize: 23, weight: .semibold)
        configureLabel(traySubtitle, size: 12, color: .secondaryLabelColor)
        trayRow.wantsLayer = true
        trayRow.layer?.backgroundColor = NSColor.white.withAlphaComponent(0.07).cgColor
        trayRow.layer?.cornerCurve = .continuous
        trayRow.layer?.cornerRadius = 15
        noteRule.boxType = .custom
        noteRule.borderWidth = 0
        noteRule.fillColor = NSColor.white.withAlphaComponent(0.13)
        [trayRow, noteRule, noteButton, clock].forEach { trayContent.addSubview($0) }
        [trayCount, traySubtitle, pasteFiles, openTray].forEach { trayRow.addSubview($0) }
    }

    private func configureLabel(_ view: NSTextField, size: CGFloat, weight: NSFont.Weight = .regular, color: NSColor) {
        view.font = .systemFont(ofSize: size, weight: weight)
        view.textColor = color
        view.lineBreakMode = .byTruncatingTail
        view.maximumNumberOfLines = 1
    }

    private func updateCodex() {
        codexContent.setAccessibilityLabel("Codex 사용량")
        switch state.codex {
        case let .ready(fiveHourRemaining, weeklyRemaining, observedAt, isStale):
            codexDetails.isHidden = false
            codexStatus.isHidden = true
            fiveHour.setRemaining(fiveHourRemaining)
            weekly.setRemaining(weeklyRemaining)
            let format: Date.FormatStyle = isStale ? .dateTime.month().day().hour().minute() : .dateTime.hour().minute()
            let updated = observedAt.formatted(format.locale(Locale(identifier: "ko_KR")))
            let source = state.usageSource.isEmpty ? "" : "\(state.usageSource) · "
            let status = isStale ? "\(updated) · 업데이트 필요" : "\(updated) 기준 남은 한도"
            timestamp.stringValue = source + status
            timestamp.toolTip = timestamp.stringValue
            timestamp.setAccessibilityLabel(isStale ? "\(source)\(updated) 기준의 이전 한도 기록 · 업데이트 필요"
                                                    : timestamp.stringValue)
            timestamp.textColor = isStale ? .systemOrange : .secondaryLabelColor
        case .disconnected:
            setCodexStatus("사용량을 확인하려면 Codex를 연결하세요.", action: "Codex 연결", event: .connectCodex)
        case .loading:
            setCodexStatus("Codex 사용량을 확인하는 중…", action: nil, event: nil)
        case .unavailable:
            setCodexStatus("Codex 사용량을 불러올 수 없습니다.", action: "다시 시도", event: .refreshCodex)
        }
    }

    private func setCodexStatus(_ message: String, action: String?, event: NotchShelfAction?) {
        codexDetails.isHidden = true
        codexStatus.isHidden = false
        codexMessage.stringValue = message
        codexAction.isHidden = action == nil
        codexAction.title = action ?? ""
        codexAction.toolTip = action
        codexAction.setAccessibilityLabel(action)
        codexAction.handler = { [weak self] in
            if let event { self?.onAction(event) }
        }
    }

    private func updateTray() {
        let count = max(0, state.trayCount)
        trayCount.stringValue = count.formatted()
        trayCount.setAccessibilityLabel("보관 중인 파일 \(count)개")
        pasteFiles.isEnabled = state.canStoreClipboardFiles
        let cleanedNote = state.note.split(whereSeparator: \.isNewline).joined(separator: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let preview = String(cleanedNote.prefix(80))
        noteButton.title = preview.isEmpty ? "빠른 메모" : preview
        noteButton.setAccessibilityTitle(preview.isEmpty ? "빠른 메모" : preview)
        noteButton.setAccessibilityHelp(preview.isEmpty ? nil : preview)
    }

    private func layoutCodex(width: CGFloat) {
        place(codexDetails, x: 0, top: 0, width: width, height: codexContent.bounds.height)
        place(codexStatus, x: 0, top: 0, width: width, height: codexContent.bounds.height)

        let gaugeWidth = (width - 74) / 2
        place(fiveHour, x: 27, top: 4, width: gaugeWidth, height: 59)
        place(weekly, x: 47 + gaugeWidth, top: 4, width: gaugeWidth, height: 59)
        place(timestamp, x: 27, top: 69, width: width - 80, height: 16)
        place(refresh, x: width - 54, top: 63, width: 32, height: 30)
        place(codexMessage, x: 28, top: 5, width: width - 56, height: 20)
        place(codexAction, x: 22, top: 27, width: 108, height: 26)
    }

    private func layoutTray(width: CGFloat) {
        place(trayRow, x: 23, top: 4, width: width - 46, height: 43)
        let countWidth = min(80, max(25, ceil(trayCount.intrinsicContentSize.width) + 4))
        place(trayCount, x: 13, top: 6, width: 80, height: 31)
        place(traySubtitle, x: 20 + countWidth, top: 13, width: trayRow.bounds.width - 96 - countWidth, height: 18)
        place(pasteFiles, x: trayRow.bounds.width - 69, top: 6, width: 32, height: 31)
        place(openTray, x: trayRow.bounds.width - 36, top: 6, width: 32, height: 31)
        place(noteRule, x: width - 65, top: 60, width: 1, height: 16)
        place(noteButton, x: 21, top: 54, width: width - 93, height: 30)
        place(clock, x: width - 60, top: 54, width: 31, height: 30)
    }

    private func drawPresentation() {
        guard let layer else { return }
        let displayedWidth = max(0, width.value)
        let displayedHeight = max(0, height.value)
        let visible = NSRect(x: bounds.midX - displayedWidth / 2, y: bounds.maxY - displayedHeight,
                             width: displayedWidth, height: displayedHeight)
        shapePath = Self.path(in: visible)
        let layerRect = convertToLayer(visible)
        let layerPath = Self.path(in: layerRect)

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        mask.frame = layer.bounds
        mask.path = layerPath
        outline.frame = layer.bounds
        outline.path = layerPath
        // The content stays at its reading size. Reveal it once the curved
        // edges clear the header and controls, including on a mid-close reversal.
        let size = expandedSize
        let widthReveal = (displayedWidth / size.width - 0.87) / 0.12
        let heightReveal = (displayedHeight / size.height - 0.83) / 0.15
        let reveal = max(0, min(1, widthReveal, heightReveal))
        content.layer?.opacity = Float(reveal * reveal * (3 - 2 * reveal))
        CATransaction.commit()
    }

    private static func path(in rect: NSRect) -> CGPath {
        guard rect.height > 0 else { return CGPath(rect: .zero, transform: nil) }
        let radius = min(34, rect.height / 2)
        return CGPath(roundedRect: rect, cornerWidth: radius, cornerHeight: radius, transform: nil)
    }

    private func retarget(animated: Bool) {
        guard animated, window?.isVisible == true else {
            finishMotion()
            return
        }
        if reduceMotion || dissolveTask != nil {
            dissolve()
            return
        }
        let target = targetSize
        guard !width.isSettled(at: target.width) || !height.isSettled(at: target.height) else {
            finishMotion()
            return
        }
        if displayLink == nil {
            let link = displayLink(target: self, selector: #selector(stepMotion(_:)))
            previousFrameTime = CACurrentMediaTime()
            link.add(to: .main, forMode: .common)
            displayLink = link
        }
    }

    @objc private func stepMotion(_ link: CADisplayLink) {
        let target = targetSize
        let now = CACurrentMediaTime()
        let elapsed = min(1.0 / 30, now - (previousFrameTime ?? now))
        previousFrameTime = now
        width.step(toward: target.width, elapsed: elapsed)
        height.step(toward: target.height, elapsed: elapsed)
        if width.isSettled(at: target.width), height.isSettled(at: target.height) {
            finishMotion()
        } else {
            drawPresentation()
        }
    }

    private func dissolve() {
        // Keep the same silhouette throughout a short opacity-only transition.
        if dissolveTarget == expanded {
            width = ShelfSpring(value: expandedSize.width)
            height = ShelfSpring(value: expandedSize.height)
            drawPresentation()
            return
        }
        let oldOpacity: Float
        if dissolveTask != nil, let layer {
            oldOpacity = (layer.presentation() ?? layer).opacity
        } else {
            oldOpacity = Float(min(1, max(0, height.value / expandedSize.height)))
        }
        stopSpring()
        dissolveTask?.cancel()

        let newOpacity: Float = expanded ? 1 : 0
        guard abs(oldOpacity - newOpacity) > 0.01, let layer else {
            finishMotion()
            return
        }
        width = ShelfSpring(value: expandedSize.width)
        height = ShelfSpring(value: expandedSize.height)
        drawPresentation()
        dissolveTarget = expanded
        setSurfaceOpacity(newOpacity)

        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = oldOpacity
        fade.toValue = newOpacity
        fade.duration = 0.12 * Double(abs(oldOpacity - newOpacity))
        fade.timingFunction = CAMediaTimingFunction(name: .easeOut)
        layer.add(fade, forKey: "reducedMotion")
        dissolveTask = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(fade.duration)) } catch { return }
            self?.finishMotion()
        }
    }

    private func setSurfaceOpacity(_ opacity: Float) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer?.opacity = opacity
        CATransaction.commit()
    }

    private func stopSpring() {
        displayLink?.invalidate()
        displayLink = nil
        previousFrameTime = nil
    }

    private func finishMotion() {
        stopSpring()
        dissolveTask?.cancel()
        dissolveTask = nil
        dissolveTarget = nil
        layer?.removeAnimation(forKey: "reducedMotion")
        setSurfaceOpacity(1)
        width = ShelfSpring(value: targetSize.width)
        height = ShelfSpring(value: targetSize.height)
        drawPresentation()
        let done = motionFinished
        motionFinished = nil
        done?()
    }
}

private struct ShelfSpring {
    var value: CGFloat
    var velocity: CGFloat = 0

    func isSettled(at target: CGFloat) -> Bool {
        abs(value - target) < 0.32 && abs(velocity) < 8
    }

    mutating func step(toward target: CGFloat, elapsed: CFTimeInterval) {
        // Closed-form critically damped motion retains both position and velocity on reversal.
        let frequency: CGFloat = 26
        let delta = value - target
        let direction = velocity + frequency * delta
        let decay = exp(-frequency * elapsed)
        value = target + (delta + direction * elapsed) * decay
        velocity = (velocity - frequency * direction * elapsed) * decay
    }
}

@MainActor
private final class ShelfUsageGauge: NSView {
    private let period: String
    private let caption: NSTextField
    private let value = NSTextField(labelWithString: "")
    private let track = CALayer()
    private let fill = CALayer()
    private var fraction: CGFloat = 0

    init(title: String) {
        period = title
        caption = NSTextField(labelWithString: title)
        super.init(frame: .zero)
        wantsLayer = true
        caption.font = .systemFont(ofSize: 11, weight: .medium)
        caption.textColor = .secondaryLabelColor
        caption.setAccessibilityElement(false)
        value.font = .monospacedDigitSystemFont(ofSize: 25, weight: .semibold)
        value.setAccessibilityElement(false)
        track.backgroundColor = NSColor.white.withAlphaComponent(0.17).cgColor
        track.cornerRadius = 2
        fill.cornerRadius = 2
        layer?.addSublayer(track)
        track.addSublayer(fill)
        addSubview(caption)
        addSubview(value)
        setAccessibilityElement(true)
        setAccessibilityRole(.progressIndicator)
        setAccessibilityMinValue(0)
        setAccessibilityMaxValue(100)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    func setRemaining(_ remaining: Int?) {
        let percent = remaining.map { min(100, max(0, $0)) }
        fraction = CGFloat(percent ?? 0) / 100
        value.stringValue = percent.map { "\($0)%" } ?? "—"
        value.textColor = percent == nil ? .secondaryLabelColor : .labelColor
        let meterColor: NSColor = fraction < 0.1 ? .systemRed : fraction < 0.25 ? .systemOrange : .systemTeal
        fill.backgroundColor = meterColor.cgColor
        setAccessibilityLabel(percent == nil ? "\(period) 한도 정보 없음" : "\(period) 남은 한도")
        setAccessibilityValue(percent.map { NSNumber(value: $0) })
        needsLayout = true
    }

    override func layout() {
        super.layout()
        place(caption, x: 0, top: 0, width: bounds.width, height: 15)
        place(value, x: -1, top: 15, width: bounds.width + 1, height: 31)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        track.frame = NSRect(x: 0, y: 3, width: bounds.width, height: 4)
        fill.isHidden = fraction == 0
        fill.frame = NSRect(x: 0, y: 0, width: bounds.width * fraction, height: 4)
        CATransaction.commit()
    }
}

@MainActor
private final class ShelfControl: NSButton {
    var handler: (() -> Void)?
    var selected = false { didSet { drawChrome() } }
    private var hovered = false
    private var tracking: NSTrackingArea?
    private let white = NSColor.white

    init(title: String = "", icon: String, label: String) {
        super.init(frame: .zero)
        self.title = title
        imagePosition = title.isEmpty ? .imageOnly : (icon == "chevron.right" ? .imageTrailing : .imageLeading)
        alignment = title.isEmpty ? .center : .left
        font = .systemFont(ofSize: 12, weight: .medium)
        isBordered = false
        focusRingType = .default
        image = NSImage(systemSymbolName: icon, accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: title.isEmpty ? 13 : 12, weight: .medium))
        imageHugsTitle = true
        cell?.lineBreakMode = .byTruncatingTail
        toolTip = label
        setAccessibilityLabel(label)
        wantsLayer = true
        layer?.cornerCurve = .continuous
        layer?.cornerRadius = 9
        target = self
        action = #selector(performAction)
        drawChrome()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override var isEnabled: Bool {
        didSet { drawChrome() }
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func updateTrackingAreas() {
        if let tracking { removeTrackingArea(tracking) }
        let area = NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .inVisibleRect, .activeAlways],
                                  owner: self, userInfo: nil)
        addTrackingArea(area)
        tracking = area
        super.updateTrackingAreas()
    }

    override func mouseEntered(with event: NSEvent) {
        hovered = true
        drawChrome()
    }

    override func mouseExited(with event: NSEvent) {
        hovered = false
        drawChrome()
    }

    override func highlight(_ flag: Bool) {
        super.highlight(flag)
        drawChrome()
    }

    private func drawChrome() {
        let showsHighlight = isEnabled && (hovered || isHighlighted || selected)
        let foreground = !isEnabled ? 0.33 : showsHighlight || !title.isEmpty ? 1 : 0.68
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        contentTintColor = white.withAlphaComponent(foreground)
        let background: CGFloat = isHighlighted ? 0.20 : hovered ? 0.13 : 0.09
        layer?.backgroundColor = showsHighlight ? white.withAlphaComponent(background).cgColor : nil
        CATransaction.commit()
        if accessibilityRole() == .radioButton { setAccessibilityValue(selected ? 1 : 0) }
    }

    @objc private func performAction() { handler?() }
}

@MainActor
private func place(_ view: NSView, x: CGFloat, top: CGFloat, width: CGFloat, height: CGFloat) {
    guard let parent = view.superview else { return }
    view.frame = NSRect(x: x, y: parent.bounds.maxY - top - height, width: max(0, width), height: max(0, height))
}
