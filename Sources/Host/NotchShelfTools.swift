import AppKit

@MainActor
final class NotchShelfTools: NSView {
    static let pasteboardType = NSPasteboard.PasteboardType("kr.flyjung.DynamicContinent.shelf-tool")
    fileprivate static let columns = 3
    private static let gridGap: CGFloat = 7
    private static let toolbarHeight: CGFloat = 24

    private let tiles = Dictionary(uniqueKeysWithValues: NotchShelfTool.allCases.map { ($0, ShelfToolTile(tool: $0)) })
    private let removeButtons = Dictionary(uniqueKeysWithValues: NotchShelfTool.allCases.map { tool in
        (tool, ShelfControl(icon: "minus.circle", label: DCText("%@ 도구 제거", tool.title)))
    })
    private let edit = ShelfControl(title: DCText("도구 편집"), style: .link)
    private let add = ShelfControl(title: DCText("도구 추가"), icon: "plus")
    private let empty = NSTextField(labelWithString: DCText("표시할 도구가 없습니다."))
    private let dragHint = NSTextField(labelWithString: DCText("끌어서 순서 변경"))
    private var state = NotchShelfState()
    private var editing = false
    private var menuTracking = false
    private var dragTracking = false
    private var dropTarget: NotchShelfTool? {
        didSet {
            if let oldValue { tiles[oldValue]?.dropTarget = false }
            if let dropTarget { tiles[dropTarget]?.dropTarget = true }
        }
    }

    var onAction: ((NotchShelfAction) -> Void)?
    var onControlsChanged: (() -> Void)?
    var keyControls: [ShelfControl] { controls(for: state.visibleTools) + [add, edit] }
    var isTracking: Bool { menuTracking || dragTracking }

    init() {
        super.init(frame: .zero)
        wantsLayer = true
        setAccessibilityElement(true)
        setAccessibilityRole(.group)
        setAccessibilityLabel(DCText("도구 편집판"))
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
                if editing { showEditMenu(tile) } else { onAction?(tile.tool.action) }
            }
            addSubview(tile)
        }
        for (tool, remove) in removeButtons {
            remove.handler = { [weak self] in self?.removeTool(tool) }
            addSubview(remove)
        }
        [empty, dragHint, add, edit].forEach { addSubview($0) }
        registerForDraggedTypes([Self.pasteboardType])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    static var maximumHeight: CGFloat {
        gridHeight(toolCount: NotchShelfTool.allCases.count, density: .comfortable) + toolbarHeight
    }

    static func height(for state: NotchShelfState) -> CGFloat {
        gridHeight(toolCount: state.visibleTools.count, density: state.density) + toolbarHeight
    }

    private static func tileHeight(for density: NotchShelfDensity) -> CGFloat { density == .compact ? 64 : 68 }

    private static func gridHeight(toolCount: Int, density: NotchShelfDensity) -> CGFloat {
        guard toolCount > 0 else { return 33 }
        let rows = (toolCount + columns - 1) / columns
        return CGFloat(rows) * tileHeight(for: density) + CGFloat(rows - 1) * gridGap
    }

    func update(state: NotchShelfState) {
        self.state = state
        let shown = state.visibleTools
        for (tool, tile) in tiles { tile.isHidden = !shown.contains(tool) }
        tiles[.copyLastColor]?.updateColor(state.lastSampledColor)
        let arranged: [NSView] = controls(for: shown + NotchShelfTool.allCases.filter { !shown.contains($0) })
            + [empty, dragHint, add, edit]
        if subviews != arranged { subviews = arranged }
        empty.isHidden = !shown.isEmpty
        updateRemoveButtons()
        updateToolbar()
        needsLayout = true
    }

    func endEditing() {
        if editing { setEditing(false) }
    }

    func applyPalette(accent: NSColor, dark: Bool) {
        edit.applyPalette(accent: accent, dark: dark)
        add.applyPalette(accent: accent, dark: dark)
        for tile in tiles.values { tile.applyTilePalette(accent: accent, dark: dark) }
        for button in removeButtons.values { button.applyPalette(accent: accent, dark: dark) }
    }

    override func layout() {
        super.layout()
        let width = bounds.width
        let gap = Self.gridGap
        let widthPerColumn = (width - CGFloat(Self.columns - 1) * gap) / CGFloat(Self.columns)
        let tileHeight = Self.tileHeight(for: state.density)
        let tools = state.visibleTools
        for (index, tool) in tools.enumerated() {
            guard let tile = tiles[tool] else { continue }
            let x = CGFloat(index % Self.columns) * (widthPerColumn + gap)
            let top = CGFloat(index / Self.columns) * (tileHeight + gap)
            place(tile, x: x, top: top, width: widthPerColumn, height: tileHeight)
            if let remove = removeButtons[tool] {
                place(remove, x: x + widthPerColumn - 28, top: top + 3, width: 24, height: 24)
            }
        }
        place(empty, x: 6, top: 7, width: width - 12, height: 19)
        let top = Self.gridHeight(toolCount: tools.count, density: state.density) + 3
        let addX: CGFloat = tools.isEmpty && !editing ? (width - 100) / 2 : 0
        place(add, x: addX, top: top, width: 100, height: 21)
        let hintX: CGFloat = add.isHidden ? 3 : 103
        place(dragHint, x: hintX, top: top + 3, width: width - 112 - hintX, height: 16)
        place(edit, x: width - 110, top: top, width: 110, height: 21)
    }

    private var addableTools: [NotchShelfTool] {
        state.availableTools.filter { !state.tools.contains($0) }
    }

    private func controls(for tools: [NotchShelfTool]) -> [ShelfControl] {
        tools.flatMap { [tiles[$0], removeButtons[$0]].compactMap { $0 } }
    }

    private func updateRemoveButtons() {
        let visible = state.visibleTools
        for (tool, button) in removeButtons { button.isHidden = !editing || !visible.contains(tool) }
    }

    private func updateToolbar() {
        add.isHidden = addableTools.isEmpty || (!editing && !state.visibleTools.isEmpty)
        edit.isHidden = !editing && state.visibleTools.isEmpty
        dragHint.isHidden = !editing || state.visibleTools.count < 2
        edit.setLinkTitle(editing ? DCText("완료") : DCText("도구 편집"),
                          label: editing ? DCText("도구 편집 완료") : DCText("도구 편집"))
    }

    private func setEditing(_ editing: Bool) {
        self.editing = editing
        for tile in tiles.values {
            tile.editing = editing
            tile.moveSelection = editing ? { [weak self, weak tile] offset in
                guard let self, let tile else { return }
                move(tile.tool, by: offset)
            } : nil
        }
        updateRemoveButtons()
        updateToolbar()
        onControlsChanged?()
        needsLayout = true
    }

    private func showAddMenu() {
        let menu = NSMenu(title: DCText("도구 추가"))
        for tool in addableTools {
            let item = NSMenuItem(title: tool.title, action: #selector(addTool(_:)), keyEquivalent: "")
            item.image = NSImage(systemSymbolName: tool.symbol, accessibilityDescription: nil)
            item.target = self
            item.representedObject = tool.rawValue
            menu.addItem(item)
        }
        show(menu, for: add)
    }

    private func showEditMenu(_ tile: ShelfToolTile) {
        let menu = NSMenu(title: tile.tool.title)
        let list = state.visibleTools
        guard let index = list.firstIndex(of: tile.tool) else { return }
        if index > 0 { addCommand(DCText("도구 앞으로 이동"), tag: -1, tool: tile.tool, to: menu) }
        if index < list.count - 1 { addCommand(DCText("도구 뒤로 이동"), tag: 1, tool: tile.tool, to: menu) }
        if !menu.items.isEmpty { menu.addItem(.separator()) }
        addCommand(DCText("도구 제거"), tag: 0, tool: tile.tool, to: menu)
        show(menu, for: tile)
    }

    private func addCommand(_ title: String, tag: Int, tool: NotchShelfTool, to menu: NSMenu) {
        let item = NSMenuItem(title: title, action: #selector(editTool(_:)), keyEquivalent: "")
        item.target = self
        item.tag = tag
        item.representedObject = tool.rawValue
        menu.addItem(item)
    }

    private func show(_ menu: NSMenu, for control: ShelfControl) {
        guard !menu.items.isEmpty else { return }
        menu.appearance = effectiveAppearance
        menuTracking = true
        defer { menuTracking = false }
        let y = control.isFlipped ? control.bounds.maxY : control.bounds.minY
        menu.popUp(positioning: nil, at: NSPoint(x: 4, y: y), in: control)
    }

    @objc private func addTool(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String, let tool = NotchShelfTool(rawValue: raw),
              addableTools.contains(tool) else { return }
        onAction?(.setTools(NotchShelfPreferences.validTools(state.tools + [tool])))
    }

    @objc private func editTool(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String, let tool = NotchShelfTool(rawValue: raw),
              editing && state.visibleTools.contains(tool) else { return }
        if sender.tag == 0 {
            removeTool(tool)
        } else {
            move(tool, by: sender.tag)
        }
    }

    private func removeTool(_ tool: NotchShelfTool) {
        let visible = state.visibleTools
        guard editing, let index = visible.firstIndex(of: tool) else { return }
        if let window, let focus = window.firstResponder,
           focus === tiles[tool] || focus === removeButtons[tool] {
            let next = visible.indices.contains(index + 1) ? index + 1 : index - 1
            window.makeFirstResponder(visible.indices.contains(next) ? tiles[visible[next]] : edit)
        }
        onAction?(.setTools(state.tools.filter { $0 != tool }))
    }

    private func move(_ tool: NotchShelfTool, by offset: Int) {
        let visible = state.visibleTools
        guard let index = visible.firstIndex(of: tool), visible.indices.contains(index + offset) else { return }
        move(tool, to: visible[index + offset])
    }

    private func move(_ tool: NotchShelfTool, to target: NotchShelfTool) {
        guard editing, let updated = NotchShelfPreferences.reordered(
            NotchShelfPreferences.validTools(state.tools), visible: state.visibleTools, moving: tool, to: target
        ) else { return }
        onAction?(.setTools(updated))
    }

    private func dragPair(_ info: any NSDraggingInfo) -> (source: NotchShelfTool, target: NotchShelfTool)? {
        guard editing, let raw = ShelfBoardDragHandle.identifier(from: info, in: self, type: Self.pasteboardType),
              let source = NotchShelfTool(rawValue: raw) else { return nil }
        let point = convert(info.draggingLocation, from: nil)
        guard let target = state.visibleTools.first(where: { tiles[$0]?.frame.contains(point) == true }),
              source != target else { return nil }
        return (source, target)
    }

    override func draggingEntered(_ sender: any NSDraggingInfo) -> NSDragOperation { draggingUpdated(sender) }

    override func draggingUpdated(_ sender: any NSDraggingInfo) -> NSDragOperation {
        dropTarget = dragPair(sender)?.target
        return dropTarget == nil ? [] : .move
    }

    override func draggingExited(_ sender: (any NSDraggingInfo)?) { dropTarget = nil }

    override func prepareForDragOperation(_ sender: any NSDraggingInfo) -> Bool { dragPair(sender) != nil }

    override func performDragOperation(_ sender: any NSDraggingInfo) -> Bool {
        defer { dropTarget = nil }
        guard let pair = dragPair(sender) else { return false }
        move(pair.source, to: pair.target)
        return true
    }
}

@MainActor
private final class ShelfToolTile: ShelfControl {
    let tool: NotchShelfTool
    private let iconPlate = NSView()
    private let icon = NSImageView()
    private let name: NSTextField
    private let drag: ShelfBoardDragHandle
    private var tileAccent = NSColor.controlAccentColor
    private var sampledColor: String?

    var editing = false {
        didSet {
            setAccessibilityRole(editing ? .menuButton : .button)
            updateAccessibilityLabel()
            drag.isHidden = !editing
            name.textColor = editing ? .secondaryLabelColor : .labelColor
            updateBorder()
            needsLayout = true
        }
    }
    var dropTarget = false { didSet { updateBorder() } }

    init(tool: NotchShelfTool) {
        self.tool = tool
        drag = ShelfBoardDragHandle(identifier: tool.rawValue, type: NotchShelfTools.pasteboardType)
        name = NSTextField(labelWithString: tool == .colorPicker ? DCText("색상 추출") : tool.title)
        super.init(label: DCText("%@ 열기", tool.title), style: .hero)
        iconPlate.wantsLayer = true
        iconPlate.layer?.cornerCurve = .continuous
        iconPlate.layer?.cornerRadius = 10
        icon.image = NSImage(systemSymbolName: tool.symbol, accessibilityDescription: nil)
        icon.symbolConfiguration = .init(pointSize: 15, weight: .medium)
        icon.imageScaling = .scaleProportionallyDown
        configureLabel(name, size: 12, weight: .semibold)
        name.alignment = .center
        name.maximumNumberOfLines = 2
        name.cell?.wraps = true
        name.cell?.usesSingleLineMode = false
        name.lineBreakMode = .byWordWrapping
        for child in [iconPlate, icon, name, drag] { child.setAccessibilityElement(false) }
        iconPlate.addSubview(icon)
        [iconPlate, name, drag].forEach { addSubview($0) }
        drag.tile = self
        drag.isHidden = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    func updateColor(_ color: String?) {
        sampledColor = color
        name.stringValue = color ?? tool.title
        updateAccessibilityLabel()
    }

    private func updateAccessibilityLabel() {
        let label = editing ? DCText("%@ 편집", tool.title)
            : sampledColor.map { DCText("최근 색상 %@ 복사", $0) } ?? DCText("%@ 열기", tool.title)
        setAccessibilityLabel(label)
        toolTip = label
    }

    func attach(to board: NSView, onTracking: @escaping (Bool) -> Void) {
        drag.board = board
        drag.onTracking = onTracking
    }

    func applyTilePalette(accent: NSColor, dark: Bool) {
        tileAccent = accent
        applyPalette(accent: accent, dark: dark)
        iconPlate.layer?.backgroundColor = accent.withAlphaComponent(dark ? 0.16 : 0.12).cgColor
        icon.contentTintColor = accent
        updateBorder()
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        guard super.hitTest(point) != nil else { return nil }
        return editing ? drag : self
    }

    override func keyDown(with event: NSEvent) {
        if let moveSelection {
            switch event.specialKey {
            case .upArrow: moveSelection(-NotchShelfTools.columns); return
            case .downArrow: moveSelection(NotchShelfTools.columns); return
            default: break
            }
        }
        super.keyDown(with: event)
    }

    override func layout() {
        super.layout()
        let top: CGFloat = bounds.height < 68 ? 6 : 8
        place(iconPlate, x: (bounds.width - 27) / 2, top: top, width: 27, height: 27)
        place(icon, x: 5, top: 5, width: 17, height: 17)
        place(name, x: 4, top: top + 27, width: bounds.width - 8, height: 31)
        drag.frame = bounds
    }

    private func updateBorder() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer?.borderWidth = dropTarget ? 2 : editing ? 1 : 0
        layer?.borderColor = tileAccent.withAlphaComponent(dropTarget ? 1 : 0.42).cgColor
        CATransaction.commit()
    }
}
