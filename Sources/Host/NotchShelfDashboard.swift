import AppKit

enum NotchShelfWidget: RawRepresentable, CaseIterable, Identifiable, Hashable {
    case agenda, tray, quickNote, reminders, aiUsage, packingList, weather, date, clock
    case worldClock(ShelfWorldClock)
    case photo(ShelfPhotoWidget)

    static let defaultWidgets: [Self] = [.agenda, .tray, .quickNote, .reminders]
    static let allCases: [Self] = [.agenda, .tray, .quickNote, .reminders, .aiUsage, .packingList, .weather, .date, .clock]

    var id: String {
        if case .worldClock(let clock) = self { return "worldClock|\(clock.id.uuidString)" }
        if case .photo(let photo) = self { return "photo|\(photo.id.uuidString)" }
        return rawValue
    }

    var rawValue: String {
        switch self {
        case .agenda: "agenda"
        case .tray: "tray"
        case .quickNote: "quickNote"
        case .reminders: "reminders"
        case .aiUsage: "aiUsage"
        case .packingList: "packingList"
        case .weather: "weather"
        case .date: "date"
        case .clock: "clock"
        case .worldClock(let clock):
            (["worldClock", clock.id.uuidString, clock.zoneIdentifier] + [clock.cityIdentifier].compactMap { $0 })
                .joined(separator: "|")
        case .photo(let photo): photo.preferenceValue
        }
    }

    init?(rawValue: String) {
        if let builtIn = Self.allCases.first(where: { $0.rawValue == rawValue }) {
            self = builtIn
            return
        }
        let fields = rawValue.split(separator: "|", omittingEmptySubsequences: false)
        if fields.first == "photo", let photo = ShelfPhotoWidget(fields: fields) {
            self = .photo(photo)
            return
        }
        guard (3...4).contains(fields.count), fields[0] == "worldClock", let id = UUID(uuidString: String(fields[1])),
              let clock = ShelfWorldClock(id: id, zoneIdentifier: String(fields[2]),
                                          cityIdentifier: fields.count == 4 ? String(fields[3]) : nil) else { return nil }
        self = .worldClock(clock)
    }

    var worldClock: ShelfWorldClock? {
        if case .worldClock(let clock) = self { return clock }
        return nil
    }

    var photo: ShelfPhotoWidget? {
        if case .photo(let photo) = self { return photo }
        return nil
    }

    var tracksTime: Bool { self == .date || self == .clock || worldClock != nil }

    var accessibilityTitle: String {
        if let worldClock { return DCText("%@ 세계 시계", worldClock.cityName) }
        if let photo { return DCText("%@ 사진 위젯", photo.name) }
        return DCText("%@ 위젯", title)
    }

    var title: String {
        switch self {
        case .agenda: DCText("캘린더")
        case .tray: DCText("보관함")
        case .quickNote: DCText("빠른 메모")
        case .reminders: DCText("미리 알림")
        case .aiUsage: DCText("AI 사용량")
        case .packingList: DCText("보관함 체크리스트")
        case .weather: DCText("날씨")
        case .date: DCText("날짜")
        case .clock: DCText("시계")
        case .worldClock(let clock): clock.cityName
        case .photo(let photo): photo.name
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
        case .weather: "cloud.sun"
        case .date: "calendar.circle"
        case .clock: "clock"
        case .worldClock: "globe"
        case .photo: "photo"
        }
    }
}

struct NotchShelfWidgetContent: Equatable {
    struct CalendarDate: Equatable {
        let weekday: String
        let day: String
        let fullDate: String
    }

    enum CalendarSummary {
        case notConnected, needsPermission, restricted, checking, failed, noEvents, finished
        case event(title: String, timing: String)
    }

    let title: String
    var subtitle: String? = nil
    var calendarDate: CalendarDate? = nil
    var caption: String? = nil
    var symbol: String? = nil

    static func date(now: Date, locale: Locale = DCLanguage.current.locale,
                     calendar: Calendar = .autoupdatingCurrent) -> Self {
        let style = Date.FormatStyle(locale: locale, calendar: calendar, timeZone: calendar.timeZone)
        return .init(title: now.formatted(style.month(.abbreviated).day()),
                     subtitle: now.formatted(style.weekday(.wide)))
    }

    static func clock(now: Date, locale: Locale = DCLanguage.current.locale,
                      calendar: Calendar = .autoupdatingCurrent,
                      hourCycle: Locale.HourCycle = Locale.autoupdatingCurrent.hourCycle) -> Self {
        var components = Locale.Components(locale: locale)
        components.hourCycle = hourCycle
        let style = Date.FormatStyle(locale: Locale(components: components), calendar: calendar, timeZone: calendar.timeZone)
        return .init(title: now.formatted(style.hour().minute()), subtitle: calendar.timeZone.abbreviation(for: now))
    }

    static func worldClock(_ clock: ShelfWorldClock, now: Date, locale: Locale = DCLanguage.current.locale,
                           calendar: Calendar = .autoupdatingCurrent,
                           hourCycle: Locale.HourCycle = Locale.autoupdatingCurrent.hourCycle) -> Self {
        let zone = clock.timeZone
        var clockCalendar = calendar
        clockCalendar.timeZone = zone
        let time = Self.clock(now: now, locale: locale, calendar: clockCalendar, hourCycle: hourCycle)
        let offset = ShelfWorldClock.offset(for: zone, at: now)
        let abbreviation = time.subtitle.flatMap {
            $0 != "GMT" && $0 != "UTC" && $0.allSatisfy(\.isLetter) ? $0 : nil
        }
        let day = relativeClockDay(now: now, local: calendar.timeZone, destination: zone)
        return .init(title: time.title, subtitle: [day ?? abbreviation, offset].compactMap { $0 }.joined(separator: " · "))
    }

    private static func relativeClockDay(now: Date, local: TimeZone, destination: TimeZone) -> String? {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .gmt
        // Shifting by each instant's UTC offset puts each local wall date on a common calendar.
        let localDate = calendar.startOfDay(for: now.addingTimeInterval(Double(local.secondsFromGMT(for: now))))
        let remoteDate = calendar.startOfDay(for: now.addingTimeInterval(Double(destination.secondsFromGMT(for: now))))
        switch calendar.dateComponents([.day], from: localDate, to: remoteDate).day ?? 0 {
        case -1: return DCText("어제")
        case 1: return DCText("내일")
        case let days where days < -1: return DCText("%d일 전", abs(days))
        case let days where days > 1: return DCText("%d일 후", days)
        default: return nil
        }
    }

    static func calendar(now: Date, summary: CalendarSummary, locale: Locale = DCLanguage.current.locale,
                         calendar: Calendar = .autoupdatingCurrent) -> Self {
        let style = Date.FormatStyle(locale: locale, calendar: calendar, timeZone: calendar.timeZone)
        let weekday = now.formatted(style.weekday(locale.language.languageCode?.identifier == "ko" ? .wide : .abbreviated))
        let date = CalendarDate(
            weekday: weekday.uppercased(with: locale),
            day: calendar.component(.day, from: now).formatted(.number.grouping(.never).locale(locale)),
            fullDate: now.formatted(style.weekday(.wide).month(.wide).day())
        )
        let title: String
        switch summary {
        case .notConnected: title = DCText("캘린더 미연결")
        case .needsPermission: title = DCText("캘린더 접근 필요")
        case .restricted: title = DCText("캘린더 접근 제한")
        case .checking: title = DCText("일정 확인 중…")
        case .failed: title = DCText("일정을 불러올 수 없음")
        case .noEvents: title = DCText("오늘 일정 없음")
        case .finished: title = DCText("오늘 남은 일정 없음")
        case .event(let event, let timing): return .init(title: event, subtitle: timing, calendarDate: date)
        }
        return .init(title: title, calendarDate: date)
    }
}

@MainActor
final class NotchShelfDashboard: NSView {
    private static let gridGap: CGFloat = 8
    private static let toolbarHeight: CGFloat = 24
    private static let maximumRows = 5
    private let scroll = ShelfDashboardScrollView()
    private let gridView = NSView()
    private let photoLoader: ShelfPhotoThumbnailLoader
    private var tiles: [String: ShelfWidgetTile] = [:]
    private var removeButtons: [String: ShelfControl] = [:]
    private let edit = ShelfControl(title: DCText("위젯 편집"), style: .link, trailingSymbol: "slider.horizontal.3")
    private let add = ShelfControl(title: DCText("위젯 추가"), icon: "plus")
    private let empty = NSTextField(labelWithString: DCText("표시할 위젯이 없습니다."))
    private let dragHint = NSTextField(labelWithString: DCText("드래그 · 방향키"))
    private var state = NotchShelfState()
    private(set) var editing = false
    private var menuTracking = false
    private var dragTracking = false
    private var presented = false
    private var timeTick: Timer?
    private var paletteAccent = NSColor.controlAccentColor
    private var paletteIsDark = false
    private var highlightedWidget: String? {
        didSet {
            if let oldValue { tiles[oldValue]?.dropTarget = false }
            if let highlightedWidget { tiles[highlightedWidget]?.dropTarget = true }
        }
    }

    var onOpen: ((NotchShelfWidget) -> Void)?
    var onConfigureWorldClock: ((ShelfWorldClock) -> Void)?
    var onChange: (([NotchShelfWidget]) -> Void)?
    var onAdd: (() -> Void)?
    var onControlsChanged: (() -> Void)?
    var isTracking: Bool { menuTracking || dragTracking }

    init(photoLoader: ShelfPhotoThumbnailLoader = .shared) {
        self.photoLoader = photoLoader
        super.init(frame: .zero)
        wantsLayer = true
        setAccessibilityElement(true)
        setAccessibilityRole(.group)
        setAccessibilityLabel(DCText("대시보드 위젯"))
        configureLabel(empty, size: 13, color: .secondaryLabelColor)
        configureLabel(dragHint, size: 11, color: .secondaryLabelColor)
        dragHint.toolTip = DCText("타일을 끌거나 방향키로 이동합니다.")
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
        scroll.drawsBackground = false
        scroll.scrollerStyle = .overlay
        scroll.autohidesScrollers = true
        scroll.documentView = gridView
        scroll.contentView.postsBoundsChangedNotifications = true
        NotificationCenter.default.addObserver(self, selector: #selector(updatePhotoTiles),
                                               name: NSView.boundsDidChangeNotification, object: scroll.contentView)
        gridView.addSubview(empty)
        [scroll, dragHint, add, edit].forEach { addSubview($0) }
        for name in [Notification.Name.NSSystemClockDidChange, .NSSystemTimeZoneDidChange, .NSCalendarDayChanged] {
            NotificationCenter.default.addObserver(self, selector: #selector(systemTimeChanged), name: name, object: nil)
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    static func height(for state: NotchShelfState) -> CGFloat {
        min(gridHeight(for: state), gridLimit(for: state.density)) + toolbarHeight
    }

    static var maximumHeight: CGFloat {
        gridLimit(for: .comfortable) + toolbarHeight
    }

    private static func gridLimit(for density: NotchShelfDensity) -> CGFloat {
        CGFloat(maximumRows) * tileHeight(for: density) + CGFloat(maximumRows - 1) * gridGap
    }

    private static func gridHeight(for state: NotchShelfState) -> CGFloat {
        ShelfBoardGrid.height(count: state.visibleWidgets.count, columns: state.homeColumns.rawValue,
                              tileHeight: tileHeight(for: state.density), gap: gridGap)
    }

    private static func tileHeight(for density: NotchShelfDensity) -> CGFloat { density == .compact ? 62 : 66 }

    var keyControls: [ShelfControl] { controls(for: state.visibleWidgets) + [add, edit] }

    private func controls(for widgets: [NotchShelfWidget]) -> [ShelfControl] {
        widgets.flatMap { [tiles[$0.id], removeButtons[$0.id]].compactMap { $0 } }
    }

    func update(state: NotchShelfState) {
        self.state = state
        let visible = state.visibleWidgets
        let visibleIDs = Set(visible.map(\.id))
        let ordered = visible + NotchShelfWidget.allCases.filter { !visibleIDs.contains($0.id) }
        let retainedIDs = Set(ordered.map(\.id))
        tiles = tiles.filter { retainedIDs.contains($0.key) }
        removeButtons = removeButtons.filter { retainedIDs.contains($0.key) }
        for widget in ordered {
            if tiles[widget.id] == nil { addControls(for: widget) }
            guard let tile = tiles[widget.id] else { continue }
            if tile.widget != widget {
                tile.update(widget: widget)
                let label = DCText("%@ 위젯 제거", widget.title)
                removeButtons[widget.id]?.setAccessibilityLabel(label)
                removeButtons[widget.id]?.toolTip = label
            }
            tile.isHidden = !visibleIDs.contains(widget.id)
            tile.rowStride = state.homeColumns.rawValue
            tile.setContent(state.widgetContent[widget] ?? placeholder(for: widget))
        }
        let arranged: [NSView] = controls(for: ordered) + [empty]
        if gridView.subviews != arranged { gridView.subviews = arranged }
        empty.isHidden = !visible.isEmpty
        updateToolbar()
        updateTimeTick()
        updatePhotoTiles()
        needsLayout = true
    }

    private func addControls(for widget: NotchShelfWidget) {
        let tile = ShelfWidgetTile(widget: widget)
        tile.onReorder = { [weak self, weak tile] point, finished in
            guard let tile else { return }
            self?.reorder(tile.widget, at: point, finished: finished)
        }
        tile.onDragTracking = { [weak self] tracking in
            self?.dragTracking = tracking
            if !tracking { self?.highlightedWidget = nil }
        }
        tile.handler = { [weak self, weak tile] in
            guard let self, let tile else { return }
            if editing { showWidgetMenu(tile) } else { onOpen?(tile.widget) }
        }
        configureEditing(of: tile)
        tile.applyWidgetPalette(accent: paletteAccent, dark: paletteIsDark)
        tiles[widget.id] = tile

        let remove = ShelfControl(icon: "minus.circle", label: DCText("%@ 위젯 제거", widget.title))
        remove.handler = { [weak self, weak tile] in
            guard let tile else { return }
            self?.removeWidget(tile.widget)
        }
        remove.applyPalette(accent: paletteAccent, dark: paletteIsDark)
        removeButtons[widget.id] = remove
    }

    func setPresented(_ presented: Bool) {
        guard self.presented != presented else { return }
        self.presented = presented
        if presented { refreshTimeWidgets() }
        updateTimeTick()
        updatePhotoTiles()
    }

    @objc private func updatePhotoTiles() {
        let viewport = gridView.convert(scroll.contentView.bounds, from: scroll.contentView)
        for tile in tiles.values where tile.widget.photo != nil {
            tile.setPhotoVisible(presented && !tile.isHidden && tile.frame.intersects(viewport), loader: photoLoader)
        }
    }

    @objc nonisolated private func systemTimeChanged() {
        Task { @MainActor [weak self] in self?.resetTimeTick() }
    }

    private func resetTimeTick() {
        guard presented else { return }
        timeTick?.invalidate()
        timeTick = nil
        refreshTimeWidgets()
        updateTimeTick()
    }

    private func refreshTimeWidgets() {
        let now = Date.now
        for widget in state.visibleWidgets where widget.tracksTime {
            tiles[widget.id]?.setContent(timeContent(for: widget, at: now))
        }
    }

    private func updateTimeTick() {
        guard presented, state.visibleWidgets.contains(where: \.tracksTime) else {
            timeTick?.invalidate()
            timeTick = nil
            return
        }
        guard timeTick == nil else { return }
        let now = Date.now
        let nextMinute = Calendar.autoupdatingCurrent.dateInterval(of: .minute, for: now)?.end ?? now.addingTimeInterval(60)
        let tick = Timer(fire: nextMinute, interval: 0, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.timeTick = nil
                self.refreshTimeWidgets()
                self.updateTimeTick()
            }
        }
        tick.tolerance = 0.2
        RunLoop.main.add(tick, forMode: .common)
        timeTick = tick
    }

    func endEditing() {
        if editing { setEditing(false) }
    }

    func restoreEditing() {
        if !editing { setEditing(true) }
    }

    func applyPalette(accent: NSColor, dark: Bool) {
        paletteAccent = accent
        paletteIsDark = dark
        edit.applyPalette(accent: accent, dark: dark)
        add.applyPalette(accent: accent, dark: dark)
        for tile in tiles.values { tile.applyWidgetPalette(accent: accent, dark: dark) }
        for button in removeButtons.values { button.applyPalette(accent: accent, dark: dark) }
    }

    private func setEditing(_ editing: Bool) {
        self.editing = editing
        for tile in tiles.values { configureEditing(of: tile) }
        updateToolbar()
        onControlsChanged?()
        needsLayout = true
    }

    private func configureEditing(of tile: ShelfWidgetTile) {
        tile.editing = editing
        tile.moveSelection = editing ? { [weak self, weak tile] offset in
            guard let tile else { return }
            self?.move(tile.widget, by: offset)
        } : nil
    }

    private func updateToolbar() {
        add.isHidden = !editing && !state.visibleWidgets.isEmpty
        dragHint.isHidden = !editing || state.visibleWidgets.count < 2
        edit.setLinkTitle(editing ? DCText("완료") : DCText("위젯 편집"),
                          label: editing ? DCText("위젯 편집 완료") : DCText("위젯 편집"))
        let visibleIDs = Set(state.visibleWidgets.map(\.id))
        for (id, button) in removeButtons { button.isHidden = !editing || !visibleIDs.contains(id) }
    }

    private func placeholder(for widget: NotchShelfWidget) -> NotchShelfWidgetContent {
        switch widget {
        case .agenda:
            .calendar(now: .now, summary: .checking)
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
        case .weather:
            .init(title: DCText("날씨 위치 선택"))
        case .date, .clock, .worldClock:
            timeContent(for: widget, at: .now)
        case .photo:
            .init(title: DCText("사진을 확인하는 중…"), caption: DCText("사진"))
        }
    }

    private func timeContent(for widget: NotchShelfWidget, at now: Date) -> NotchShelfWidgetContent {
        if let clock = widget.worldClock { return .worldClock(clock, now: now) }
        return widget == .date ? .date(now: now) : .clock(now: now)
    }

    override func layout() {
        super.layout()
        let width = bounds.width
        let tileHeight = Self.tileHeight(for: state.density)
        let gridHeight = Self.gridHeight(for: state)
        let viewportHeight = min(gridHeight, Self.gridLimit(for: state.density))
        let clip = scroll.contentView
        let distanceFromTop = max(0, gridView.bounds.height - clip.bounds.maxY)
        place(scroll, x: 0, top: 0, width: width, height: viewportHeight)
        scroll.hasVerticalScroller = gridHeight > viewportHeight
        let gutter: CGFloat = scroll.hasVerticalScroller ? 10 : 0
        gridView.setFrameSize(NSSize(width: scroll.contentSize.width, height: gridHeight))
        clip.scroll(to: NSPoint(x: 0, y: max(0, gridHeight - clip.bounds.height - distanceFromTop)))
        scroll.reflectScrolledClipView(clip)
        let grid = widgetGrid(gutter: gutter)
        for (index, widget) in state.visibleWidgets.enumerated() {
            guard let tile = tiles[widget.id] else { continue }
            tile.frame = grid.frame(at: index)
            removeButtons[widget.id]?.frame = NSRect(x: tile.frame.maxX - 28, y: tile.frame.maxY - 27,
                                                      width: 24, height: 24)
        }
        place(empty, x: 6, top: (tileHeight - 19) / 2, width: width - 12, height: 19)
        let top = viewportHeight + 3
        place(add, x: 0, top: top, width: 109, height: 21)
        let hintX: CGFloat = add.isHidden ? 3 : 111
        place(dragHint, x: hintX, top: top + 3, width: width - 116 - hintX, height: 16)
        place(edit, x: width - 115, top: top, width: 115, height: 21)
        updatePhotoTiles()
    }

    private func widgetGrid(gutter: CGFloat) -> ShelfBoardGrid {
        let bounds = NSRect(x: 0, y: 0, width: max(0, gridView.bounds.width - gutter), height: gridView.bounds.height)
        return ShelfBoardGrid(bounds: bounds, columns: state.homeColumns.rawValue,
                              tileHeight: Self.tileHeight(for: state.density), gap: Self.gridGap)
    }

    private func showWidgetMenu(_ tile: ShelfWidgetTile) {
        let menu = makeMenu(title: tile.widget.title)
        guard let index = state.visibleWidgets.firstIndex(of: tile.widget) else { return }
        if tile.widget.worldClock != nil {
            addCommand(DCText("시간대 변경"), tag: 2, widget: tile.widget, to: menu)
            menu.addItem(.separator())
        }
        if tile.widget.photo != nil {
            addCommand(DCText("사진 변경"), tag: 3, widget: tile.widget, to: menu)
            menu.addItem(.separator())
        }
        if index > 0 { addCommand(DCText("위젯 앞으로 이동"), tag: -1, widget: tile.widget, to: menu) }
        if index < state.visibleWidgets.count - 1 { addCommand(DCText("위젯 뒤로 이동"), tag: 1, widget: tile.widget, to: menu) }
        if menu.items.last?.isSeparatorItem == false { menu.addItem(.separator()) }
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

    @objc private func editWidget(_ sender: NSMenuItem) {
        guard let rawValue = sender.representedObject as? String, let widget = NotchShelfWidget(rawValue: rawValue),
              editing && state.visibleWidgets.contains(widget) else { return }
        switch sender.tag {
        case 0:
            removeWidget(widget)
        case 2:
            if let clock = widget.worldClock { onConfigureWorldClock?(clock) }
        case 3:
            if widget.photo != nil { onOpen?(widget) }
        default:
            move(widget, by: sender.tag)
        }
    }

    private func removeWidget(_ widget: NotchShelfWidget) {
        let visible = state.visibleWidgets
        guard editing, let index = visible.firstIndex(of: widget) else { return }
        if let window, let focus = window.firstResponder,
           focus === tiles[widget.id] || focus === removeButtons[widget.id] {
            let next = visible.indices.contains(index + 1) ? index + 1 : index - 1
            window.makeFirstResponder(visible.indices.contains(next) ? tiles[visible[next].id] : edit)
        }
        onChange?(state.widgets.filter { $0 != widget })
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
        if let tile = tiles[widget.id], window?.firstResponder === tile { tile.scrollToVisible(tile.bounds) }
    }

    private func reorder(_ source: NotchShelfWidget, at point: NSPoint, finished: Bool) {
        let visible = state.visibleWidgets
        guard editing, visible.contains(source) else { highlightedWidget = nil; return }
        let clip = scroll.contentView
        let cursor = clip.convert(point, from: nil)
        guard clip.bounds.contains(cursor) else { highlightedWidget = nil; return }
        if !finished, scroll.hasVerticalScroller {
            let distanceToTop = clip.bounds.maxY - cursor.y
            let distanceToBottom = cursor.y - clip.bounds.minY
            let delta = max(0, 22 - distanceToTop) - max(0, 22 - distanceToBottom)
            if delta != 0 {
                clip.scroll(to: NSPoint(x: 0, y: clip.bounds.minY + delta))
                scroll.reflectScrolledClipView(clip)
            }
        }
        let location = gridView.convert(point, from: nil)
        let grid = widgetGrid(gutter: scroll.hasVerticalScroller ? 10 : 0)
        let target = grid.targetIndex(at: location, count: visible.count).map { visible[$0] }
        if finished {
            if let target { move(source, to: target) }
        } else {
            highlightedWidget = target == source ? nil : target?.id
        }
    }
}

@MainActor
private final class ShelfDashboardScrollView: NSScrollView {
    override func scrollWheel(with event: NSEvent) {
        if hasVerticalScroller, abs(event.scrollingDeltaY) >= abs(event.scrollingDeltaX) {
            super.scrollWheel(with: event)
        } else {
            nextResponder?.scrollWheel(with: event)
        }
    }
}

@MainActor
private final class ShelfWidgetTile: ShelfBoardTile {
    private(set) var widget: NotchShelfWidget
    private let symbol = NSImageView()
    private let caption: NSTextField
    private let value: NSTextField
    private let subtitle = NSTextField(labelWithString: "")
    private let calendarDay: NSTextField?
    private let calendarDivider: NSView?
    private let photoImage: ShelfPhotoTileImage?
    private var photoTask: Task<Void, Never>?
    private var requestedPhoto: ShelfPhotoWidget?
    private var widgetAccent = NSColor.controlAccentColor
    private var calendarInk = NSColor.systemRed
    private var content: NotchShelfWidgetContent?
    private var showsLargeValue: Bool {
        widget.tracksTime || (widget == .weather && content?.symbol != nil)
    }
    var editing = false {
        didSet {
            setAccessibilityRole(editing ? .menuButton : .button)
            allowsReordering = editing
            setAccessibilityHelp(editing ? DCText("타일을 끌거나 방향키로 이동합니다.")
                                 : widget.photo.map { _ in DCText("사진 변경") })
            value.textColor = editing ? .secondaryLabelColor : .labelColor
            updateBorder()
            needsLayout = true
        }
    }
    var dropTarget = false { didSet { updateBorder() } }

    init(widget: NotchShelfWidget) {
        self.widget = widget
        caption = NSTextField(labelWithString: widget.title)
        value = widget == .quickNote || widget == .agenda || widget.photo != nil
            ? NSTextField(wrappingLabelWithString: "") : NSTextField(labelWithString: "")
        calendarDay = widget == .agenda ? NSTextField(labelWithString: "") : nil
        calendarDivider = widget == .agenda ? NSView() : nil
        photoImage = widget.photo == nil ? nil : ShelfPhotoTileImage()
        super.init(label: widget.accessibilityTitle, style: .hero)
        if widget.worldClock != nil || widget.photo != nil { setAccessibilityIdentifier(widget.id) }
        symbol.image = NSImage(systemSymbolName: widget.symbol, accessibilityDescription: nil)
        symbol.symbolConfiguration = .init(pointSize: 12, weight: .medium)
        symbol.imageScaling = .scaleProportionallyDown
        configureLabel(caption, size: 11, weight: .medium, color: .secondaryLabelColor)
        configureLabel(value, size: widget == .quickNote || widget == .agenda ? 13 : 14, weight: .semibold)
        configureLabel(subtitle, size: 11, color: .secondaryLabelColor)
        for child in [symbol, caption, value, subtitle] {
            child.setAccessibilityElement(false)
            addSubview(child)
        }
        if let calendarDay, let calendarDivider {
            configureLabel(calendarDay, size: 28, weight: .semibold)
            calendarDay.font = .monospacedDigitSystemFont(ofSize: 28, weight: .semibold)
            calendarDivider.wantsLayer = true
            for child in [calendarDay, calendarDivider] {
                child.setAccessibilityElement(false)
                addSubview(child)
            }
        }
        if let photoImage {
            photoImage.setAccessibilityElement(false)
            photoImage.isHidden = true
            addSubview(photoImage, positioned: .below, relativeTo: symbol)
            setAccessibilityHelp(DCText("사진 변경"))
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    func update(widget: NotchShelfWidget) {
        resetPhoto()
        self.widget = widget
        content = nil
        setAccessibilityLabel(widget.accessibilityTitle)
    }

    func setPhotoVisible(_ visible: Bool, loader: ShelfPhotoThumbnailLoader) {
        guard let photo = widget.photo else { return }
        guard visible else {
            if requestedPhoto != nil { resetPhoto() }
            return
        }
        guard requestedPhoto != photo else { return }
        requestedPhoto = photo
        photoTask = Task { [weak self] in
            let image = await loader.thumbnail(for: photo)
            guard let self, !Task.isCancelled, requestedPhoto == photo else { return }
            photoTask = nil
            photoImage?.layer?.contents = image
            photoImage?.isHidden = image == nil
            updatePhotoLabels()
        }
    }

    private func resetPhoto() {
        photoTask?.cancel()
        photoTask = nil
        requestedPhoto = nil
        photoImage?.layer?.contents = nil
        photoImage?.isHidden = true
        updatePhotoLabels()
    }

    override func viewWillMove(toWindow newWindow: NSWindow?) {
        if newWindow == nil, requestedPhoto != nil { resetPhoto() }
        super.viewWillMove(toWindow: newWindow)
    }

    private func updatePhotoLabels() {
        guard widget.photo != nil else { return }
        let hasImage = photoImage?.isHidden == false
        let failed = !hasImage && requestedPhoto != nil && photoTask == nil
        value.stringValue = failed ? DCText("사진을 불러올 수 없음") : DCText("사진을 확인하는 중…")
        setAccessibilityValue(failed ? value.stringValue : nil)
        toolTip = widget.title
        needsLayout = true
    }

    func setContent(_ content: NotchShelfWidgetContent) {
        guard self.content != content else { return }
        self.content = content
        let date = widget == .agenda ? content.calendarDate : nil
        symbol.isHidden = date != nil
        symbol.image = NSImage(systemSymbolName: content.symbol ?? widget.symbol, accessibilityDescription: nil)
        caption.stringValue = date?.weekday ?? content.caption ?? widget.title
        caption.textColor = date == nil ? .secondaryLabelColor : calendarInk
        calendarDay?.stringValue = date?.day ?? ""
        calendarDay?.isHidden = date == nil
        calendarDivider?.isHidden = date == nil
        value.stringValue = content.title
        let labelSize: CGFloat = widget == .quickNote || widget == .agenda || widget.photo != nil ? 13 : 14
        value.font = showsLargeValue ? .monospacedDigitSystemFont(ofSize: 21, weight: .semibold)
            : .systemFont(ofSize: labelSize, weight: .semibold)
        subtitle.stringValue = content.subtitle ?? ""
        subtitle.isHidden = content.subtitle?.isEmpty != false
        let multiline = widget.photo != nil || date != nil || (widget == .quickNote && subtitle.isHidden)
        value.maximumNumberOfLines = multiline ? 2 : 1
        value.cell?.wraps = multiline
        value.cell?.usesSingleLineMode = !multiline
        value.lineBreakMode = multiline ? .byWordWrapping : .byTruncatingTail
        value.cell?.truncatesLastVisibleLine = date != nil || widget.photo != nil
        let text = [date?.fullDate, content.caption, content.title, content.subtitle].compactMap { $0 }
            .filter { !$0.isEmpty }.joined(separator: " · ")
        setAccessibilityValue(text)
        toolTip = widget.title + " · " + text
        updatePhotoLabels()
        needsLayout = true
    }

    func applyWidgetPalette(accent: NSColor, dark: Bool) {
        widgetAccent = accent
        applyPalette(accent: accent, dark: dark)
        symbol.contentTintColor = accent
        if widget == .agenda {
            effectiveAppearance.performAsCurrentDrawingAppearance {
                let red = NSColor.systemRed
                calendarInk = red.blended(withFraction: dark ? 0.10 : 0.26, of: dark ? .white : .black) ?? red
                if calendarDay?.isHidden == false { caption.textColor = calendarInk }
                calendarDivider?.layer?.backgroundColor = NSColor.separatorColor.cgColor
            }
        }
        updateBorder()
    }

    override func layout() {
        super.layout()
        if let photoImage, !photoImage.isHidden {
            symbol.isHidden = true
            caption.isHidden = true
            value.isHidden = !editing
            if editing {
                place(photoImage, x: 5, top: 5, width: 38, height: bounds.height - 10)
                value.stringValue = widget.title
                place(value, x: 49, top: 22, width: bounds.width - 56, height: 36)
            } else {
                place(photoImage, x: 2, top: 2, width: bounds.width - 4, height: bounds.height - 4)
            }
            return
        }
        if photoImage != nil {
            symbol.isHidden = false
            caption.isHidden = false
            value.isHidden = false
        }
        if let calendarDay, let calendarDivider, !calendarDay.isHidden {
            layoutCalendar(day: calendarDay, divider: calendarDivider)
            return
        }
        let multilineNote = widget == .quickNote && subtitle.isHidden
        let top: CGFloat = 8
        place(symbol, x: 11, top: top, width: 14, height: 14)
        place(caption, x: 31, top: top - 1, width: bounds.width - (editing ? 56 : 41), height: 16)
        if showsLargeValue {
            place(value, x: 10, top: top + 14, width: bounds.width - 20, height: 25)
            if widget.worldClock != nil {
                subtitle.font = .systemFont(ofSize: bounds.width < 138 ? 10 : 11)
            }
            place(subtitle, x: 10, top: top + 38, width: bounds.width - 20, height: 14)
        } else {
            place(value, x: 10, top: top + 18, width: bounds.width - 20, height: multilineNote ? 35 : 19)
            place(subtitle, x: 10, top: top + 37, width: bounds.width - 20, height: 15)
        }
    }

    private func layoutCalendar(day: NSTextField, divider: NSView) {
        let narrow = bounds.width < 145
        let dateWidth: CGFloat = narrow ? 48 : 54
        let detailsX = dateWidth + (narrow ? 5 : 9)
        caption.font = .systemFont(ofSize: narrow ? 10 : 11, weight: .medium)
        day.font = .monospacedDigitSystemFont(ofSize: narrow ? 25 : 28, weight: .semibold)
        place(caption, x: narrow ? 7 : 11, top: 8, width: dateWidth - (narrow ? 8 : 16), height: 14)
        place(day, x: narrow ? 7 : 9, top: 20, width: dateWidth - (narrow ? 8 : 12), height: 35)
        place(divider, x: dateWidth, top: 10, width: 1, height: bounds.height - 20)
        let fullWidth = bounds.width - detailsX - 10
        if subtitle.isHidden {
            let top = editing ? bounds.height - 32 : (bounds.height - 32) / 2
            place(value, x: detailsX, top: top, width: fullWidth, height: 32)
        } else {
            subtitle.font = .systemFont(ofSize: editing && narrow ? 10 : 11)
            let timingWidth = bounds.width - detailsX - (editing ? 28 : 10)
            place(subtitle, x: detailsX, top: 9, width: timingWidth, height: 14)
            let top: CGFloat = editing ? 26 : 24
            let bottom: CGFloat = narrow ? 2 : 5
            place(value, x: detailsX, top: top, width: fullWidth, height: bounds.height - top - bottom)
        }
    }

    private func updateBorder() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer?.borderWidth = dropTarget ? 2 : editing ? 1 : 0
        effectiveAppearance.performAsCurrentDrawingAppearance {
            layer?.borderColor = (dropTarget ? widgetAccent : NSColor.separatorColor).cgColor
        }
        CATransaction.commit()
    }
}

@MainActor
private final class ShelfPhotoTileImage: NSView {
    init() {
        super.init(frame: .zero)
        wantsLayer = true
        layer?.contentsGravity = .resizeAspectFill
        layer?.masksToBounds = true
        layer?.cornerRadius = 11
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}

struct ShelfBoardGrid {
    let bounds: NSRect
    let columns: Int
    let tileHeight: CGFloat
    let gap: CGFloat

    static func height(count: Int, columns: Int, tileHeight: CGFloat, gap: CGFloat) -> CGFloat {
        let rows = max(1, (count + columns - 1) / columns)
        return CGFloat(rows) * tileHeight + CGFloat(rows - 1) * gap
    }

    private var tileWidth: CGFloat { max(0, (bounds.width - CGFloat(columns - 1) * gap) / CGFloat(columns)) }

    func frame(at index: Int) -> NSRect {
        let x = bounds.minX + CGFloat(index % columns) * (tileWidth + gap)
        let y = bounds.maxY - CGFloat(index / columns) * (tileHeight + gap) - tileHeight
        return NSRect(x: x, y: y, width: tileWidth, height: tileHeight)
    }

    func targetIndex(at point: NSPoint, count: Int) -> Int? {
        let top = bounds.maxY - point.y
        let height = Self.height(count: count, columns: columns, tileHeight: tileHeight, gap: gap)
        guard count > 0, bounds.contains(point), top <= height else { return nil }
        let column = min(columns - 1, Int((point.x - bounds.minX + gap / 2) / (tileWidth + gap)))
        let row = Int((top + gap / 2) / (tileHeight + gap))
        // Vacant cells in the last row share the final live tile's destination.
        return min(count - 1, row * columns + column)
    }
}

@MainActor
class ShelfBoardTile: ShelfControl {
    var rowStride = 1
    var onReorder: ((_ windowPoint: NSPoint, _ finished: Bool) -> Void)?
    var onDragTracking: ((Bool) -> Void)?
    var allowsReordering = false {
        didSet {
            guard oldValue != allowsReordering else { return }
            if !allowsReordering { cancelDrag() }
            window?.invalidateCursorRects(for: self)
        }
    }
    private var press: NSPoint?
    private var dragging = false

    override func resetCursorRects() {
        super.resetCursorRects()
        if allowsReordering { addCursorRect(bounds, cursor: .openHand) }
    }

    override func keyDown(with event: NSEvent) {
        if let moveSelection {
            switch event.specialKey {
            case .upArrow: moveSelection(-rowStride); return
            case .downArrow: moveSelection(rowStride); return
            default: break
            }
        }
        super.keyDown(with: event)
    }

    override func viewWillMove(toWindow newWindow: NSWindow?) {
        if newWindow == nil { cancelDrag() }
        super.viewWillMove(toWindow: newWindow)
    }

    override func mouseDown(with event: NSEvent) {
        guard allowsReordering else { super.mouseDown(with: event); return }
        cancelDrag()
        press = event.locationInWindow
        window?.makeFirstResponder(self)
    }

    override func mouseUp(with event: NSEvent) {
        guard allowsReordering else { super.mouseUp(with: event); return }
        guard press != nil else { return }
        let point = event.locationInWindow
        let shouldReorder = dragging
        cancelDrag()
        if shouldReorder {
            onReorder?(point, true)
        } else if bounds.contains(convert(point, from: nil)) {
            performClick(nil)
        }
    }

    override func mouseDragged(with event: NSEvent) {
        guard allowsReordering else { super.mouseDragged(with: event); return }
        guard let press else { return }
        let point = event.locationInWindow
        let dx = point.x - press.x
        let dy = point.y - press.y
        if !dragging {
            guard hypot(dx, dy) >= 4 else { return }
            dragging = true
            onDragTracking?(true)
        }
        moveAppearance(x: dx, y: dy, opacity: 0.66, z: 1)
        onReorder?(point, false)
    }

    private func cancelDrag() {
        press = nil
        guard dragging else { return }
        dragging = false
        moveAppearance(x: 0, y: 0, opacity: 1, z: 0)
        onDragTracking?(false)
    }

    private func moveAppearance(x: CGFloat, y: CGFloat, opacity: Float, z: CGFloat) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer?.setAffineTransform(CGAffineTransform(translationX: x, y: y))
        layer?.opacity = opacity
        layer?.zPosition = z
        CATransaction.commit()
    }
}
