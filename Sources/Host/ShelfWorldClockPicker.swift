import AppKit
import SwiftUI

@MainActor
final class ShelfWorldClockPicker: NSView, NSSearchFieldDelegate, NSTableViewDataSource, NSTableViewDelegate {
    static let maximumReadingSize = NSSize(width: 436, height: 384)
    private static let rowHeight: CGFloat = 42
    private static let rowGap: CGFloat = 2
    private static let controlsHeight: CGFloat = 80
    private static let panelInsets: CGFloat = 54

    private let search = NSSearchField()
    private let scroll = NSScrollView()
    private let table = ShelfWorldClockTable()
    private let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("WorldClockCity"))
    private let empty = NSTextField(labelWithString: DCText("일치하는 도시나 시간대가 없습니다."))
    private let confirm = NSButton()
    private let choices: [ShelfWorldClockCity]
    private let initialIdentifier: String?
    private let focusesOnMount: Bool
    private var matches: [ShelfWorldClockCity] = []
    private var displayedQuery: String?
    var onChoose: (ShelfWorldClockCity) -> Void
    var onReadingSizeChange: ((NSSize) -> Void)?

    var readingSize: NSSize {
        let rows = CGFloat(max(1, matches.count)) * (Self.rowHeight + Self.rowGap)
        return NSSize(width: Self.maximumReadingSize.width,
                      height: min(Self.maximumReadingSize.height, rows + Self.controlsHeight + Self.panelInsets))
    }

    init(clock: ShelfWorldClock?, focusesOnMount: Bool = false, onChoose: @escaping (ShelfWorldClockCity) -> Void) {
        self.initialIdentifier = clock?.pickerSelection
        self.choices = ShelfWorldClockCity.choices(including: clock?.zoneIdentifier)
        self.focusesOnMount = focusesOnMount
        self.onChoose = onChoose
        super.init(frame: .zero)
        search.placeholderString = DCText("도시, 국가 또는 시간대 검색")
        search.setAccessibilityLabel(search.placeholderString)
        search.setAccessibilityIdentifier("ShelfWorldClockSearch")
        search.delegate = self
        search.sendsSearchStringImmediately = true
        search.controlSize = .large
        search.target = self
        search.action = #selector(searchChanged)

        table.setAccessibilityLabel(DCText("시간대"))
        table.setAccessibilityIdentifier("ShelfWorldClockZones")
        table.headerView = nil
        table.addTableColumn(column)
        table.columnAutoresizingStyle = .lastColumnOnlyAutoresizingStyle
        table.dataSource = self
        table.delegate = self
        table.rowHeight = Self.rowHeight
        table.intercellSpacing = NSSize(width: 0, height: Self.rowGap)
        table.backgroundColor = .clear
        table.style = .inset
        table.target = self
        table.doubleAction = #selector(chooseClicked)
        table.onConfirm = { [weak self] in self?.chooseSelected() }
        scroll.documentView = table
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.scrollerStyle = .overlay
        scroll.drawsBackground = false

        empty.alignment = .center
        empty.textColor = .secondaryLabelColor
        confirm.title = clock == nil ? DCText("시계 추가") : DCText("시간대 저장")
        confirm.bezelStyle = .rounded
        confirm.target = self
        confirm.action = #selector(chooseSelected)
        confirm.setAccessibilityIdentifier("ShelfWorldClockConfirm")
        [search, scroll, empty, confirm].forEach { addSubview($0) }
        search.nextKeyView = table
        table.nextKeyView = confirm
        searchChanged()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if focusesOnMount, window != nil {
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                window?.makeFirstResponder(search)
            }
        }
        if table.selectedRow >= 0 { table.scrollRowToVisible(table.selectedRow) }
    }

    override func layout() {
        super.layout()
        let inset: CGFloat = 8
        let width = bounds.width - 2 * inset
        place(search, x: inset + 4, top: 4, width: width - 8, height: 28)
        place(scroll, x: inset, top: 40, width: width, height: max(0, bounds.height - Self.controlsHeight))
        column.width = scroll.contentSize.width
        place(empty, x: inset, top: 60, width: width, height: 22)
        let buttonWidth = max(85, confirm.fittingSize.width + 12)
        place(confirm, x: bounds.width - inset - buttonWidth, top: bounds.height - 33, width: buttonWidth, height: 26)
    }

    @objc private func searchChanged() {
        guard (search.currentEditor() as? NSTextView)?.hasMarkedText() != true,
              displayedQuery != search.stringValue else { return }
        let previousSize = readingSize
        let initial = displayedQuery == nil ? initialIdentifier : nil
        displayedQuery = search.stringValue
        matches = ShelfWorldClockCity.filter(choices, matching: search.stringValue)
        table.reloadData()
        if !matches.isEmpty {
            let selected = matches.firstIndex { $0.id == initial } ?? 0
            table.selectRowIndexes(IndexSet(integer: selected), byExtendingSelection: false)
            table.scrollRowToVisible(selected)
        }
        scroll.isHidden = matches.isEmpty
        empty.isHidden = !matches.isEmpty
        confirm.isEnabled = table.selectedRow >= 0
        if previousSize != readingSize { onReadingSizeChange?(readingSize) }
    }

    func controlTextDidChange(_ notification: Notification) { searchChanged() }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy command: Selector) -> Bool {
        guard !textView.hasMarkedText() else { return false }
        switch command {
        case #selector(NSResponder.moveDown(_:)):
            searchChanged()
            if table.selectedRow >= 0 { window?.makeFirstResponder(table) }
            return true
        case #selector(NSResponder.insertNewline(_:)):
            searchChanged()
            chooseSelected()
            return true
        default: return false
        }
    }

    func numberOfRows(in tableView: NSTableView) -> Int { matches.count }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        let id = NSUserInterfaceItemIdentifier("WorldClockCityCell")
        let cell = tableView.makeView(withIdentifier: id, owner: self) as? ShelfWorldClockCityCell ?? ShelfWorldClockCityCell()
        cell.identifier = id
        cell.update(matches[row])
        cell.setSelected(tableView.selectedRow == row)
        return cell
    }

    func tableViewSelectionDidChange(_ notification: Notification) {
        confirm.isEnabled = table.selectedRow >= 0
        table.enumerateAvailableRowViews { _, row in
            let cell = self.table.view(atColumn: 0, row: row, makeIfNecessary: false) as? ShelfWorldClockCityCell
            cell?.setSelected(self.table.selectedRow == row)
        }
    }

    @objc private func chooseClicked() {
        guard table.clickedRow >= 0 else { return }
        chooseSelected()
    }

    @objc private func chooseSelected() {
        guard matches.indices.contains(table.selectedRow) else { return }
        onChoose(matches[table.selectedRow])
    }
}

@MainActor
private final class ShelfWorldClockTable: NSTableView {
    var onConfirm: (() -> Void)?

    override func keyDown(with event: NSEvent) {
        let modifiers = event.modifierFlags.intersection([.command, .control, .option, .shift])
        if modifiers.isEmpty, let key = event.charactersIgnoringModifiers, ["\r", "\u{3}"].contains(key) {
            if !event.isARepeat { onConfirm?() }
            return
        }
        super.keyDown(with: event)
    }
}

@MainActor
private final class ShelfWorldClockCityCell: NSTableCellView {
    private let name = NSTextField(labelWithString: "")
    private let detail = NSTextField(labelWithString: "")
    private let checkmark = NSImageView()

    init() {
        super.init(frame: .zero)
        name.font = .systemFont(ofSize: 13, weight: .medium)
        detail.font = .systemFont(ofSize: 11)
        detail.textColor = .secondaryLabelColor
        name.lineBreakMode = .byTruncatingTail
        detail.lineBreakMode = .byTruncatingTail
        checkmark.image = NSImage(systemSymbolName: "checkmark", accessibilityDescription: nil)
        checkmark.symbolConfiguration = .init(pointSize: 13, weight: .semibold)
        checkmark.contentTintColor = .labelColor
        checkmark.imageScaling = .scaleProportionallyDown
        checkmark.setAccessibilityElement(false)
        textField = name
        addSubview(name)
        addSubview(detail)
        addSubview(checkmark)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    func update(_ choice: ShelfWorldClockCity) {
        name.stringValue = choice.title
        detail.stringValue = choice.detail
        setAccessibilityLabel(choice.title + ", " + choice.detail)
    }

    func setSelected(_ isSelected: Bool) {
        checkmark.isHidden = !isSelected
    }

    override func layout() {
        super.layout()
        let textWidth = max(0, bounds.width - 43)
        place(name, x: 9, top: 4, width: textWidth, height: 18)
        place(detail, x: 9, top: 22, width: textWidth, height: 16)
        place(checkmark, x: bounds.width - 27, top: (bounds.height - 15) / 2, width: 15, height: 15)
    }
}

struct ShelfSettingsWorldClockPicker: NSViewRepresentable {
    let clock: ShelfWorldClock?
    let onChoose: (ShelfWorldClockCity) -> Void

    func makeNSView(context: Context) -> ShelfWorldClockPicker {
        ShelfWorldClockPicker(clock: clock, focusesOnMount: true, onChoose: onChoose)
    }

    func updateNSView(_ view: ShelfWorldClockPicker, context: Context) {
        view.onChoose = onChoose
    }
}
