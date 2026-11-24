import AppKit

enum NotchShelfWidget: String, CaseIterable, Identifiable {
    case agenda, tray, quickNote, reminders, aiUsage, packingList

    static let defaultWidgets: [Self] = [.agenda, .tray, .quickNote, .reminders]
    static let maximumWidgets = allCases.count

    var id: String { rawValue }

    var title: String {
        switch self {
        case .agenda: DCText("캘린더")
        case .tray: DCText("보관함")
        case .quickNote: DCText("빠른 메모")
        case .reminders: DCText("미리 알림")
        case .aiUsage: DCText("AI 사용량")
        case .packingList: DCText("보관함 체크리스트")
        }
    }

    var symbol: String {
        switch self {
        case .agenda: "calendar"
        case .tray: "tray"
        case .quickNote: "square.and.pencil"
        case .reminders: "list.bullet.circle"
        case .aiUsage: "gauge.with.dots.needle.67percent"
        case .packingList: "list.bullet.clipboard"
        }
    }
}

struct NotchShelfWidgetContent: Equatable {
    let title: String
    var subtitle: String? = nil
}

@MainActor
final class NotchShelfDashboard: NSView {
    static let widgetPasteboardType = NSPasteboard.PasteboardType("kr.flyjung.DynamicContinent.shelf-widget")
    private static let gridGap: CGFloat = 8
    private static let toolbarHeight: CGFloat = 24
    private let tiles = Dictionary(uniqueKeysWithValues: NotchShelfWidget.allCases.map { ($0, ShelfWidgetTile(widget: $0)) })
    private let edit = ShelfControl(title: DCText("위젯 편집"), style: .link, trailingSymbol: "slider.horizontal.3")
    private let add = ShelfControl(title: DCText("위젯 추가"), icon: "plus")
    private let empty = NSTextField(labelWithString: DCText("표시할 위젯이 없습니다."))
    private let dragHint = NSTextField(labelWithString: DCText("끌어서 위젯 순서 변경"))
    private var state = NotchShelfState()
    private var editing = false
    private var menuTracking = false
    fileprivate var dragTracking = false
    private var highlightedWidget: NotchShelfWidget? {
        didSet {
            if let oldValue { tiles[oldValue]?.dropTarget = false }
            if let highlightedWidget { tiles[highlightedWidget]?.dropTarget = true }
        }
    }

    var onOpen: ((NotchShelfWidget) -> Void)?
    var onChange: (([NotchShelfWidget]) -> Void)?
    var onControlsChanged: (() -> Void)?
    var isTracking: Bool { menuTracking || dragTracking }

    init() {
        super.init(frame: .zero)
        wantsLayer = true
        setAccessibilityElement(true)
        setAccessibilityRole(.group)
        setAccessibilityLabel(DCText("대시보드 위젯"))
        configureLabel(empty, size: 13, color: .secondaryLabelColor)
        configureLabel(dragHint, size: 11, color: .secondaryLabelColor)
        empty.alignment = .center
        add.setAccessibilityRole(.menuButton)
        add.handler = { [weak self] in self?.showAddMenu() }
        edit.handler = { [weak self] in
            guard let self else { return }
            setEditing(!editing)
        }
        for tile in tiles.values {
            tile.attach(to: self) { [weak self] in self?.dragTracking = $0 }
            tile.handler = { [weak self, weak tile] in
                guard let self, let tile else { return }
                if editing { showWidgetMenu(tile) } else { onOpen?(tile.widget) }
            }
            addSubview(tile)
        }
        [empty, dragHint, add, edit].forEach { addSubview($0) }
        registerForDraggedTypes([Self.widgetPasteboardType])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    static func height(for state: NotchShelfState) -> CGFloat {
        gridHeight(for: state) + toolbarHeight
    }

    private static func gridHeight(for state: NotchShelfState) -> CGFloat {
        let rows = max(1, (state.visibleWidgets.count + 1) / 2)
        return CGFloat(rows) * tileHeight(for: state.density) + CGFloat(rows - 1) * gridGap
    }

    private static func tileHeight(for density: NotchShelfDensity) -> CGFloat { density == .compact ? 62 : 66 }

    var keyControls: [ShelfControl] { state.visibleWidgets.compactMap { tiles[$0] } + [add, edit] }

    func update(state: NotchShelfState) {
        self.state = state
        let visible = state.visibleWidgets
        let ordered = visible + NotchShelfWidget.allCases.filter { !visible.contains($0) }
        for (widget, tile) in tiles {
            tile.isHidden = !visible.contains(widget)
            tile.setContent(state.widgetContent[widget] ?? placeholder(for: widget))
        }
        let arranged = ordered.compactMap { tiles[$0] } + [empty, dragHint, add, edit]
        if subviews != arranged { subviews = arranged }
        empty.isHidden = !visible.isEmpty
        updateToolbar()
        needsLayout = true
    }

    func endEditing() {
        if editing { setEditing(false) }
    }

    func applyPalette(accent: NSColor, dark: Bool) {
        edit.applyPalette(accent: accent, dark: dark)
        add.applyPalette(accent: accent, dark: dark)
        for tile in tiles.values { tile.applyWidgetPalette(accent: accent, dark: dark) }
    }

    private func setEditing(_ editing: Bool) {
        self.editing = editing
        for tile in tiles.values {
            tile.editing = editing
            tile.moveSelection = editing ? { [weak self, weak tile] offset in
                guard let self, let tile else { return }
                move(tile.widget, by: offset)
            } : nil
        }
        updateToolbar()
        onControlsChanged?()
        needsLayout = true
    }

    private func updateToolbar() {
        let available = state.availableWidgets.filter { !state.widgets.contains($0) }
        add.isHidden = !editing || available.isEmpty
        dragHint.isHidden = !editing || state.visibleWidgets.count < 2
        edit.setLinkTitle(editing ? DCText("완료") : DCText("위젯 편집"),
                          label: editing ? DCText("위젯 편집 완료") : DCText("위젯 편집"))
    }

    private func placeholder(for widget: NotchShelfWidget) -> NotchShelfWidgetContent {
        switch widget {
        case .agenda:
            .init(title: Date.now.formatted(.dateTime.weekday(.abbreviated).month().day().locale(DCLanguage.current.locale)))
        case .tray:
            .init(title: localizedNotchFileCount(max(0, state.trayCount)))
        case .quickNote:
            .init(title: DCText("메모가 비어 있습니다."))
        case .reminders:
            .init(title: DCText("미리 알림 열기"))
        case .aiUsage:
            .init(title: DCText("남은 한도 보기"))
        case .packingList:
            .init(title: DCText("체크리스트 열기"))
        }
    }

    override func layout() {
        super.layout()
        let width = bounds.width
        let gap = Self.gridGap
        let tileWidth = max(0, (width - gap) / 2)
        let tileHeight = Self.tileHeight(for: state.density)
        for (index, widget) in state.visibleWidgets.enumerated() {
            guard let tile = tiles[widget] else { continue }
            place(tile, x: CGFloat(index % 2) * (tileWidth + gap), top: CGFloat(index / 2) * (tileHeight + gap),
                  width: tileWidth, height: tileHeight)
        }
        place(empty, x: 6, top: (tileHeight - 19) / 2, width: width - 12, height: 19)
        let top = Self.gridHeight(for: state) + 3
        place(add, x: 0, top: top, width: 109, height: 21)
        let hintX: CGFloat = add.isHidden ? 3 : 111
        place(dragHint, x: hintX, top: top + 3, width: width - 116 - hintX, height: 16)
        place(edit, x: width - 115, top: top, width: 115, height: 21)
    }

    private func showAddMenu() {
        let menu = makeMenu(title: DCText("위젯 추가"))
        for widget in state.availableWidgets where !state.widgets.contains(widget) {
            let item = NSMenuItem(title: widget.title, action: #selector(addWidget(_:)), keyEquivalent: "")
            item.image = NSImage(systemSymbolName: widget.symbol, accessibilityDescription: nil)
            item.target = self
            item.representedObject = widget.rawValue
            menu.addItem(item)
        }
        show(menu, for: add)
    }

    private func showWidgetMenu(_ tile: ShelfWidgetTile) {
        let menu = makeMenu(title: tile.widget.title)
        guard let index = state.visibleWidgets.firstIndex(of: tile.widget) else { return }
        if index > 0 { addCommand(DCText("위젯 앞으로 이동"), tag: -1, widget: tile.widget, to: menu) }
        if index < state.visibleWidgets.count - 1 { addCommand(DCText("위젯 뒤로 이동"), tag: 1, widget: tile.widget, to: menu) }
        if !menu.items.isEmpty { menu.addItem(.separator()) }
        addCommand(DCText("위젯 제거"), tag: 0, widget: tile.widget, to: menu)
        show(menu, for: tile)
    }

    private func addCommand(_ title: String, tag: Int, widget: NotchShelfWidget, to menu: NSMenu) {
        let item = NSMenuItem(title: title, action: #selector(editWidget(_:)), keyEquivalent: "")
        item.target = self
        item.tag = tag
        item.representedObject = widget.rawValue
        menu.addItem(item)
    }

    private func makeMenu(title: String) -> NSMenu {
        let menu = NSMenu(title: title)
        menu.appearance = effectiveAppearance
        return menu
    }

    private func show(_ menu: NSMenu, for control: ShelfControl) {
        guard !menu.items.isEmpty else { return }
        menuTracking = true
        defer { menuTracking = false }
        let y = control.isFlipped ? control.bounds.maxY : control.bounds.minY
        menu.popUp(positioning: nil, at: NSPoint(x: 4, y: y), in: control)
    }

    @objc private func addWidget(_ sender: NSMenuItem) {
        guard let rawValue = sender.representedObject as? String, let widget = NotchShelfWidget(rawValue: rawValue),
              state.availableWidgets.contains(widget), !state.widgets.contains(widget) else { return }
        onChange?(NotchShelfPreferences.validWidgets(state.widgets + [widget]))
    }

    @objc private func editWidget(_ sender: NSMenuItem) {
        guard let rawValue = sender.representedObject as? String, let widget = NotchShelfWidget(rawValue: rawValue),
              editing && state.visibleWidgets.contains(widget) else { return }
        if sender.tag == 0 {
            onChange?(state.widgets.filter { $0 != widget })
        } else {
            move(widget, by: sender.tag)
        }
    }

    private func move(_ widget: NotchShelfWidget, by offset: Int) {
        let order = state.visibleWidgets
        guard let index = order.firstIndex(of: widget), order.indices.contains(index + offset) else { return }
        move(widget, to: order[index + offset])
    }

    private func move(_ widget: NotchShelfWidget, to target: NotchShelfWidget) {
        guard editing, let order = NotchShelfPreferences.reordered(
            NotchShelfPreferences.validWidgets(state.widgets), visible: state.visibleWidgets, moving: widget, to: target
        ) else { return }
        onChange?(order)
    }

    private func dragPair(_ info: any NSDraggingInfo) -> (source: NotchShelfWidget, target: NotchShelfWidget)? {
        guard editing, let raw = ShelfBoardDragHandle.identifier(from: info, in: self, type: Self.widgetPasteboardType),
              let source = NotchShelfWidget(rawValue: raw) else { return nil }
        let point = convert(info.draggingLocation, from: nil)
        guard let target = state.visibleWidgets.first(where: { tiles[$0]?.frame.contains(point) == true }),
              target != source else { return nil }
        return (source, target)
    }

    override func draggingEntered(_ sender: any NSDraggingInfo) -> NSDragOperation { draggingUpdated(sender) }

    override func draggingUpdated(_ sender: any NSDraggingInfo) -> NSDragOperation {
        highlightedWidget = dragPair(sender)?.target
        return highlightedWidget == nil ? [] : .move
    }

    override func draggingExited(_ sender: (any NSDraggingInfo)?) { highlightedWidget = nil }

    override func prepareForDragOperation(_ sender: any NSDraggingInfo) -> Bool { dragPair(sender) != nil }

    override func performDragOperation(_ sender: any NSDraggingInfo) -> Bool {
        defer { highlightedWidget = nil }
        guard let pair = dragPair(sender) else { return false }
        move(pair.source, to: pair.target)
        return true
    }
}

@MainActor
private final class ShelfWidgetTile: ShelfControl {
    let widget: NotchShelfWidget
    private let symbol = NSImageView()
    private let caption: NSTextField
    private let value: NSTextField
    private let subtitle = NSTextField(labelWithString: "")
    private let drag: ShelfBoardDragHandle
    private let editMark = NSImageView()
    private var widgetAccent = NSColor.controlAccentColor
    var editing = false {
        didSet {
            setAccessibilityRole(editing ? .menuButton : .button)
            drag.isHidden = !editing
            editMark.isHidden = !editing
            value.textColor = editing ? .secondaryLabelColor : .labelColor
            updateBorder()
            needsLayout = true
        }
    }
    var dropTarget = false { didSet { updateBorder() } }

    init(widget: NotchShelfWidget) {
        self.widget = widget
        drag = ShelfBoardDragHandle(identifier: widget.rawValue, type: NotchShelfDashboard.widgetPasteboardType)
        caption = NSTextField(labelWithString: widget.title)
        value = widget == .quickNote ? NSTextField(wrappingLabelWithString: "") : NSTextField(labelWithString: "")
        super.init(label: DCText("%@ 위젯", widget.title), style: .hero)
        symbol.image = NSImage(systemSymbolName: widget.symbol, accessibilityDescription: nil)
        symbol.symbolConfiguration = .init(pointSize: 12, weight: .medium)
        symbol.imageScaling = .scaleProportionallyDown
        editMark.image = NSImage(systemSymbolName: "ellipsis.circle", accessibilityDescription: nil)
        editMark.symbolConfiguration = .init(pointSize: 11, weight: .medium)
        editMark.contentTintColor = .secondaryLabelColor
        editMark.imageScaling = .scaleProportionallyDown
        editMark.isHidden = true
        configureLabel(caption, size: 11, weight: .medium, color: .secondaryLabelColor)
        configureLabel(value, size: widget == .quickNote ? 13 : 14, weight: .semibold)
        configureLabel(subtitle, size: 11, color: .secondaryLabelColor)
        for child in [symbol, caption, value, subtitle, editMark, drag] {
            child.setAccessibilityElement(false)
            addSubview(child)
        }
        drag.tile = self
        drag.isHidden = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    func attach(to board: NSView, onTracking: @escaping (Bool) -> Void) {
        drag.board = board
        drag.onTracking = onTracking
    }

    func setContent(_ content: NotchShelfWidgetContent) {
        value.stringValue = content.title
        subtitle.stringValue = content.subtitle ?? ""
        subtitle.isHidden = content.subtitle?.isEmpty != false
        let multilineNote = widget == .quickNote && subtitle.isHidden
        value.maximumNumberOfLines = multilineNote ? 2 : 1
        value.cell?.wraps = multilineNote
        value.cell?.usesSingleLineMode = !multilineNote
        value.lineBreakMode = multilineNote ? .byWordWrapping : .byTruncatingTail
        let text = [content.title, content.subtitle ?? ""].filter { !$0.isEmpty }.joined(separator: " · ")
        setAccessibilityValue(text)
        toolTip = widget.title + " · " + text
        needsLayout = true
    }

    func applyWidgetPalette(accent: NSColor, dark: Bool) {
        widgetAccent = accent
        applyPalette(accent: accent, dark: dark)
        symbol.contentTintColor = accent
        updateBorder()
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        guard super.hitTest(point) != nil else { return nil }
        return editing ? drag : self
    }

    override func layout() {
        super.layout()
        let multilineNote = widget == .quickNote && subtitle.isHidden
        let top: CGFloat = 8
        place(symbol, x: 11, top: top, width: 14, height: 14)
        place(caption, x: 31, top: top - 1, width: bounds.width - (editing ? 56 : 41), height: 16)
        place(editMark, x: bounds.width - 25, top: top, width: 14, height: 14)
        place(value, x: 10, top: top + 18, width: bounds.width - 20, height: multilineNote ? 35 : 19)
        place(subtitle, x: 10, top: top + 37, width: bounds.width - 20, height: 15)
        drag.frame = bounds
    }

    private func updateBorder() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer?.borderWidth = dropTarget ? 2 : editing ? 1 : 0
        layer?.borderColor = widgetAccent.withAlphaComponent(dropTarget ? 1 : 0.45).cgColor
        CATransaction.commit()
    }
}

@MainActor
final class ShelfBoardDragHandle: NSView, NSDraggingSource {
    weak var tile: ShelfControl?
    weak var board: NSView?
    var onTracking: ((Bool) -> Void)?
    private let dragIdentifier: String
    private let type: NSPasteboard.PasteboardType
    private var start: NSPoint?

    init(identifier: String, type: NSPasteboard.PasteboardType) {
        dragIdentifier = identifier
        self.type = type
        super.init(frame: .zero)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    static func identifier(from info: any NSDraggingInfo, in board: NSView, type: NSPasteboard.PasteboardType) -> String? {
        guard let source = info.draggingSource as? Self, source.board === board, source.type == type,
              info.draggingPasteboard.string(forType: type) == source.dragIdentifier else { return nil }
        return source.dragIdentifier
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func mouseDown(with event: NSEvent) {
        start = event.locationInWindow
        if let tile { window?.makeFirstResponder(tile) }
    }

    override func mouseUp(with event: NSEvent) {
        defer { start = nil }
        guard start != nil, bounds.contains(convert(event.locationInWindow, from: nil)) else { return }
        tile?.performClick(nil)
    }

    override func mouseDragged(with event: NSEvent) {
        guard let start, let tile, board != nil else { return }
        let point = event.locationInWindow
        guard hypot(point.x - start.x, point.y - start.y) >= 4,
              let bitmap = tile.bitmapImageRepForCachingDisplay(in: tile.bounds) else { return }
        self.start = nil
        tile.cacheDisplay(in: tile.bounds, to: bitmap)
        let image = NSImage(size: tile.bounds.size)
        image.addRepresentation(bitmap)
        let pasteboard = NSPasteboardItem()
        pasteboard.setString(dragIdentifier, forType: type)
        let item = NSDraggingItem(pasteboardWriter: pasteboard)
        item.setDraggingFrame(bounds, contents: image)
        onTracking?(true)
        let session = beginDraggingSession(with: [item], event: event, source: self)
        session.animatesToStartingPositionsOnCancelOrFail = true
    }

    func draggingSession(_ session: NSDraggingSession,
                         sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
        context == .withinApplication ? .move : []
    }

    func draggingSession(_ session: NSDraggingSession, endedAt screenPoint: NSPoint, operation: NSDragOperation) {
        onTracking?(false)
    }
}
