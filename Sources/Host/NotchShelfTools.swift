import AppKit

@MainActor
final class NotchShelfTools: NSView {
    private static let gridGap: CGFloat = 7
    private static let toolbarHeight: CGFloat = 24

    private let tiles = Dictionary(uniqueKeysWithValues: NotchShelfTool.allCases.map { ($0, ShelfToolTile(tool: $0)) })
    private let removeButtons = Dictionary(uniqueKeysWithValues: NotchShelfTool.allCases.map { tool in
        (tool, ShelfControl(icon: "minus.circle", label: DCText("%@ 도구 제거", tool.title)))
    })
    private let edit = ShelfControl(title: DCText("도구 편집"), style: .link)
    private let add = ShelfControl(title: DCText("도구 추가"), icon: "plus")
    private let empty = NSTextField(labelWithString: DCText("표시할 도구가 없습니다."))
    private let dragHint = NSTextField(labelWithString: DCText("드래그 · 방향키"))
    private var state = NotchShelfState()
    private var editing = false
    private var footerMessage: String?
    private var menuTracking = false
    private var dragTracking = false
    private var dropTarget: NotchShelfTool? {
        didSet {
            if let oldValue { tiles[oldValue]?.dropTarget = false }
            if let dropTarget { tiles[dropTarget]?.dropTarget = true }
        }
    }

    var onAction: ((NotchShelfAction) -> Void)?
    var onAdd: (() -> Void)?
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
        add.handler = { [weak self] in
            guard let self else { return }
            window?.makeFirstResponder(add)
            onAdd?()
        }
        edit.handler = { [weak self] in
            guard let self else { return }
            setEditing(!editing)
        }
        for tile in tiles.values {
            let tool = tile.tool
            tile.onReorder = { [weak self] point, finished in self?.reorder(tool, at: point, finished: finished) }
            tile.onDragTracking = { [weak self] tracking in
                self?.dragTracking = tracking
                if !tracking { self?.dropTarget = nil }
            }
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
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    static var maximumHeight: CGFloat {
        gridHeight(toolCount: NotchShelfTool.allCases.count, columns: 3, density: .comfortable) + toolbarHeight
    }

    static func height(for state: NotchShelfState) -> CGFloat {
        gridHeight(toolCount: state.visibleTools.count, columns: state.toolColumns.rawValue,
                   density: state.density) + toolbarHeight
    }

    private static func tileHeight(for density: NotchShelfDensity) -> CGFloat { density == .compact ? 64 : 68 }

    private static func gridHeight(toolCount: Int, columns: Int, density: NotchShelfDensity) -> CGFloat {
        guard toolCount > 0 else { return 33 }
        return ShelfBoardGrid.height(count: toolCount, columns: columns, tileHeight: tileHeight(for: density), gap: gridGap)
    }

    func update(state: NotchShelfState) {
        self.state = state
        let shown = state.visibleTools
        for (tool, tile) in tiles {
            tile.isHidden = !shown.contains(tool)
            tile.rowStride = state.toolColumns.rawValue
        }
        tiles[.copyLastColor]?.updateColor(state.lastSampledColor)
        tiles[.music]?.updateMusicPlayer(state.musicPlayer)
        let arranged: [NSView] = controls(for: shown + NotchShelfTool.allCases.filter { !shown.contains($0) })
            + [empty, dragHint, add, edit]
        if subviews != arranged { subviews = arranged }
        empty.isHidden = !shown.isEmpty
        updateRemoveButtons()
        updateToolbar()
        needsLayout = true
    }

    func setFooterMessage(_ message: String?) {
        guard footerMessage != message else { return }
        footerMessage = message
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
        let tileHeight = Self.tileHeight(for: state.density)
        let grid = ShelfBoardGrid(bounds: bounds, columns: state.toolColumns.rawValue,
                                  tileHeight: tileHeight, gap: Self.gridGap)
        let tools = state.visibleTools
        for (index, tool) in tools.enumerated() {
            guard let tile = tiles[tool] else { continue }
            tile.frame = grid.frame(at: index)
            removeButtons[tool]?.frame = NSRect(x: tile.frame.maxX - 28, y: tile.frame.maxY - 27,
                                               width: 24, height: 24)
        }
        place(empty, x: 6, top: 7, width: width - 12, height: 19)
        let top = Self.gridHeight(toolCount: tools.count, columns: state.toolColumns.rawValue, density: state.density) + 3
        let addX: CGFloat = tools.isEmpty && !editing && footerMessage == nil ? (width - 100) / 2 : 0
        place(add, x: addX, top: top, width: 100, height: 21)
        let hintX: CGFloat = add.isHidden ? 3 : 103
        place(dragHint, x: hintX, top: top + 3, width: max(0, width - (edit.isHidden ? 0 : 112) - hintX), height: 16)
        place(edit, x: width - 110, top: top, width: 110, height: 21)
    }

    private func controls(for tools: [NotchShelfTool]) -> [ShelfControl] {
        tools.flatMap { [tiles[$0], removeButtons[$0]].compactMap { $0 } }
    }

    private func updateRemoveButtons() {
        let visible = state.visibleTools
        for (tool, button) in removeButtons { button.isHidden = !editing || !visible.contains(tool) }
    }

    private func updateToolbar() {
        add.isHidden = !editing && !state.visibleTools.isEmpty
        edit.isHidden = !editing && state.visibleTools.isEmpty
        dragHint.stringValue = footerMessage ?? DCText("드래그 · 방향키")
        dragHint.toolTip = footerMessage ?? DCText("타일을 끌거나 방향키로 이동합니다.")
        dragHint.lineBreakMode = .byTruncatingTail
        dragHint.isHidden = footerMessage == nil && (!editing || state.visibleTools.count < 2)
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

    private func showEditMenu(_ tile: ShelfToolTile) {
        let menu = NSMenu(title: tile.tool.title)
        let list = state.visibleTools
        guard let index = list.firstIndex(of: tile.tool) else { return }
        if tile.tool == .music {
            menu.addItem(.sectionHeader(title: DCText("음악 서비스")))
            for player in ShelfMusicPlayer.allCases {
                let item = NSMenuItem(title: player.title, action: #selector(selectMusicPlayer(_:)), keyEquivalent: "")
                item.representedObject = player.rawValue
                item.target = self
                item.state = state.musicPlayer == player ? .on : .off
                menu.addItem(item)
            }
            menu.addItem(.separator())
        }
        if index > 0 { addCommand(DCText("도구 앞으로 이동"), tag: -1, tool: tile.tool, to: menu) }
        if index < list.count - 1 { addCommand(DCText("도구 뒤로 이동"), tag: 1, tool: tile.tool, to: menu) }
        if menu.items.last?.isSeparatorItem == false { menu.addItem(.separator()) }
        addCommand(DCText("도구 제거"), tag: 0, tool: tile.tool, to: menu)
        show(menu, for: tile)
    }

    @objc private func selectMusicPlayer(_ sender: NSMenuItem) {
        guard editing, state.visibleTools.contains(.music), let value = sender.representedObject as? String,
              let player = ShelfMusicPlayer(rawValue: value) else { return }
        onAction?(.setMusicPlayer(player))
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

    private func reorder(_ source: NotchShelfTool, at point: NSPoint, finished: Bool) {
        let location = convert(point, from: nil)
        let order = state.visibleTools
        guard editing, order.contains(source) else { dropTarget = nil; return }
        let grid = ShelfBoardGrid(bounds: bounds, columns: state.toolColumns.rawValue,
                                  tileHeight: Self.tileHeight(for: state.density), gap: Self.gridGap)
        let target = grid.targetIndex(at: location, count: order.count).map { order[$0] }
        if finished {
            if let target { move(source, to: target) }
        } else {
            dropTarget = target == source ? nil : target
        }
    }
}

@MainActor
private final class ShelfToolTile: ShelfBoardTile {
    let tool: NotchShelfTool
    private let iconPlate = NSView()
    private let icon = NSImageView()
    private let name: NSTextField
    private let grip = NSImageView()
    private var tileAccent = NSColor.controlAccentColor
    private var sampledColor: String?

    var editing = false {
        didSet {
            setAccessibilityRole(editing ? .menuButton : .button)
            updateAccessibilityLabel()
            allowsReordering = editing
            grip.isHidden = !editing
            name.textColor = editing ? .secondaryLabelColor : .labelColor
            updateBorder()
            needsLayout = true
        }
    }
    var dropTarget = false { didSet { updateBorder() } }

    init(tool: NotchShelfTool) {
        self.tool = tool
        name = NSTextField(labelWithString: tool.title)
        super.init(label: DCText("%@ 열기", tool.title), style: .hero)
        iconPlate.wantsLayer = true
        iconPlate.layer?.cornerCurve = .continuous
        iconPlate.layer?.cornerRadius = 10
        icon.image = NSImage(systemSymbolName: tool.symbol, accessibilityDescription: nil)
        icon.symbolConfiguration = .init(pointSize: 15, weight: .medium)
        icon.imageScaling = .scaleProportionallyDown
        grip.image = NSImage(systemSymbolName: "line.3.horizontal", accessibilityDescription: nil)
        grip.symbolConfiguration = .init(pointSize: 10, weight: .medium)
        grip.contentTintColor = .secondaryLabelColor
        grip.isHidden = true
        configureLabel(name, size: 12, weight: .semibold)
        name.alignment = .center
        name.maximumNumberOfLines = 2
        name.cell?.wraps = true
        name.cell?.usesSingleLineMode = false
        name.lineBreakMode = .byWordWrapping
        for child in [iconPlate, icon, name, grip] { child.setAccessibilityElement(false) }
        iconPlate.addSubview(icon)
        [iconPlate, name, grip].forEach { addSubview($0) }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    func updateMusicPlayer(_ player: ShelfMusicPlayer) {
        name.stringValue = player.title
        setAccessibilityValue(player.title)
        setAccessibilityUserInputLabels([tool.title, player.title])
        toolTip = editing ? DCText("%@ 편집", tool.title) : DCText("%@ 열기", player.title)
    }

    func updateColor(_ color: String?) {
        sampledColor = color
        name.stringValue = color ?? tool.title
        updateAccessibilityLabel()
    }

    private func updateAccessibilityLabel() {
        let label = editing ? DCText("%@ 편집", tool.title)
            : sampledColor.map { DCText("최근 색상 %@ 복사", $0) } ?? DCText("%@ 열기", tool.title)
        setAccessibilityLabel(label)
        let hint: String? = switch (editing, tool) {
        case (false, .screenRecording): DCText("macOS 스크린샷 도구에서 녹화 옵션을 선택하세요.")
        case (false, .screenshot): DCText("캡처할 영역이나 윈도우를 선택하세요.")
        default: nil
        }
        toolTip = hint ?? label
        setAccessibilityHelp(editing ? DCText("타일을 끌거나 방향키로 이동합니다.") : hint)
    }

    func applyTilePalette(accent: NSColor, dark: Bool) {
        tileAccent = accent
        applyPalette(accent: accent, dark: dark)
        iconPlate.layer?.backgroundColor = accent.withAlphaComponent(dark ? 0.16 : 0.12).cgColor
        icon.contentTintColor = accent
        updateBorder()
    }

    override func layout() {
        super.layout()
        let top: CGFloat = bounds.height < 68 ? 6 : 8
        place(iconPlate, x: (bounds.width - 27) / 2, top: top, width: 27, height: 27)
        place(icon, x: 5, top: 5, width: 17, height: 17)
        place(name, x: 4, top: top + 27, width: bounds.width - 8, height: 31)
        place(grip, x: 10, top: 9, width: 13, height: 13)
    }

    private func updateBorder() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer?.borderWidth = dropTarget ? 2 : editing ? 1 : 0
        effectiveAppearance.performAsCurrentDrawingAppearance {
            layer?.borderColor = (dropTarget ? tileAccent : NSColor.separatorColor).cgColor
        }
        CATransaction.commit()
    }
}
