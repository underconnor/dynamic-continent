import AppKit
import QuartzCore

enum NotchShelfAction {
    case openTray
    case openSettings
    case storeClipboardFiles
    case openQuickNote
    case openPrompter
    case openChecklist
    case openMirror
    case openCalendar
    case openReminders
    case openShortcuts
    case openClock
    case openMusic
    case openClaude
    case openAntigravity
}

enum NotchShelfPage: String {
    case codex
    case tray
    case tools

    var title: String {
        switch self {
        case .codex: "Codex 사용량"
        case .tray: "파일 보관함"
        case .tools: "도구"
        }
    }

    var symbol: String {
        switch self {
        case .codex: "gauge.with.dots.needle.67percent"
        case .tray: "tray"
        case .tools: "square.grid.2x2"
        }
    }
}

enum NotchCodexUsage: Equatable {
    case disconnected
    case loading
    case unavailable
    case ready(fiveHourRemaining: Int?, weeklyRemaining: Int?, observedAt: Date, isStale: Bool)

    var hasUsage: Bool {
        if case let .ready(fiveHour, weekly, _, _) = self { return fiveHour != nil || weekly != nil }
        return false
    }
}

struct NotchShelfState: Equatable {
    var showsCodexUsage = false
    var showsClaude = false
    var showsAntigravity = false
    var codex: NotchCodexUsage = .disconnected
    var usageSource = ""
    var trayCount = 0
    var canStoreClipboardFiles = false
    var note = ""

    var pages: [NotchShelfPage] {
        showsCodexUsage ? [.tray, .codex, .tools] : [.tray, .tools]
    }

    func visiblePage(_ page: NotchShelfPage) -> NotchShelfPage {
        page == .codex && !showsCodexUsage ? .tray : page
    }
}

@MainActor
final class NotchShelfView: NSView {
    static let panelSize = NSSize(width: 356, height: 202 + NotchDropGeometry.shelfFeedbackHeight)

    private static let collapsedSize = NSSize(width: 78, height: 0)
    private let mask = CAShapeLayer()
    private let outline = CAShapeLayer()
    private let content = NSView()
    private let headerLabel = NSTextField(labelWithString: "")
    private let headerIcon = NSImageView()
    private let pageChoices = NSView()
    private let codexPage = ShelfControl(icon: NotchShelfPage.codex.symbol, label: NotchShelfPage.codex.title)
    private let trayPage = ShelfControl(icon: NotchShelfPage.tray.symbol, label: NotchShelfPage.tray.title)
    private let toolsPage = ShelfControl(icon: NotchShelfPage.tools.symbol, label: NotchShelfPage.tools.title)
    private let settings = ShelfControl(icon: "gearshape", label: "설정")
    private let codexContent = NSView()
    private let codexDetails = NSView()
    private let codexStatus = NSView()
    private let fiveHour = ShelfUsageGauge(period: "5시간")
    private let weekly = ShelfUsageGauge(period: "주간")
    private let timestamp = NSTextField(labelWithString: "")
    private let statusIcon = NSImageView()
    private let codexMessage = NSTextField(labelWithString: "")
    private let trayContent = NSView()
    private let trayRow = NSView()
    private let trayCount = NSTextField(labelWithString: "")
    private let traySubtitle = NSTextField(labelWithString: "보관 중인 파일")
    private let openTray = ShelfControl(icon: "arrow.up.right", label: "보관함 열기")
    private let pasteFiles = ShelfControl(icon: "document.on.clipboard", label: "복사한 파일 담기")
    private let noteButton = ShelfControl(title: "빠른 메모", icon: "square.and.pencil", label: "빠른 메모 열기")
    private let toolsContent = NSView()
    private let prompter = ShelfControl(title: "프롬프터", icon: "text.alignleft", label: "프롬프터 열기", hasBackground: true)
    private let checklist = ShelfControl(title: "체크리스트", icon: "checklist", label: "체크리스트 열기", hasBackground: true)
    private let mirror = ShelfControl(title: "거울", icon: "camera", label: "거울 열기", hasBackground: true)
    private let companions: [(title: String, symbol: String, action: NotchShelfAction)] = [
        ("캘린더", "calendar", .openCalendar),
        ("미리 알림", "list.bullet.circle", .openReminders),
        ("시계", "clock", .openClock),
        ("단축어", "square.on.square", .openShortcuts),
        ("음악", "music.note", .openMusic)
    ]
    private var companionButtons: [ShelfControl] = []
    private let claude = ShelfControl(title: "Claude", icon: "asterisk", label: "Claude 열기", imagePosition: .imageAbove)
    private let antigravity = ShelfControl(title: "Antigravity", icon: "chart.bar.xaxis", label: "Antigravity 사용량",
                                          imagePosition: .imageAbove)
    private let feedback = NSTextField(labelWithString: "")

    private let onAction: (NotchShelfAction) -> Void
    private let onPage: (NotchShelfPage) -> Void
    private let onDismiss: () -> Void
    private var state = NotchShelfState()
    private var page = NotchShelfPage.tray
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

    init(onAction: @escaping (NotchShelfAction) -> Void, onPage: @escaping (NotchShelfPage) -> Void,
         onDismiss: @escaping () -> Void = {}) {
        self.onAction = onAction
        self.onPage = onPage
        self.onDismiss = onDismiss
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
        configureTools()
        configureLabel(feedback, size: 11, color: .secondaryLabelColor)
        feedback.maximumNumberOfLines = 2
        feedback.lineBreakMode = .byWordWrapping
        feedback.cell?.wraps = true
        feedback.cell?.usesSingleLineMode = false
        feedback.setAccessibilityRole(.staticText)
        content.addSubview(feedback)

        codexPage.handler = { [weak self] in self?.onPage(.codex) }
        trayPage.handler = { [weak self] in self?.onPage(.tray) }
        toolsPage.handler = { [weak self] in self?.onPage(.tools) }
        settings.handler = { [weak self] in self?.onAction(.openSettings) }
        openTray.handler = { [weak self] in self?.onAction(.openTray) }
        pasteFiles.handler = { [weak self] in self?.onAction(.storeClipboardFiles) }
        noteButton.handler = { [weak self] in self?.onAction(.openQuickNote) }

        updateAccessibilityAppearance()
        update(state: state, page: page, feedback: nil, animated: false)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    var bodySize: NSSize {
        Self.bodySize(for: state, page: page)
    }

    static func bodySize(for state: NotchShelfState, page: NotchShelfPage) -> NSSize {
        let height: CGFloat = switch state.visiblePage(page) {
        case .codex: state.codex.hasUsage ? 142 : 104
        case .tray: 134
        case .tools: 202
        }
        return NSSize(width: Self.panelSize.width, height: height)
    }

    private var availableCompanions: [ShelfControl] {
        (companionButtons + [claude, antigravity]).filter { !$0.isHidden }
    }

    private var expandedSize: NSSize {
        NSSize(width: bodySize.width,
               height: bodySize.height + (message == nil ? 0 : NotchDropGeometry.shelfFeedbackHeight))
    }

    var popoverAnchor: NSRect {
        NSRect(x: bounds.midX - 1, y: bounds.maxY - max(height.value, 1), width: 2, height: 2)
    }

    private var targetSize: NSSize { expanded ? expandedSize : Self.collapsedSize }

    func update(state: NotchShelfState, page requestedPage: NotchShelfPage, feedback message: String?, animated: Bool) {
        let previous = targetSize
        let page = state.visiblePage(requestedPage)
        let pageChanged = self.page != page
        let previousFocus = window?.firstResponder as? ShelfControl
        self.state = state
        self.page = page
        self.message = message
        headerLabel.stringValue = page.title
        headerIcon.image = NSImage(systemSymbolName: page.symbol, accessibilityDescription: nil)
        headerIcon.contentTintColor = page == .codex ? .systemTeal : .secondaryLabelColor
        codexPage.isHidden = !state.showsCodexUsage
        codexPage.selected = page == .codex
        trayPage.selected = page == .tray
        toolsPage.selected = page == .tools
        pageChoices.setAccessibilityChildren(state.pages.map(pageControl))
        codexContent.isHidden = page != .codex
        trayContent.isHidden = page != .tray
        toolsContent.isHidden = page != .tools
        claude.isHidden = !state.showsClaude
        antigravity.isHidden = !state.showsAntigravity
        feedback.stringValue = message ?? ""
        feedback.toolTip = message
        feedback.isHidden = message == nil

        updateCodex()
        updateTray()
        updateKeyLoop(previousFocus: previousFocus)
        needsLayout = true
        layoutSubtreeIfNeeded()

        if previous != targetSize { retarget(animated: animated) }
        if pageChanged, animated, expanded, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            let current: NSView
            switch page {
            case .codex: current = codexContent
            case .tray: current = trayContent
            case .tools: current = toolsContent
            }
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

    func focusFirstControl() {
        updateKeyLoop()
        window?.makeFirstResponder(pageControl(page))
    }

    override func cancelOperation(_ sender: Any?) {
        onDismiss()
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
        movePage(by: scrollDelta < 0 ? 1 : -1)
    }

    private func movePage(by offset: Int) {
        let pages = state.pages
        guard let index = pages.firstIndex(of: page), pages.indices.contains(index + offset) else { return }
        let nextPage = pages[index + offset]
        let firstResponder = window?.firstResponder
        let hasPageFocus = pages.contains { firstResponder === pageControl($0) }
        onPage(nextPage)
        if hasPageFocus { window?.makeFirstResponder(pageControl(nextPage)) }
    }

    private func pageControl(_ page: NotchShelfPage) -> ShelfControl {
        switch page {
        case .codex: codexPage
        case .tray: trayPage
        case .tools: toolsPage
        }
    }

    private func updateKeyLoop(previousFocus: ShelfControl? = nil) {
        let root = state.pages.map(pageControl) + [settings]
        let actions: [ShelfControl]
        switch page {
        case .codex: actions = []
        case .tray: actions = (pasteFiles.isEnabled ? [pasteFiles] : []) + [openTray, noteButton]
        case .tools: actions = [prompter, checklist, mirror] + availableCompanions
        }
        let controls = root + actions
        for (control, next) in zip(controls, Array(controls.dropFirst()) + [root[0]]) {
            control.nextKeyView = next
        }
        if let focused = previousFocus ?? (window?.firstResponder as? ShelfControl),
           !controls.contains(where: { $0 === focused }) {
            window?.makeFirstResponder(pageControl(page))
        }
    }

    override func layout() {
        super.layout()
        let size = expandedSize
        let bodyHeight = bodySize.height
        content.frame = NSRect(x: bounds.midX - size.width / 2, y: bounds.maxY - size.height,
                               width: size.width, height: size.height)
        let inset: CGFloat = 24
        let choiceWidth: CGFloat = 31
        let pageChoicesWidth = CGFloat(state.pages.count) * choiceWidth + 4
        let settingsX = size.width - inset - 30
        let pageChoicesX = settingsX - 8 - pageChoicesWidth
        place(headerIcon, x: inset + 2, top: 17, width: 18, height: 18)
        place(headerLabel, x: 50, top: 16, width: pageChoicesX - 57, height: 21)
        place(pageChoices, x: pageChoicesX, top: 11, width: pageChoicesWidth, height: 30)
        for (index, page) in state.pages.enumerated() {
            place(pageControl(page), x: 2 + CGFloat(index) * choiceWidth, top: 2, width: choiceWidth, height: 26)
        }
        place(settings, x: settingsX, top: 11, width: 30, height: 30)
        for section in [codexContent, trayContent, toolsContent] {
            place(section, x: 0, top: 46, width: size.width, height: bodyHeight - 46)
        }
        place(feedback, x: inset + 4, top: bodyHeight - 1, width: size.width - inset * 2 - 8,
              height: NotchDropGeometry.shelfFeedbackHeight - 4)
        layoutCodex(width: size.width)
        layoutTray(width: size.width)
        layoutTools(width: size.width)
        drawPresentation()
    }

    private func configureHeader() {
        configureLabel(headerLabel, size: 14, weight: .semibold, color: .labelColor)
        headerIcon.symbolConfiguration = .init(pointSize: 15, weight: .medium)
        headerIcon.imageScaling = .scaleProportionallyDown
        headerIcon.setAccessibilityElement(false)
        [headerIcon, headerLabel, pageChoices, settings].forEach { content.addSubview($0) }
        pageChoices.wantsLayer = true
        pageChoices.layer?.backgroundColor = NSColor.white.withAlphaComponent(0.07).cgColor
        pageChoices.layer?.cornerCurve = .continuous
        pageChoices.layer?.cornerRadius = 10
        pageChoices.setAccessibilityElement(true)
        pageChoices.setAccessibilityRole(.radioGroup)
        pageChoices.setAccessibilityLabel("선반 보기")
        for control in [trayPage, codexPage, toolsPage] {
            pageChoices.addSubview(control)
            control.setAccessibilityRole(.radioButton)
            control.moveSelection = { [weak self] in self?.movePage(by: $0) }
        }
    }

    private func configureCodex() {
        codexContent.wantsLayer = true
        content.addSubview(codexContent)
        codexContent.addSubview(codexDetails)
        codexContent.addSubview(codexStatus)
        configureLabel(timestamp, size: 11, color: .secondaryLabelColor)
        configureLabel(codexMessage, size: 12, color: .secondaryLabelColor)
        statusIcon.symbolConfiguration = .init(pointSize: 15, weight: .medium)
        statusIcon.contentTintColor = .secondaryLabelColor
        statusIcon.imageScaling = .scaleProportionallyDown
        statusIcon.setAccessibilityElement(false)
        [fiveHour, weekly, timestamp].forEach { codexDetails.addSubview($0) }
        [statusIcon, codexMessage].forEach { codexStatus.addSubview($0) }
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
        [trayRow, noteButton].forEach { trayContent.addSubview($0) }
        [trayCount, traySubtitle, pasteFiles, openTray].forEach { trayRow.addSubview($0) }
    }

    private func configureTools() {
        toolsContent.wantsLayer = true
        content.addSubview(toolsContent)
        prompter.handler = { [weak self] in self?.onAction(.openPrompter) }
        checklist.handler = { [weak self] in self?.onAction(.openChecklist) }
        mirror.handler = { [weak self] in self?.onAction(.openMirror) }
        claude.handler = { [weak self] in self?.onAction(.openClaude) }
        antigravity.handler = { [weak self] in self?.onAction(.openAntigravity) }
        companionButtons = companions.map { companion in
            let button = ShelfControl(title: companion.title, icon: companion.symbol,
                                      label: "\(companion.title) 열기", imagePosition: .imageAbove)
            button.handler = { [weak self] in self?.onAction(companion.action) }
            return button
        }
        ([prompter, checklist, mirror] + companionButtons + [claude, antigravity]).forEach { toolsContent.addSubview($0) }
    }

    private func configureLabel(_ view: NSTextField, size: CGFloat, weight: NSFont.Weight = .regular, color: NSColor) {
        view.font = .systemFont(ofSize: size, weight: weight)
        view.textColor = color
        view.lineBreakMode = .byTruncatingTail
        view.maximumNumberOfLines = 1
    }

    private func updateCodex() {
        switch state.codex {
        case let .ready(fiveHourRemaining, weeklyRemaining, observedAt, isStale) where state.codex.hasUsage:
            codexDetails.isHidden = false
            codexStatus.isHidden = true
            fiveHour.isHidden = fiveHourRemaining == nil
            weekly.isHidden = weeklyRemaining == nil
            fiveHour.setRemaining(fiveHourRemaining)
            weekly.setRemaining(weeklyRemaining)
            let format: Date.FormatStyle = isStale ? .dateTime.month().day().hour().minute() : .dateTime.hour().minute()
            let updated = observedAt.formatted(format.locale(Locale(identifier: "ko_KR")))
            let source = state.usageSource.isEmpty ? "" : "\(state.usageSource) · "
            let status = isStale ? "\(updated) 기준 · 이전 기록" : "\(updated) 기준"
            timestamp.stringValue = source + status
            timestamp.toolTip = timestamp.stringValue
            timestamp.setAccessibilityLabel(timestamp.stringValue)
            timestamp.textColor = isStale ? .systemOrange : .secondaryLabelColor
        case .disconnected:
            setCodexStatus("아직 사용량 정보가 없습니다.", symbol: "chart.bar.xaxis")
        case .loading:
            setCodexStatus("사용량을 확인하는 중…", symbol: "ellipsis.circle")
        case .unavailable, .ready:
            setCodexStatus("사용량을 불러올 수 없습니다.", symbol: "info.circle")
        }
    }

    private func setCodexStatus(_ message: String, symbol: String) {
        codexDetails.isHidden = true
        codexStatus.isHidden = false
        statusIcon.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
        codexMessage.stringValue = message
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
        noteButton.setAccessibilityHelp(preview.isEmpty ? nil : preview)
    }

    private func layoutCodex(width: CGFloat) {
        place(codexDetails, x: 0, top: 0, width: width, height: codexContent.bounds.height)
        place(codexStatus, x: 0, top: 0, width: width, height: codexContent.bounds.height)

        let inset: CGFloat = 24
        let gap: CGFloat = 8
        let gaugeWidth = (width - inset * 2 - gap) / 2
        let gauges = [fiveHour, weekly].filter { !$0.isHidden }
        for (index, gauge) in gauges.enumerated() {
            let x = inset + CGFloat(index) * (gaugeWidth + gap)
            place(gauge, x: x, top: 2, width: gauges.count == 1 ? width - inset * 2 : gaugeWidth, height: 61)
        }
        place(timestamp, x: inset + 4, top: 69, width: width - inset * 2 - 8, height: 17)
        place(statusIcon, x: inset + 3, top: 13, width: 20, height: 21)
        place(codexMessage, x: inset + 30, top: 13, width: width - inset * 2 - 30, height: 21)
    }

    private func layoutTray(width: CGFloat) {
        place(trayRow, x: 23, top: 4, width: width - 46, height: 43)
        let countWidth = min(80, max(25, ceil(trayCount.intrinsicContentSize.width) + 4))
        place(trayCount, x: 13, top: 6, width: countWidth, height: 31)
        place(traySubtitle, x: 20 + countWidth, top: 13, width: trayRow.bounds.width - 96 - countWidth, height: 18)
        place(pasteFiles, x: trayRow.bounds.width - 69, top: 6, width: 32, height: 31)
        place(openTray, x: trayRow.bounds.width - 36, top: 6, width: 32, height: 31)
        place(noteButton, x: 24, top: 51, width: width - 48, height: 30)
    }

    private func layoutTools(width: CGFloat) {
        let inset: CGFloat = 24
        let available = width - inset * 2
        let gap: CGFloat = 8
        let primaryWidth = (available - gap * 2) / 3
        for (index, button) in [prompter, checklist, mirror].enumerated() {
            let x = inset + CGFloat(index) * (primaryWidth + gap)
            place(button, x: x, top: 2, width: primaryWidth, height: 37)
        }

        let buttons = availableCompanions
        let columns = (buttons.count + 1) / 2
        let companionWidth = available / CGFloat(columns)
        let rows = [buttons.prefix(columns), buttons.dropFirst(columns)]
        for (row, controls) in rows.enumerated() {
            let rowX = (width - CGFloat(controls.count) * companionWidth) / 2
            let top = 46 + CGFloat(row) * 50
            for (index, button) in controls.enumerated() {
                place(button, x: rowX + CGFloat(index) * companionWidth, top: top, width: companionWidth, height: 44)
            }
        }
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
    private let caption: NSTextField
    private let unit = NSTextField(labelWithString: "남은 한도")
    private let value = NSTextField(labelWithString: "")
    private let track = CALayer()
    private let fill = CALayer()
    private var fraction: CGFloat = 0

    init(period: String) {
        caption = NSTextField(labelWithString: period)
        super.init(frame: .zero)
        wantsLayer = true
        layer?.backgroundColor = NSColor.white.withAlphaComponent(0.08).cgColor
        layer?.cornerRadius = 13
        layer?.cornerCurve = .continuous
        caption.font = .systemFont(ofSize: 12, weight: .semibold)
        unit.font = .systemFont(ofSize: 10, weight: .medium)
        unit.textColor = .secondaryLabelColor
        value.font = .monospacedDigitSystemFont(ofSize: 24, weight: .semibold)
        value.alignment = .right
        track.backgroundColor = NSColor.white.withAlphaComponent(0.17).cgColor
        track.cornerRadius = 2
        fill.cornerRadius = 2
        layer?.addSublayer(track)
        track.addSublayer(fill)
        for label in [caption, unit, value] {
            label.setAccessibilityElement(false)
            addSubview(label)
        }
        setAccessibilityElement(true)
        setAccessibilityRole(.progressIndicator)
        setAccessibilityLabel("\(period) 남은 한도")
        setAccessibilityMinValue(0)
        setAccessibilityMaxValue(100)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    func setRemaining(_ remaining: Int?) {
        let percent = remaining.map { min(100, max(0, $0)) }
        fraction = CGFloat(percent ?? 0) / 100
        value.stringValue = percent.map { "\($0)%" } ?? ""
        let meterColor: NSColor = fraction < 0.1 ? .systemRed : fraction < 0.25 ? .systemOrange : .systemTeal
        fill.backgroundColor = meterColor.cgColor
        setAccessibilityValue(percent.map { NSNumber(value: $0) })
        needsLayout = true
    }

    override func layout() {
        super.layout()
        let inset: CGFloat = 12
        let valueWidth: CGFloat = 74
        let textWidth = bounds.width - inset * 2 - valueWidth
        place(caption, x: inset, top: 9, width: textWidth, height: 17)
        place(unit, x: inset, top: 27, width: textWidth, height: 13)
        place(value, x: bounds.width - inset - valueWidth, top: 10, width: valueWidth, height: 31)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        track.frame = NSRect(x: inset + 2, y: 11, width: max(0, bounds.width - inset * 2 - 4), height: 4)
        fill.isHidden = fraction == 0
        fill.frame = NSRect(x: 0, y: 0, width: track.bounds.width * fraction, height: 4)
        CATransaction.commit()
    }
}

@MainActor
private final class ShelfControl: NSButton {
    var handler: (() -> Void)?
    var moveSelection: ((Int) -> Void)?
    var selected = false { didSet { drawChrome() } }
    private var hovered = false
    private var tracking: NSTrackingArea?
    private let white = NSColor.white
    private let hasBackground: Bool

    init(title: String = "", icon: String, label: String, imagePosition: NSControl.ImagePosition? = nil,
         hasBackground: Bool = false) {
        self.hasBackground = hasBackground
        super.init(frame: .zero)
        self.title = title
        self.imagePosition = imagePosition ?? (title.isEmpty ? .imageOnly : .imageLeading)
        alignment = title.isEmpty || imagePosition == .imageAbove || hasBackground ? .center : .left
        font = .systemFont(ofSize: 12, weight: .medium)
        isBordered = false
        focusRingType = .default
        image = NSImage(systemSymbolName: icon, accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: imagePosition == .imageAbove ? 16 : 13, weight: .medium))
        imageHugsTitle = imagePosition != .imageAbove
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

    override var acceptsFirstResponder: Bool { isEnabled }

    override var canBecomeKeyView: Bool { isEnabled && window != nil && !isHiddenOrHasHiddenAncestor }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func keyDown(with event: NSEvent) {
        if let moveSelection {
            switch event.specialKey {
            case .leftArrow: moveSelection(-1); return
            case .rightArrow: moveSelection(1); return
            default: break
            }
        }
        super.keyDown(with: event)
    }

    override var focusRingMaskBounds: NSRect { bounds }

    override func drawFocusRingMask() {
        NSBezierPath(roundedRect: bounds.insetBy(dx: 2, dy: 2), xRadius: 8, yRadius: 8).fill()
    }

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
        let background: CGFloat = isHighlighted ? 0.23 : hovered ? 0.16 : selected ? 0.16 : 0.08
        layer?.backgroundColor = showsHighlight || hasBackground ? white.withAlphaComponent(background).cgColor : nil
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
