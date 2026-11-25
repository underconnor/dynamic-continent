import AppKit

@main
@MainActor
private enum ShelfWorldClockChecks {
    static func main() throws {
        let output = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
        guard let identifier = Bundle.main.bundleIdentifier, identifier.hasPrefix("kr.flyjung.DynamicContinent.QA.WorldClock.") else {
            fatalError("Run QA/check-world-clock.sh with an evidence directory.")
        }
        let app = NSApplication.shared
        app.setActivationPolicy(.prohibited)
        UserDefaults.standard.set(DCLanguage.english.rawValue, forKey: DCLanguage.defaultsKey)
        defer { UserDefaults.standard.removePersistentDomain(forName: identifier) }

        let winter = ISO8601DateFormatter().date(from: "2026-01-15T12:30:00Z")!
        let summer = ISO8601DateFormatter().date(from: "2026-07-15T12:30:00Z")!
        let newYork = ShelfWorldClock(zoneIdentifier: "America/New_York")!
        let seoul = ShelfWorldClock(zoneIdentifier: "Asia/Seoul")!
        let london = ShelfWorldClock(zoneIdentifier: "Europe/London")!
        let kolkata = ShelfWorldClock(zoneIdentifier: "Asia/Kolkata")!

        checkPreferences(newYork: newYork, seoul: seoul)
        checkTimes(newYork: newYork, seoul: seoul, london: london, kolkata: kolkata, winter: winter, summer: summer)
        try checkPicker(newYork: newYork, output: output)
        try checkHome(newYork: newYork, seoul: seoul, london: london, instant: summer, output: output)
    }

    private static func checkPreferences(newYork: ShelfWorldClock, seoul: ShelfWorldClock) {
        let old = NotchShelfPreferences.decodeWidgets("tray,clock,packingList,agenda,clock,unknown")
        precondition(old == [.tray, .clock, .packingList, .agenda])
        let first = ShelfWorldClock.setZone(newYork.zoneIdentifier, for: nil, in: old)!
        let duplicate = ShelfWorldClock.setZone(newYork.zoneIdentifier, for: nil, in: first)!
        let firstClock = duplicate[4].worldClock!
        let secondClock = duplicate[5].worldClock!
        precondition(firstClock.id != secondClock.id && firstClock.zoneIdentifier == secondClock.zoneIdentifier)
        let changed = ShelfWorldClock.setZone(seoul.zoneIdentifier, for: firstClock, in: duplicate)!
        precondition(changed[4].id == duplicate[4].id && changed[4].worldClock?.zoneIdentifier == seoul.zoneIdentifier)
        precondition(changed[5] == duplicate[5] && Array(changed.prefix(4)) == old)
        let afterEdit = NotchShelfPreferences.encodeWidgets(changed)
        precondition(NotchShelfPreferences.decodeWidgets(afterEdit) == changed)
        precondition(NotchShelfPreferences.decodeWidgets(afterEdit + ",\(firstClock.id),worldClock|bad-id|Asia/Seoul") == changed)
        precondition(NotchShelfPreferences.validWidgets(changed + [duplicate[4]]) == changed)
        precondition(ShelfWorldClock.setZone("Invalid/Zone", for: nil, in: changed) == nil)

        var state = NotchShelfState()
        state.widgets = changed
        let moved = NotchShelfPreferences.reordered(changed, visible: state.visibleWidgets,
                                                    moving: changed[5], to: .tray)!
        precondition(moved.first == changed[5] && moved[2] == .packingList)
        let catalog = ShelfCatalogKind.widgets.entries(in: state)
        precondition(catalog.contains(.init(item: .worldClock, isAdded: false)))
        precondition(catalog.contains(.init(item: .widget(.clock), isAdded: true)))
        precondition(ShelfCatalogItem.worldClock.matches("세계시각"))
        print("PASS Legacy widget order, independent duplicate clocks, edit, reorder, validation, and persisted round-trip")
    }

    private static func checkTimes(newYork: ShelfWorldClock, seoul: ShelfWorldClock, london: ShelfWorldClock,
                                   kolkata: ShelfWorldClock, winter: Date, summer: Date) {
        var localCalendar = Calendar(identifier: .gregorian)
        localCalendar.timeZone = seoul.timeZone
        func content(_ clock: ShelfWorldClock, _ date: Date) -> NotchShelfWidgetContent {
            .worldClock(clock, now: date, locale: Locale(identifier: "en_US"), calendar: localCalendar, hourCycle: .zeroToTwentyThree)
        }
        precondition(content(newYork, winter).subtitle?.hasSuffix("UTC-05:00") == true)
        precondition(content(newYork, summer).subtitle?.hasSuffix("UTC-04:00") == true)
        precondition(content(newYork, winter).title != content(newYork, summer).title)
        precondition(content(london, winter).subtitle == "UTC")
        precondition(content(london, summer).subtitle?.hasSuffix("UTC+01:00") == true)
        precondition(content(seoul, summer).subtitle?.hasSuffix("UTC+09:00") == true)
        precondition(content(kolkata, summer).subtitle?.hasSuffix("UTC+05:30") == true)
        let localMorning = ISO8601DateFormatter().date(from: "2026-07-15T02:30:00Z")!
        let yesterday = NotchShelfWidgetContent.worldClock(newYork, now: localMorning, calendar: localCalendar)
        precondition(yesterday.subtitle == "Yesterday · UTC-04:00")
        let kiritimati = ShelfWorldClock(zoneIdentifier: "Pacific/Kiritimati")!
        let tomorrow = NotchShelfWidgetContent.worldClock(kiritimati, now: summer, calendar: localCalendar)
        precondition(tomorrow.subtitle == "Tomorrow · UTC+14:00")
        let choices = ShelfWorldClockCity.choices(language: .korean, at: winter)
        precondition(choices.count >= 400)
        precondition(choices.first { $0.matches("대한민국 서울") }?.id == "Asia/Seoul")
        precondition(choices.first { $0.matches("미국 NYC") }?.id == "America/New_York")
        precondition(choices.first { $0.matches("서울 Seoul Asia/Seoul") }?.id == "Asia/Seoul")
        precondition(choices.contains { $0.id == "Asia/Kolkata" && $0.matches("UTC+05:30 콜카타") })
        precondition(choices.contains { $0.id == "Europe/Kyiv" && $0.matches("키이우") })
        let busan = choices.first { $0.matches("Busan 부산") }!
        precondition(busan.title == "부산" && busan.zoneIdentifier == "Asia/Seoul")
        let savedBusan = ShelfWorldClock.setZone(busan.zoneIdentifier, cityIdentifier: busan.cityIdentifier, for: nil, in: [])!
        let encoded = NotchShelfPreferences.encodeWidgets(savedBusan)
        let reopened = NotchShelfPreferences.decodeWidgets(encoded)[0].worldClock!
        precondition(ShelfWorldClockCity.name(for: reopened.zoneIdentifier, city: reopened.cityIdentifier, language: .english) == "Busan")
        precondition(choices.first { $0.matches("San Francisco 샌프란시스코") }?.zoneIdentifier == "America/Los_Angeles")
        precondition(choices.first { $0.matches("Beijing 북경") }?.zoneIdentifier == "Asia/Shanghai")
        let east = ShelfWorldClockCity.filter(choices, matching: "GMT +5").first!
        let west = ShelfWorldClockCity.filter(choices, matching: "UTC−5").first!
        precondition(east.id == "Etc/GMT-5" && east.title == "UTC+05:00" && !east.detail.contains("Etc/"))
        precondition(west.id == "Etc/GMT+5" && west.title == "UTC-05:00" && !west.detail.contains("Etc/"))
        precondition(!west.matches("GMT+5"))
        print("PASS Native IANA time zones, DST, date boundaries, half-hour offsets, and Korean/English city, country and zone lookup")
    }

    private static func checkPicker(newYork: ShelfWorldClock, output: URL) throws {
        var choice: String?
        let picker = ShelfWorldClockPicker(clock: newYork) { choice = $0.zoneIdentifier }
        stylePickerFixture(picker)
        let window = fixtureWindow(containing: picker, size: NSSize(width: 412, height: 330))
        let search = descendants(picker).compactMap { $0 as? NSSearchField }.first!
        let table = descendants(picker).compactMap { $0 as? NSTableView }.first!
        let button = descendants(picker).compactMap { $0 as? NSButton }
            .first { $0.accessibilityIdentifier() == "ShelfWorldClockConfirm" }!
        let initialRow = table.selectedRow
        precondition(window.makeFirstResponder(search))
        checkSelectionCue(table, at: initialRow, expected: true)
        button.performClick(nil)
        precondition(choice == newYork.zoneIdentifier)

        precondition(window.makeFirstResponder(table))
        let down = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
                                    windowNumber: window.windowNumber, context: nil, characters: "\u{F701}",
                                    charactersIgnoringModifiers: "\u{F701}", isARepeat: false, keyCode: 125)!
        table.keyDown(with: down)
        precondition(table.selectedRow == initialRow + 1)
        checkSelectionCue(table, at: initialRow, expected: false)
        checkSelectionCue(table, at: initialRow + 1, expected: true)

        let row = table.rect(ofRow: initialRow - 1)
        let clickLocation = table.convert(NSPoint(x: row.midX, y: row.midY), to: nil)
        func mouse(_ type: NSEvent.EventType) -> NSEvent {
            NSEvent.mouseEvent(with: type, location: clickLocation, modifierFlags: [],
                               timestamp: ProcessInfo.processInfo.systemUptime,
                               windowNumber: window.windowNumber, context: nil, eventNumber: 1, clickCount: 1,
                               pressure: type == .leftMouseUp ? 0 : 1)!
        }
        NSApp.postEvent(mouse(.leftMouseUp), atStart: true)
        table.mouseDown(with: mouse(.leftMouseDown))
        precondition(table.selectedRow == initialRow - 1)
        precondition(window.makeFirstResponder(search))
        checkSelectionCue(table, at: initialRow + 1, expected: false)
        checkSelectionCue(table, at: initialRow - 1, expected: true)

        search.stringValue = "World-clock QA invalid"
        search.sendAction(search.action, to: search.target)
        precondition(!button.isEnabled && table.numberOfRows == 0)
        search.stringValue = "대한민국 서울"
        search.sendAction(search.action, to: search.target)
        precondition(button.isEnabled && table.numberOfRows == 1)
        checkSelectionCue(table, at: 0, expected: true)
        button.performClick(nil)
        precondition(choice == "Asia/Seoul")
        try capture(picker, to: output.appendingPathComponent("world-clock-picker-en.png"))
        UserDefaults.standard.set(DCLanguage.korean.rawValue, forKey: DCLanguage.defaultsKey)
        let koreanPicker = ShelfWorldClockPicker(clock: nil) { _ in }
        stylePickerFixture(koreanPicker)
        let koreanWindow = fixtureWindow(containing: koreanPicker, size: NSSize(width: 412, height: 330))
        try capture(koreanPicker, to: output.appendingPathComponent("world-clock-picker-ko.png"))
        withExtendedLifetime((window, koreanWindow)) {}
        print("PASS Native picker preselection, search, confirmation, and visible AX-matched checkmarks after keyboard and mouse selection")
    }

    private static func checkSelectionCue(_ table: NSTableView, at row: Int, expected: Bool) {
        table.layoutSubtreeIfNeeded()
        table.displayIfNeeded()
        guard let view = table.view(atColumn: 0, row: row, makeIfNecessary: false) else {
            preconditionFailure("Expected a visible cell at row \(row)")
        }
        let mark = view.subviews.compactMap { $0 as? NSImageView }.first!
        precondition(mark.isHidden != expected && !mark.isAccessibilityElement())
        let selected = table.selectedRowIndexes
        precondition(selected.count == 1 && selected.contains(row) == expected)
        // AppKit's Objective-C result holds private row proxies.
        let accessibilityRows = table.perform(#selector(NSTableView.accessibilitySelectedRows))?.takeUnretainedValue() as? NSArray
        let proxy = accessibilityRows?.firstObject as? NSObject
        let index = proxy?.perform(NSSelectorFromString("accessibilityAttributeValue:"),
                                   with: NSAccessibility.Attribute.index.rawValue)?.takeUnretainedValue() as? NSNumber
        precondition(accessibilityRows?.count == 1 && index?.intValue == selected.first,
                     "Expected AX selection at \(selected.first ?? -1), received \(index?.intValue ?? -1)")
    }

    private static func checkHome(newYork: ShelfWorldClock, seoul: ShelfWorldClock, london: ShelfWorldClock,
                                  instant: Date, output: URL) throws {
        var state = NotchShelfState()
        var configured: ShelfWorldClock?
        var actions: [NotchShelfAction] = []
        let shelf = NotchShelfView(onAction: { actions.append($0) }, onPage: { _ in })
        shelf.onConfigureWorldClock = { configured = $0 }
        let window = fixtureWindow(containing: shelf, size: NotchShelfView.panelSize)
        shelf.setExpanded(true, animated: false)
        let duplicate = ShelfWorldClock(zoneIdentifier: newYork.zoneIdentifier)!
        state.widgets = [.clock, .worldClock(seoul), .worldClock(newYork), .worldClock(duplicate), .worldClock(london)]
        var localCalendar = Calendar(identifier: .gregorian)
        localCalendar.timeZone = seoul.timeZone
        state.widgetContent[.clock] = .clock(now: instant, calendar: localCalendar, hourCycle: .zeroToTwentyThree)
        for widget in state.widgets {
            if let clock = widget.worldClock {
                state.widgetContent[widget] = .worldClock(clock, now: instant, calendar: localCalendar, hourCycle: .zeroToTwentyThree)
            }
        }
        shelf.update(state: state, page: .dashboard, feedback: nil, animated: false)
        let first = widgetTile(newYork, in: shelf)
        let second = widgetTile(duplicate, in: shelf)
        precondition(first !== second && (first.accessibilityValue() as? String) == (second.accessibilityValue() as? String))
        first.performClick(nil)
        precondition(configured == newYork)
        second.performClick(nil)
        precondition(configured == duplicate)
        precondition(widgetTile(seoul, in: shelf).accessibilityValue() as? String == "21:30 · UTC+09:00")
        try capture(shelf, crop: shelf.bodySize, to: output.appendingPathComponent("world-clocks-home-ko.png"))

        UserDefaults.standard.set(DCLanguage.english.rawValue, forKey: DCLanguage.defaultsKey)
        state.widgets += (0..<16).map { _ in .worldClock(ShelfWorldClock(zoneIdentifier: "Asia/Tokyo")!) }
        for widget in state.widgets where state.widgetContent[widget] == nil {
            if let clock = widget.worldClock {
                state.widgetContent[widget] = .worldClock(clock, now: instant, calendar: localCalendar, hourCycle: .zeroToTwentyThree)
            }
        }
        shelf.update(state: state, page: .dashboard, feedback: nil, animated: false)
        precondition(shelf.bodySize.height <= NotchShelfView.panelSize.height - NotchDropGeometry.shelfFeedbackHeight)
        let last = widgetTile(state.widgets.last!.worldClock!, in: shelf)
        let scroll = last.enclosingScrollView!
        precondition(scroll.hasVerticalScroller)
        precondition(first.visibleRect == first.bounds && last.visibleRect.isEmpty)
        precondition(window.makeFirstResponder(last))
        precondition(last.visibleRect == last.bounds && first.visibleRect.isEmpty)
        let edit = descendants(shelf).compactMap { $0 as? NSButton }
            .first { $0.accessibilityLabel() == DCText("위젯 편집") }!
        edit.performClick(nil)
        let key = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
                                   windowNumber: window.windowNumber, context: nil, characters: "\u{F702}",
                                   charactersIgnoringModifiers: "\u{F702}", isARepeat: false, keyCode: 123)!
        last.keyDown(with: key)
        guard case .setWidgets(let reordered) = actions.last else { preconditionFailure("Keyboard reorder was not sent") }
        precondition(reordered[reordered.count - 2] == state.widgets.last)
        let remove = descendants(shelf).compactMap { $0 as? NSButton }
            .first { $0.superview === last.superview && $0.frame.midY < last.frame.maxY && $0.frame.midY > last.frame.midY
                && $0.frame.midX > last.frame.midX && $0.frame.midX < last.frame.maxX && $0.bounds.width == 24 }!
        remove.performClick(nil)
        precondition(actions.last == .setWidgets(Array(state.widgets.dropLast())))
        try capture(shelf, crop: shelf.bodySize, to: output.appendingPathComponent("world-clocks-overflow.png"))
        print("PASS Dashboard has independent clock tiles, bounded scrolling, keyboard focus, reorder and remove")
    }

    private static func widgetTile(_ clock: ShelfWorldClock, in shelf: NotchShelfView) -> NSButton {
        descendants(shelf).compactMap { $0 as? NSButton }
            .first { $0.accessibilityIdentifier() == NotchShelfWidget.worldClock(clock).id }!
    }

    private static func stylePickerFixture(_ picker: ShelfWorldClockPicker) {
        picker.appearance = NSAppearance(named: .aqua)
        picker.wantsLayer = true
        picker.effectiveAppearance.performAsCurrentDrawingAppearance {
            picker.layer?.backgroundColor = NSColor.windowBackgroundColor.cgColor
        }
    }

    private static func descendants(_ view: NSView) -> [NSView] {
        [view] + view.subviews.flatMap(descendants)
    }

    private static func fixtureWindow(containing view: NSView, size: NSSize) -> NSWindow {
        let window = NSWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: .borderless,
                              backing: .buffered, defer: false)
        let right = NSScreen.screens.map { $0.frame.maxX }.max() ?? 0
        window.setFrame(NSRect(origin: NSPoint(x: right + 1024, y: 0), size: size), display: false)
        window.contentView = view
        view.layoutSubtreeIfNeeded()
        window.orderBack(nil)
        return window
    }

    private static func capture(_ view: NSView, crop: NSSize? = nil, to url: URL) throws {
        view.layoutSubtreeIfNeeded()
        view.displayIfNeeded()
        let bounds = crop.map {
            NSRect(x: view.bounds.midX - $0.width / 2, y: view.bounds.maxY - $0.height, width: $0.width, height: $0.height)
        } ?? view.bounds
        let image = view.bitmapImageRepForCachingDisplay(in: bounds)!
        view.cacheDisplay(in: bounds, to: image)
        try image.representation(using: .png, properties: [:])!.write(to: url)
    }
}
