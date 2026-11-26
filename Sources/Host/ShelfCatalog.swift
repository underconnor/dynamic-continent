import AppKit

enum ShelfCatalogKind: Equatable {
    case tools, widgets, toolFinder

    var title: String {
        switch self {
        case .tools: DCText("도구 추가")
        case .widgets: DCText("위젯 추가")
        case .toolFinder: DCText("도구 찾기")
        }
    }

    var symbol: String {
        switch self {
        case .tools: "square.grid.2x2"
        case .widgets: "widget.small"
        case .toolFinder: "magnifyingglass"
        }
    }

    var searchLabel: String { self == .widgets ? DCText("위젯 검색") : DCText("도구 검색") }

    func entries(in state: NotchShelfState) -> [ShelfCatalogEntry] {
        switch self {
        case .tools: .tools(available: state.availableTools, saved: state.tools)
        case .widgets: .widgets(available: state.availableWidgets, saved: state.widgets, showsPhotos: state.showsPhotoWidgets)
        case .toolFinder: state.availableTools.map { .init(item: .tool($0), isAdded: false) }
        }
    }
}

enum ShelfCatalogCategory: CaseIterable {
    case productivity, capture, glance, files, utilities, intelligence, labs

    var title: String {
        switch self {
        case .productivity: DCText("생산성")
        case .capture: DCText("캡처 및 색상")
        case .glance: DCText("한눈에 보기")
        case .files: DCText("파일")
        case .utilities: DCText("유틸리티")
        case .intelligence: DCText("AI 및 언어")
        case .labs: DCText("실험실")
        }
    }
}

enum ShelfCatalogItem: Equatable {
    case tool(NotchShelfTool)
    case widget(NotchShelfWidget)
    case worldClock
    case photo

    var title: String {
        switch self {
        case .tool(let tool): tool.title
        case .widget(let widget): widget.title
        case .worldClock: DCText("세계 시계")
        case .photo: DCText("사진")
        }
    }

    var symbol: String {
        switch self {
        case .tool(let tool): tool.symbol
        case .widget(let widget): widget.symbol
        case .worldClock: "globe"
        case .photo: "photo"
        }
    }

    var identifier: String {
        switch self {
        case .tool(let tool): tool.rawValue
        case .widget(let widget): widget.rawValue
        case .worldClock: "worldClock"
        case .photo: "photo"
        }
    }

    var category: ShelfCatalogCategory {
        switch self {
        case .tool(.quickNote), .tool(.prompter), .tool(.checklist), .tool(.calendar), .tool(.reminders),
             .widget(.agenda), .widget(.quickNote), .widget(.reminders): .productivity
        case .tool(.mirror), .tool(.colorPicker), .tool(.copyLastColor),
             .tool(.screenCapture): .capture
        case .widget(.date), .widget(.clock), .widget(.weather), .widget(.aiUsage), .widget(.worldClock), .worldClock: .glance
        case .tool(.packingList), .widget(.tray), .widget(.packingList): .files
        case .tool(.shortcuts), .tool(.clock), .tool(.music), .tool(.unitConverter): .utilities
        case .tool(.translator), .tool(.askAI), .tool(.aiUsage): .intelligence
        case .tool(.map), .widget(.photo), .photo: .labs
        }
    }

    private var searchTerms: String {
        switch self {
        case .tool(.quickNote), .widget(.quickNote): "quick note memo 메모"
        case .tool(.prompter): "teleprompter script 대본 프롬프터"
        case .tool(.checklist): "task checklist 할 일 체크리스트"
        case .tool(.mirror): "camera mirror 카메라 거울"
        case .tool(.calendar), .widget(.agenda): "calendar date event schedule 일정 달력 캘린더"
        case .tool(.reminders), .widget(.reminders): "reminders tasks 알림 할 일"
        case .tool(.shortcuts): "shortcuts automation 단축어 자동화"
        case .tool(.clock), .widget(.clock): "clock time alarm 시계 시간 알람"
        case .worldClock, .widget(.worldClock): "world clock international city region time zone timezone 세계 시각 시계 세계시각 세계시계 도시 지역 시간대"
        case .photo, .widget(.photo): "photo image picture 사진 이미지 그림"
        case .tool(.music): "music audio 음악 오디오"
        case .tool(.colorPicker): "screen color picker eyedropper rgb hex 화면 색상 스포이드"
        case .tool(.copyLastColor): "copy clipboard color rgb hex 복사 클립보드 색상"
        case .tool(.unitConverter): "unit convert measurement 단위 변환"
        case .tool(.screenCapture): "screenshot screen capture screen recording record video 스크린샷 화면 캡처 화면 녹화 동영상"
        case .tool(.translator): "translate translation language 번역 언어"
        case .tool(.askAI): "question answer Apple Intelligence on-device 질문 답변 애플 인텔리전스"
        case .tool(.packingList), .widget(.packingList): "packing file checklist 보관함 파일 체크리스트"
        case .tool(.map): "maps places addresses 지도 장소 주소"
        case .widget(.tray): "tray drop files 보관함 파일"
        case .tool(.aiUsage), .widget(.aiUsage): "usage limits quota codex claude antigravity AI 사용량 한도 코덱스 클로드"
        case .widget(.weather): "weather temperature forecast 날씨 기온 예보"
        case .widget(.date): "date today 날짜 오늘"
        }
    }

    func matches(_ query: String) -> Bool {
        let text = [title, identifier, category.title, searchTerms].joined(separator: " ")
        return query.split(whereSeparator: \.isWhitespace).allSatisfy { term in
            text.range(of: term, options: [.caseInsensitive, .diacriticInsensitive], locale: DCLanguage.current.locale) != nil
        }
    }
}

struct ShelfCatalogEntry: Equatable {
    let item: ShelfCatalogItem
    let isAdded: Bool
}

extension Array where Element == ShelfCatalogEntry {
    static func tools(available: [NotchShelfTool], saved: [NotchShelfTool]) -> Self {
        NotchShelfTool.allCases.filter { available.contains($0) || saved.contains($0) }
            .map { .init(item: .tool($0), isAdded: saved.contains($0)) }
    }

    static func widgets(available: [NotchShelfWidget], saved: [NotchShelfWidget], showsPhotos: Bool = false) -> Self {
        NotchShelfWidget.allCases.filter { available.contains($0) || saved.contains($0) }
            .map { .init(item: .widget($0), isAdded: saved.contains($0)) }
            + [.init(item: .worldClock, isAdded: false)]
            + (showsPhotos ? [.init(item: .photo, isAdded: false)] : [])
    }
}

@MainActor
final class ShelfCatalogView: NSView, NSSearchFieldDelegate {
    private static let listTop: CGFloat = 42
    private static let bottomInset: CGFloat = 4
    let kind: ShelfCatalogKind
    private let search = NSSearchField()
    private let scroll = NSScrollView()
    private let list = ShelfCatalogList()
    private let empty = NSTextField(labelWithString: DCText("일치하는 항목이 없습니다."))
    private let focusesOnMount: Bool
    private var entries: [ShelfCatalogEntry]
    private var displayedQuery = ""
    private var content: [(view: NSView, height: CGFloat, gap: CGFloat)] = []
    private var rows: [ShelfCatalogRow] = []
    var onSelect: (ShelfCatalogItem) -> Void
    var onReadingSizeChange: ((NSSize) -> Void)?
    var readingSize: NSSize {
        let contentHeight = max(88, Self.listTop + documentHeight + Self.bottomInset)
        return NSSize(width: 436, height: min(388, 54 + contentHeight))
    }

    private var documentHeight: CGFloat { content.reduce(8) { $0 + $1.height + $1.gap } }

    init(kind: ShelfCatalogKind, entries: [ShelfCatalogEntry], focusesOnMount: Bool = false,
         onSelect: @escaping (ShelfCatalogItem) -> Void) {
        self.kind = kind
        self.entries = entries
        self.focusesOnMount = focusesOnMount
        self.onSelect = onSelect
        super.init(frame: .zero)
        search.placeholderString = kind.searchLabel
        search.setAccessibilityLabel(kind.searchLabel)
        search.setAccessibilityIdentifier("ShelfCatalogSearch")
        search.delegate = self
        search.sendsSearchStringImmediately = true
        search.target = self
        search.action = #selector(searchChanged)
        search.controlSize = .large
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.scrollerStyle = .overlay
        scroll.documentView = list
        empty.alignment = .center
        empty.textColor = .secondaryLabelColor
        addSubview(search)
        addSubview(scroll)
        addSubview(empty)
        rebuild(resetScroll: true)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        guard focusesOnMount, window != nil else { return }
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            window?.makeFirstResponder(search)
        }
    }

    func update(entries: [ShelfCatalogEntry]) {
        guard self.entries != entries else { return }
        self.entries = entries
        rebuild(resetScroll: false)
    }

    @objc private func searchChanged() {
        guard (search.currentEditor() as? NSTextView)?.hasMarkedText() != true else { return }
        if search.stringValue != displayedQuery { rebuild(resetScroll: true) }
    }

    func controlTextDidChange(_ notification: Notification) { searchChanged() }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy command: Selector) -> Bool {
        guard command == #selector(NSResponder.moveDown(_:)) || command == #selector(NSResponder.insertNewline(_:)),
              !textView.hasMarkedText() else { return false }
        searchChanged()
        if kind == .toolFinder && command == #selector(NSResponder.insertNewline(_:)) {
            guard !displayedQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return true }
            if rows.count == 1, let first = rows.first {
                first.performClick(nil)
                return true
            }
        }
        if let first = rows.first(where: \.isEnabled) { window?.makeFirstResponder(first) }
        return true
    }

    private func rebuild(resetScroll: Bool) {
        let previousSize = readingSize
        let rowFocus = rows.firstIndex { $0 === window?.firstResponder }
        let previousScroll = scroll.contentView.bounds.origin
        displayedQuery = search.stringValue
        let matches = entries.filter { $0.item.matches(displayedQuery) }
        content.removeAll()
        rows.removeAll()
        for category in ShelfCatalogCategory.allCases {
            let choices = matches.filter { $0.item.category == category }
            guard !choices.isEmpty else { continue }
            let heading = NSTextField(labelWithString: category.title)
            configureLabel(heading, size: 12, weight: .semibold, color: .secondaryLabelColor)
            heading.setAccessibilityRole(NSAccessibility.Role(rawValue: "AXHeading"))
            content.append((heading, 20, content.isEmpty ? 0 : 12))
            for choice in choices {
                let row = ShelfCatalogRow(entry: choice, opensTool: kind == .toolFinder)
                row.handler = { [weak self] in self?.select(choice.item) }
                row.onMove = { [weak self, weak row] offset in
                    guard let row else { return }
                    self?.moveFocus(from: row, by: offset)
                }
                rows.append(row)
                content.append((row, 34, 2))
            }
        }
        list.subviews = content.map(\.view)
        scroll.isHidden = matches.isEmpty
        empty.isHidden = !matches.isEmpty
        needsLayout = true
        layoutSubtreeIfNeeded()
        scroll.contentView.scroll(to: resetScroll ? .zero : previousScroll)
        scroll.reflectScrolledClipView(scroll.contentView)
        window?.recalculateKeyViewLoop()
        if let rowFocus, let window {
            let next: NSView? = rows.dropFirst(rowFocus).first(where: \.isEnabled)
                ?? rows.prefix(rowFocus).last(where: \.isEnabled)
            window.makeFirstResponder(next ?? search)
        }
        if previousSize != readingSize { onReadingSizeChange?(readingSize) }
    }

    private func moveFocus(from row: ShelfCatalogRow, by offset: Int) {
        let available = rows.filter(\.isEnabled)
        guard let index = available.firstIndex(where: { $0 === row }), let window else { return }
        let destination = index + offset
        if available.indices.contains(destination) {
            window.makeFirstResponder(available[destination])
        } else if destination < 0 {
            window.makeFirstResponder(search)
        }
    }

    private func select(_ item: ShelfCatalogItem) {
        guard entries.contains(where: { $0.item == item && !$0.isAdded }) else { return }
        onSelect(item)
    }

    override func layout() {
        super.layout()
        let inset: CGFloat = 8
        place(search, x: inset + 4, top: 4, width: bounds.width - 2 * (inset + 4), height: 28)
        place(scroll, x: inset, top: Self.listTop, width: bounds.width - 2 * inset,
              height: bounds.height - Self.listTop - Self.bottomInset)
        place(empty, x: inset, top: 60, width: bounds.width - 2 * inset, height: 22)
        list.setFrameSize(NSSize(width: scroll.contentSize.width, height: documentHeight))
        var top: CGFloat = 0
        for (view, height, gap) in content {
            top += gap
            let titleInset: CGFloat = view is NSTextField ? 9 : 0
            place(view, x: titleInset, top: top, width: list.bounds.width - 2 * titleInset, height: height)
            top += height
        }
    }
}

@MainActor
private final class ShelfCatalogList: NSView {
    override var isFlipped: Bool { true }
}

@MainActor
private final class ShelfCatalogRow: ShelfControl {
    private let glyph = NSImageView()
    private let name: NSTextField
    private let status: NSTextField
    private let mark = NSImageView()
    var onMove: ((Int) -> Void)?

    init(entry: ShelfCatalogEntry, opensTool: Bool) {
        name = NSTextField(labelWithString: entry.item.title)
        status = NSTextField(labelWithString: entry.isAdded ? DCText("추가됨") : "")
        let label = opensTool ? DCText("%@ 열기", entry.item.title) : DCText("%@ 추가", entry.item.title)
        super.init(label: entry.isAdded ? entry.item.title : label, style: .hero)
        setAccessibilityIdentifier(entry.item.identifier)
        if entry.isAdded { setAccessibilityValue(status.stringValue) }
        isEnabled = !entry.isAdded
        configureLabel(name, size: 13, weight: .medium, color: entry.isAdded ? .secondaryLabelColor : .labelColor)
        configureLabel(status, size: 11, weight: .medium, color: .secondaryLabelColor)
        status.alignment = .right
        glyph.image = NSImage(systemSymbolName: entry.item.symbol, accessibilityDescription: nil)
        glyph.contentTintColor = entry.isAdded ? .secondaryLabelColor : .labelColor
        let symbol = opensTool ? "chevron.forward" : entry.isAdded ? "checkmark" : "plus.circle"
        mark.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
        mark.contentTintColor = .secondaryLabelColor
        for icon in [glyph, mark] {
            icon.symbolConfiguration = .init(pointSize: 14, weight: .medium)
            icon.imageScaling = .scaleProportionallyDown
        }
        for child in [glyph, name, status, mark] {
            child.setAccessibilityElement(false)
            addSubview(child)
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func becomeFirstResponder() -> Bool {
        guard super.becomeFirstResponder() else { return false }
        scrollToVisible(bounds)
        return true
    }

    override func keyDown(with event: NSEvent) {
        let modifiers = event.modifierFlags.intersection([.command, .control, .option, .shift])
        if modifiers.isEmpty {
            switch event.specialKey {
            case .upArrow: onMove?(-1); return
            case .downArrow: onMove?(1); return
            default: break
            }
            if let key = event.charactersIgnoringModifiers, ["\r", "\u{3}", " "].contains(key) {
                if !event.isARepeat { performClick(nil) }
                return
            }
        }
        super.keyDown(with: event)
    }

    override func layout() {
        super.layout()
        place(glyph, x: 10, top: 8, width: 18, height: 18)
        let rightInset: CGFloat = isEnabled ? 34 : 83
        place(name, x: 38, top: 8, width: bounds.width - 38 - rightInset, height: 19)
        place(status, x: bounds.width - 77, top: 9, width: 45, height: 16)
        place(mark, x: bounds.width - 26, top: 9, width: 16, height: 16)
    }
}
