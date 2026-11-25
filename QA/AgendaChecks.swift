import AppKit
import EventKit
import SwiftUI

// Run with QA/check-agenda.sh, which bundles the app's translation resources with the fixture.
@main
@MainActor
struct AgendaChecks {
    private static let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Seoul")!
        return calendar
    }()
    private static let now = ISO8601DateFormatter().date(from: "2026-11-24T02:00:00Z")!

    static func main() {
        UserDefaults.standard.register(defaults: [DCLanguage.defaultsKey: DCLanguage.korean.rawValue])
        let app = NSApplication.shared
        let embeddedOnly = CommandLine.arguments.contains("--embedded-only")
        app.setActivationPolicy(embeddedOnly ? .prohibited : .accessory)
        Task { @MainActor in
            await checkAccess()
            await checkCalendar()
            checkMonthGrid()
            await checkSelectedDates()
            await checkReminders()
            let folder = CommandLine.arguments.dropFirst().first.map { URL(fileURLWithPath: $0, isDirectory: true) }
            do {
                if let folder { try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true) }
                if !embeddedOnly { try await checkViews(evidence: folder) }
                try await checkEmbeddedKeyboard(evidence: folder)
                try await checkEmbeddedViews(evidence: folder)
            } catch {
                fatalError("Agenda view checks failed: \(error)")
            }
            print("All synthetic agenda checks passed. Only the fixture source was used.")
            exit(EXIT_SUCCESS)
        }
        app.run()
    }

    private final class OffscreenWindow: NSWindow {
        override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }
    }

    private static func checkEmbeddedKeyboard(evidence: URL?) async throws {
        let defaults = UserDefaults.standard
        let previous = defaults.volatileDomain(forName: UserDefaults.argumentDomain)
        defer { defaults.setVolatileDomain(previous, forName: UserDefaults.argumentDomain) }
        for language in [DCLanguage.korean, .english] {
            defaults.setVolatileDomain([DCLanguage.defaultsKey: language.rawValue], forName: UserDefaults.argumentDomain)
            try await checkEmbeddedKeyboard(language: language, evidence: evidence)
        }
    }

    private static func checkEmbeddedKeyboard(language: DCLanguage, evidence: URL?) async throws {
        var backCount = 0
        var connectionsCount = 0
        var bridgedBacktabs = 0
        let shell = NotchInlineDetailView { backCount += 1 }
        let root = NotchShelfPanelRoot()
        let window = NotchPanel(content: root, level: .floating, acceptsKeyboard: true, onBacktab: {
            guard shell.focusBackFromFirstDetailControl() else { return false }
            bridgedBacktabs += 1
            return true
        })
        window.setFrame(NSRect(x: 50_085, y: 0, width: 350, height: 224), display: false)
        let shelf = NotchShelfView(onAction: { _ in }, onPage: { _ in })
        shelf.frame = root.bounds
        shelf.autoresizingMask = [.width, .height]
        root.addSubview(shelf)
        shell.frame = root.bounds
        shell.autoresizingMask = [.width, .height]
        shell.isHidden = true
        root.addSubview(shell)
        let fixture = Fixture()
        let store = makeStore(fixture)
        precondition(NSScreen.screens.allSatisfy { !$0.frame.intersects(window.frame) })

        func show(_ kind: AgendaKind) -> NSView {
            window.makeFirstResponder(nil)
            shelf.isHidden = true
            shell.isHidden = false
            let host = NSHostingView(rootView:
                ShelfAgendaView(store: store, kind: kind, embedded: true,
                                openConnections: { connectionsCount += 1 })
                    .environment(\.accessibilityEnabled, true))
            shell.display(host, title: kind.title, symbol: kind == .calendar ? "calendar" : "list.bullet.circle")
            root.layoutSubtreeIfNeeded()
            window.recalculateKeyViewLoop()
            return host
        }

        func send(_ characters: String, _ code: UInt16, modifiers: NSEvent.ModifierFlags = []) {
            // The prohibited fixture can lose its offscreen key window between run-loop turns.
            if !window.isKeyWindow { window.makeKey() }
            precondition(window.isKeyWindow, "The fixture must be key before delivering its synthetic event")
            let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: modifiers, timestamp: 0,
                                         windowNumber: window.windowNumber, context: nil, characters: characters,
                                         charactersIgnoringModifiers: characters, isARepeat: false, keyCode: code)!
            window.sendEvent(event)
        }

        func clickBlankSpace() {
            let location = NSPoint(x: 1, y: 1)
            for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                let event = NSEvent.mouseEvent(with: type, location: location, modifierFlags: [], timestamp: 0,
                                               windowNumber: window.windowNumber, context: nil, eventNumber: 0,
                                               clickCount: 1, pressure: 0)!
                window.sendEvent(event)
            }
        }

        func focus(_ label: String, in host: NSView) -> Bool {
            guard let control = button(named: label, in: host) else { return false }
            return (control as AnyObject).isAccessibilityFocused?() == true
        }

        func expectFocus(_ label: String, in host: NSView, after input: String) async {
            for _ in 0..<100 {
                if focus(label, in: host) { return }
                try? await Task.sleep(for: .milliseconds(20))
            }
            let focused = elements(in: host).filter { ($0 as AnyObject).isAccessibilityFocused?() == true }
                .flatMap(names(for:))
            preconditionFailure("Expected \(label) after \(input). AX focus \(focused), key window \(window.isKeyWindow), first responder \(String(describing: window.firstResponder)).")
        }

        func tab(to label: String, in host: NSView, backwards: Bool = false) async {
            send(backwards ? "\u{19}" : "\t", 48, modifiers: backwards ? .shift : [])
            await expectFocus(label, in: host, after: backwards ? "Shift-Tab" : "Tab")
        }

        window.orderFrontRegardless()
        window.makeKey()
        defer { window.orderOut(nil) }
        shelf.focusFirstControl()
        shell.setDestinationSize(CGSize(width: 520, height: 298))
        clickBlankSpace()
        let calendar = show(.calendar)
        shell.focusDetail(prefersInput: false)
        guard let back = window.firstResponder as? NotchInlineBackControl else {
            preconditionFailure("Pointer navigation should retain the native Back traversal entry")
        }
        precondition(back.focusRingType == .none && !back.showsKeyboardFocus)
        for step in 1...12 {
            let width = 350 + CGFloat(step) / 12 * 170
            let height = 224 + CGFloat(step) / 12 * 74
            window.setFrame(NSRect(x: 50_260 - width / 2, y: 298 - height, width: width, height: height), display: true)
            root.layoutSubtreeIfNeeded()
            precondition(calendar.bounds.size == CGSize(width: 496, height: 244))
            let outline = NotchDropGeometry.shelfOutline(in: shell.bounds)
            let controls = shell.subviews.filter { $0 === back || $0 is NSImageView || $0 is NSTextField }
            for control in controls {
                let frame = control.frame
                for x in [frame.minX, frame.maxX] {
                    for y in [frame.minY, frame.maxY] {
                        precondition(outline.contains(NSPoint(x: x, y: y)), "Each header control fits inside the panel")
                    }
                }
            }
            try? await Task.sleep(for: .milliseconds(16))
        }
        let connect = DCText("연결 설정 열기")
        let today = DCText("오늘로 이동")
        let previous = DCText("이전 달")
        let next = DCText("다음 달")
        await waitUntil { button(named: connect, in: calendar) != nil }
        precondition(window.firstResponder === back && back.accessibilityLabel() == DCText("뒤로"))
        if language == .korean { try capture(shell, name: "island-calendar-pointer-focus", in: evidence) }
        send("\r", 36)
        send("\u{3}", 76)
        send(" ", 49)
        precondition(backCount == 3, "Return, keypad Enter, and Space on the focused AppKit Back must activate it")

        await tab(to: today, in: calendar)
        send("\u{19}", 48, modifiers: .shift)
        await waitUntil { window.firstResponder === back }
        precondition(bridgedBacktabs == 1 && back.showsKeyboardFocus)
        if language == .korean { try capture(shell, name: "island-calendar-keyboard-focus", in: evidence) }
        window.resignKey()
        precondition(!back.showsKeyboardFocus)
        window.becomeKey()
        precondition(back.showsKeyboardFocus)
        clickBlankSpace()
        precondition(window.firstResponder === back && !back.showsKeyboardFocus)
        await tab(to: today, in: calendar)
        send("\t", 48, modifiers: .shift)
        await waitUntil { window.firstResponder === back }
        precondition(bridgedBacktabs == 2)
        await tab(to: today, in: calendar)
        await tab(to: previous, in: calendar)
        send(" ", 49)
        await waitUntil { button(named: dayLabel(date(2026, 10, 1)), in: calendar) != nil }
        await tab(to: next, in: calendar)
        await tab(to: dayLabel(date(2026, 10, 1)), in: calendar)
        await tab(to: next, in: calendar, backwards: true)
        send("\r", 36)
        await waitUntil { button(named: dayLabel(now), in: calendar) != nil }
        await tab(to: dayLabel(now), in: calendar)
        let tomorrow = date(2026, 11, 25)
        send("\u{f703}", 124)
        await waitUntil {
            focus(dayLabel(tomorrow), in: calendar) && button(named: dayLabel(tomorrow), in: calendar).map(isSelected) == true
        }
        let nextWeek = date(2026, 12, 2)
        for step in 0..<5 {
            let forward = step.isMultiple(of: 2)
            let destination = forward ? nextWeek : tomorrow
            send(forward ? "\u{f701}" : "\u{f700}", forward ? 125 : 126)
            await waitUntil { names(in: calendar).contains(monthLabel(destination)) }
            await waitUntil { button(named: dayLabel(destination), in: calendar).map(isSelected) == true }
            await expectFocus(dayLabel(destination), in: calendar, after: forward ? "Down across month" : "Up across month")
        }
        await tab(to: connect, in: calendar)
        let openCalendar = DCText("%@ 앱 열기", AgendaKind.calendar.title)
        await tab(to: openCalendar, in: calendar)
        send("\t", 48)
        await waitUntil { window.firstResponder === back }
        await tab(to: openCalendar, in: calendar, backwards: true)
        await tab(to: connect, in: calendar, backwards: true)
        send(" ", 49)
        precondition(connectionsCount == 1 && fixture.requests.isEmpty && bridgedBacktabs == 2)
        print("Calendar focus (\(language.languageCode)): Back outline follows pointer/keyboard and window state, header fits during opening, Tab and Back remain reachable, and arrows repeatedly move focus and selection across months. Full Keyboard Access: \(NSApp.isFullKeyboardAccessEnabled).")

        let reminders = show(.reminders)
        await waitUntil { button(named: connect, in: reminders) != nil }
        shell.focusDetail(prefersInput: false)
        await tab(to: connect, in: reminders)
        send("\u{19}", 48, modifiers: .shift)
        await waitUntil { window.firstResponder === back }
        precondition(bridgedBacktabs == 3)
        await tab(to: connect, in: reminders)
        await tab(to: DCText("%@ 앱 열기", AgendaKind.reminders.title), in: reminders)
        await tab(to: connect, in: reminders, backwards: true)
        send("\r", 36)
        precondition(connectionsCount == 2 && fixture.requests.isEmpty)
        let reminder = ShelfAgendaReminder(id: "keyboard", title: "Fixture", list: nil, due: nil, canComplete: true)
        let nextReminder = ShelfAgendaReminder(id: "next", title: "Next fixture", list: nil, due: nil, canComplete: true)
        fixture.items = [reminder, nextReminder]
        await store.enableFromSettings(.reminders)
        await waitUntil { button(named: reminder.completionLabel, in: reminders) != nil }
        shell.focusDetail(prefersInput: false)
        await tab(to: reminder.completionLabel, in: reminders)
        send(" ", 49)
        await waitUntil { fixture.writes == [reminder.id] && focus(nextReminder.completionLabel, in: reminders) }
        send(" ", 49)
        await waitUntil { fixture.writes == [reminder.id, nextReminder.id] && focus(DCText("새로 고침"), in: reminders) }
        print("Reminders keyboard: native Back through the footer, Return on Connections, and Space completes items while moving focus to the next item or refresh.")
    }

    private static func checkEmbeddedViews(evidence: URL?) async throws {
        let defaults = UserDefaults.standard
        let previous = defaults.volatileDomain(forName: UserDefaults.argumentDomain)
        defer { defaults.setVolatileDomain(previous, forName: UserDefaults.argumentDomain) }

        for language in [DCLanguage.korean, .english] {
            defaults.setVolatileDomain([DCLanguage.defaultsKey: language.rawValue], forName: UserDefaults.argumentDomain)
            let code = language.languageCode
            let dark = language == .korean
            let fixture = Fixture()
            var fixtureCalendar = calendar
            fixtureCalendar.firstWeekday = 1
            let store = ShelfAgendaStore(source: fixture, now: { now }, calendar: { fixtureCalendar })
            var openConnectionsCount = 0
            let width: CGFloat = 496
            let (calendarWindow, view) = embed(store, .calendar, width: width, dark: dark) { openConnectionsCount += 1 }
            defer { calendarWindow.orderOut(nil) }

            let connect = DCText("연결 설정 열기")
            let today = DCText("오늘로 이동")
            let next = DCText("다음 달")
            let refresh = DCText("새로 고침")
            await waitUntil { button(named: connect, in: view) != nil && view.bounds.size == CGSize(width: width, height: 244) }
            precondition(!names(in: view).contains(AgendaKind.calendar.title), "Shelf chrome already provides the calendar title")
            let chromeTitles = calendarWindow.contentView!.subviews.compactMap { ($0 as? NSTextField)?.stringValue }
            precondition(chromeTitles == [AgendaKind.calendar.title])
            let back = calendarWindow.contentView!.subviews.first { $0 is ShelfControl } as? ShelfControl
            precondition(back?.accessibilityLabel() == DCText("뒤로"))
            press(connect, in: view)
            precondition(openConnectionsCount == 1 && fixture.requests.isEmpty && fixture.eventQueries.isEmpty)
            try capture(view, name: "embedded-calendar-off-\(code)", in: evidence)

            await store.enableFromSettings(.calendar)
            await waitUntil {
                guard case .loaded = store.calendarAgenda else { return false }
                return button(named: refresh, in: view) != nil
            }
            try capture(view, name: "embedded-calendar-empty-\(code)", in: evidence)
            await waitUntil { names(in: view).contains(DCText("오늘 일정이 없습니다.")) }
            let tomorrow = date(2026, 11, 25)
            let allDayTitle = dark ? "학교 축제" : "University festival"
            let nextTitle = dark ? "프로젝트 회의" : "Project meeting"
            let nextDayTitle = dark ? "논문 제출" : "Submit research paper"
            fixture.events = [
                event(allDayTitle, start: calendar.startOfDay(for: now), end: tomorrow, allDay: true),
                event(nextTitle, start: now + 3_600, end: now + 5_400),
                event(nextDayTitle, start: tomorrow + 3_600, end: tomorrow + 7_200)
            ]
            press(refresh, in: view)
            await waitUntil {
                names(in: view).contains { $0.contains(nextTitle) && $0.contains(DCText("다음 일정")) }
            }
            precondition(names(in: view).contains { $0.contains(allDayTitle) && $0.contains(DCText("종일")) })
            let todayDate = button(named: dayLabel(now), in: view)!
            precondition(isSelected(todayDate) && names(for: todayDate).contains(DCText("오늘")))
            let novemberRows = monthRowCenters(containing: now, calendar: fixtureCalendar, in: view)
            try capture(calendarWindow.contentView!, name: "island-calendar-today-\(code)", in: evidence)
            press(dayLabel(tomorrow), in: view)
            await waitUntil {
                button(named: dayLabel(tomorrow), in: view).map(isSelected) == true &&
                    names(in: view).contains { $0.contains(nextDayTitle) }
            }
            let unselectedToday = button(named: dayLabel(now), in: view)!
            precondition(!isSelected(unselectedToday) && names(for: unselectedToday).contains(DCText("오늘")))
            try capture(calendarWindow.contentView!, name: "island-calendar-today-unselected-\(code)", in: evidence)
            press(today, in: view)
            await waitUntil { button(named: dayLabel(now), in: view).map(isSelected) == true }
            let december = date(2026, 12, 1)
            press(dayLabel(december), in: view)
            await waitUntil {
                names(in: view).contains(monthLabel(december)) &&
                    button(named: dayLabel(december), in: view).map(isSelected) == true
            }
            press(next, in: view)
            let lastDay = date(2027, 1, 31)
            let eventTitle = dark ? "기말 프로젝트 제출" : "Submit the final project"
            fixture.events = [event(eventTitle, start: lastDay + 45_000, end: lastDay + 46_800)]
            await waitUntil { names(in: view).contains(monthLabel(lastDay)) }
            press(dayLabel(lastDay), in: view)
            await waitUntil { names(in: view).contains(where: { $0.contains(eventTitle) }) }
            let lastDayButton = button(named: dayLabel(lastDay), in: view)!
            precondition(isSelected(lastDayButton))
            let openCalendar = button(named: DCText("%@ 앱 열기", AgendaKind.calendar.title), in: view)!
            if let dayFrame = (lastDayButton as AnyObject).accessibilityFrame?(),
               let footerFrame = (openCalendar as AnyObject).accessibilityFrame?() {
                precondition(dayFrame.minY - footerFrame.maxY >= 14, "The last week clears the footer buttons")
            } else {
                preconditionFailure("Calendar must expose frames for the last day and footer action")
            }
            precondition(monthRowCenters(containing: lastDay, calendar: fixtureCalendar, in: view) == novemberRows)
            precondition(fixture.eventQueries.last == fixtureCalendar.dateInterval(of: .day, for: lastDay))
            try capture(view, name: "embedded-calendar-six-weeks-\(code)", in: evidence)
            try capture(calendarWindow.contentView!, name: "island-calendar-six-weeks-\(code)", in: evidence)
            let additionalTitle = dark ? "동아리 모임" : "Club meeting"
            fixture.events += (1...6).map { index in
                let start = lastDay + 48_000 + Double(index) * 1_800
                return event("\(additionalTitle) \(index)", start: start, end: start + 900)
            }
            press(refresh, in: view)
            await waitUntil { names(in: view).contains(where: { $0.contains("\(additionalTitle) 1") }) }
            try capture(calendarWindow.contentView!, name: "island-calendar-scroll-\(code)", in: evidence)
            let decemberLastDay = date(2026, 12, 31)
            press(dayLabel(decemberLastDay), in: view)
            await waitUntil {
                names(in: view).contains(monthLabel(decemberLastDay)) &&
                    button(named: dayLabel(decemberLastDay), in: view).map(isSelected) == true
            }
            press(today, in: view)
            await waitUntil { button(named: dayLabel(now), in: view) != nil && names(in: view).contains(DCText("오늘 일정이 없습니다.")) }
            fixture.fetchThrows = true
            press(refresh, in: view)
            await waitUntil { names(in: view).contains(DCText("캘린더를 불러오지 못했습니다. 새로 고침해 주세요.")) }
            fixture.fetchThrows = false
            fixture.permissions[.calendar] = .denied
            store.updateAccess()
            await waitUntil { names(in: view).contains(DCText("시스템 설정의 개인정보 보호 및 보안에서 %@ 접근을 허용해 주세요.", AgendaKind.calendar.title)) }
            precondition(fixture.requests == [.calendar])
            calendarWindow.orderOut(nil)

            let february = date(2026, 2, 1)
            let shortMonthStore = ShelfAgendaStore(source: Fixture(), now: { february }, calendar: { fixtureCalendar })
            let (shortMonthWindow, shortMonthView) = embed(shortMonthStore, .calendar, width: width, dark: dark) {}
            defer { shortMonthWindow.orderOut(nil) }
            await waitUntil { button(named: dayLabel(date(2026, 3, 14)), in: shortMonthView) != nil }
            precondition(monthRowCenters(containing: february, calendar: fixtureCalendar, in: shortMonthView) == novemberRows)
            try capture(shortMonthWindow.contentView!, name: "island-calendar-four-weeks-\(code)", in: evidence)
            shortMonthWindow.orderOut(nil)

            let (reminderWindow, reminderView) = embed(store, .reminders, width: 412, dark: dark) { openConnectionsCount += 1 }
            defer { reminderWindow.orderOut(nil) }
            await waitUntil { button(named: connect, in: reminderView) != nil && reminderView.bounds.height == 112 }
            try capture(reminderView, name: "embedded-reminders-off-\(code)", in: evidence)
            try capture(reminderWindow.contentView!, name: "island-reminders-off-\(code)", in: evidence)
            precondition(fixture.requests == [.calendar] && fixture.reminderReads == 0)
            await store.enableFromSettings(.reminders)
            await waitUntil { names(in: reminderView).contains(DCText("완료할 미리 알림이 없습니다.")) }
            let writable = dark ? "팀 공유 문서 정리" : "Review the shared team document"
            let readonly = dark ? "학회 일정 확인" : "Check the conference schedule"
            let due = ShelfAgendaReminder.Due(components: .init(year: 2026, month: 11, day: 25, hour: 13), calendar: calendar)
            fixture.items = [ShelfAgendaReminder(id: "write", title: writable, list: dark ? "업무" : "Work",
                                                 due: due, canComplete: true),
                             ShelfAgendaReminder(id: "read", title: readonly, list: dark ? "개인" : "Personal",
                                                 due: nil, canComplete: false)]
            press(refresh, in: reminderView)
            let complete = DCText("%@ 완료로 표시", writable)
            await waitUntil { button(named: complete, in: reminderView) != nil }
            precondition(button(named: DCText("%@ 완료로 표시", readonly), in: reminderView) == nil && fixture.writes.isEmpty)
            precondition(names(in: reminderView).contains(where: { $0.contains(DCText("읽기 전용")) }))
            await waitUntil { reminderView.bounds.height == 155 }
            try capture(reminderView, name: "embedded-reminders-filled-\(code)", in: evidence)
            try capture(reminderWindow.contentView!, name: "island-reminders-filled-\(code)", in: evidence)
            let shortList = fixture.items
            fixture.items += (1...8).map {
                ShelfAgendaReminder(id: "extra-\($0)", title: dark ? "할 일 \($0)" : "Item \($0)",
                                    list: dark ? "합성 목록" : "Sample list", due: nil, canComplete: true)
            }
            press(refresh, in: reminderView)
            await waitUntil { reminderIDs(store).count == 10 && names(in: reminderView).contains(DCText("미완료 %d개", 10)) }
            await waitUntil { reminderView.bounds.height == 221 }
            await waitUntil { button(named: complete, in: reminderView) != nil }
            try capture(reminderView, name: "embedded-reminders-scroll-\(code)", in: evidence)
            fixture.items = shortList
            press(refresh, in: reminderView)
            await waitUntil { button(named: complete, in: reminderView) != nil }
            fixture.writeThrows = true
            press(complete, in: reminderView)
            await waitUntil { names(in: reminderView).contains(where: { $0.contains(DCText("%@ 완료를 저장하지 못했습니다. 다시 시도해 주세요.", writable)) }) }
            precondition(button(named: complete, in: reminderView) != nil && !shownCompletedReminder(writable, in: reminderView))
            fixture.writeThrows = false
            fixture.holdNextFetch = true
            press(refresh, in: reminderView)
            await waitUntil { fixture.pendingFetch != nil }
            press(complete, in: reminderView)
            fixture.finishFetch()
            await waitUntil {
                fixture.writes == ["write", "write"] && reminderIDs(store) == ["read"] &&
                    shownCompletedReminder(writable, in: reminderView) && button(named: complete, in: reminderView) == nil
            }
            precondition(names(in: reminderView).contains(DCText("미완료 %d개 · 완료 %d개", 1, 1)))
            await waitUntil { reminderView.bounds.height == 155 }
            try capture(reminderWindow.contentView!, name: "island-reminders-completed-\(code)", in: evidence)

            let secondTitle = dark ? "결과 검토" : "Review results"
            let second = reminder("second", title: secondTitle)
            fixture.items.append(second)
            press(refresh, in: reminderView)
            await waitUntil { button(named: second.completionLabel, in: reminderView) != nil }
            press(second.completionLabel, in: reminderView)
            await waitUntil { shownCompletedReminder(secondTitle, in: reminderView) }

            // Reopen one of the two reminders in the simulated companion app.
            fixture.items = shortList
            NotificationCenter.default.post(name: .EKEventStoreChanged, object: nil)
            await waitUntil {
                reminderIDs(store) == ["write", "read"] && button(named: complete, in: reminderView) != nil &&
                    shownCompletedReminder(secondTitle, in: reminderView) && !shownCompletedReminder(writable, in: reminderView)
            }
            precondition(fixture.writes == ["write", "write", "second"])
            fixture.fetchThrows = true
            press(refresh, in: reminderView)
            await waitUntil { names(in: reminderView).contains(DCText("미리 알림을 불러오지 못했습니다. 새로 고침해 주세요.")) }
            precondition(shownCompletedReminder(secondTitle, in: reminderView) && !shownCompletedReminder(writable, in: reminderView))
            fixture.fetchThrows = false
            fixture.items = []
            press(refresh, in: reminderView)
            await waitUntil { names(in: reminderView).contains(DCText("완료된 항목")) }
            precondition(shownCompletedReminder(secondTitle, in: reminderView) && !shownCompletedReminder(writable, in: reminderView))
            (reminderWindow.contentView as? NotchInlineDetailView)?.detachDetail()
            reminderWindow.orderOut(nil)
            let (reopenedWindow, reopenedReminders) = embed(store, .reminders, width: 412, dark: dark) {}
            defer { reopenedWindow.orderOut(nil) }
            await waitUntil { names(in: reopenedReminders).contains(DCText("완료할 미리 알림이 없습니다.")) }
            await waitUntil { reopenedReminders.bounds.height == 112 }
            precondition(!names(in: reopenedReminders).contains { $0.contains(writable) || $0.contains(secondTitle) })
            try capture(reopenedReminders, name: "embedded-reminders-empty-\(code)", in: evidence)
            fixture.permissions[.reminders] = .restricted
            store.updateAccess()
            await waitUntil { names(in: reopenedReminders).contains(DCText("이 Mac에서는 %@ 접근이 제한되어 있습니다.", AgendaKind.reminders.title)) }
            precondition(fixture.requests == [.calendar, .reminders])

            let (narrow, narrowView) = embed(makeStore(Fixture()), .calendar, width: 298, dark: dark, openConnections: {})
            defer { narrow.orderOut(nil) }
            await waitUntil { button(named: connect, in: narrowView) != nil && narrowView.bounds.height == 348 }
            try capture(narrowView, name: "embedded-calendar-narrow-\(code)", in: evidence)
        }
        print("Embedded KO/EN: two-column and vertical calendars, six weeks, Today and independent selection, all-day and next events, connection/refresh failure, retained completion, and externally reopened reminders.")
    }

    private static func monthRowCenters(containing date: Date, calendar: Calendar, in view: NSView) -> [CGFloat] {
        let month = ShelfCalendarMonth(containing: date, calendar: calendar)!
        precondition(month.weeks.count == 6)
        return month.weeks.map { week in
            precondition(week.count == 7)
            let centers = week.compactMap { $0 }.map { day in
                guard let control = button(named: dayLabel(day), in: view),
                      let frame = (control as AnyObject).accessibilityFrame?() else {
                    preconditionFailure("Each day in the visible grid exposes a frame")
                }
                return frame.midY
            }
            precondition(centers.count == 7 && centers.allSatisfy { $0 == centers[0] })
            return centers[0]
        }
    }

    private static func embed(_ store: ShelfAgendaStore, _ kind: AgendaKind, width: CGFloat, dark: Bool,
                              openConnections: @escaping () -> Void) -> (NSWindow, NSView) {
        let height = ShelfAgendaView.embeddedContentHeight(for: kind)
        let window = OffscreenWindow(contentRect: NSRect(x: 50_000, y: 0, width: width + 24, height: height + 54),
                                     styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.isOpaque = false
        window.backgroundColor = .clear
        let shell = NotchInlineDetailView(onBack: {})
        shell.applyTheme(dark ? .island : .light)
        window.contentView = shell
        let host = NSHostingView(rootView:
            ShelfAgendaView(store: store, kind: kind, embedded: true, openConnections: openConnections,
                            onContentHeightChange: { [weak window] height in
                                window?.setContentSize(CGSize(width: width + 24, height: height + 54))
                            })
                .environment(\.accessibilityEnabled, true))
        shell.display(host, title: kind.title, symbol: kind == .calendar ? "calendar" : "list.bullet.circle")
        window.orderBack(nil)
        precondition(NSScreen.screens.allSatisfy { !$0.frame.intersects(window.frame) })
        return (window, host)
    }

    private static func makeStore(_ source: Fixture) -> ShelfAgendaStore {
        ShelfAgendaStore(source: source, now: { now }, calendar: { calendar })
    }

    private static func checkAccess() async {
        let fixture = Fixture()
        let store = makeStore(fixture)
        fixture.permissions[.calendar] = .granted
        await store.refresh(.calendar)
        await store.refresh(.reminders)
        precondition(store.access(for: .calendar) == .off)
        precondition(fixture.requests.isEmpty && fixture.eventQueries.isEmpty && fixture.reminderReads == 0)
        await store.enableFromSettings(.calendar)
        precondition(store.isEnabled(.calendar) && store.access(for: .calendar) == .connected)
        precondition(fixture.requests.isEmpty && fixture.eventQueries.isEmpty)

        fixture.requestResult = .denied
        await store.enableFromSettings(.reminders)
        precondition(store.access(for: .reminders) == .denied && !store.isEnabled(.reminders))
        await store.refresh(.reminders)
        await store.enableFromSettings(.reminders)
        precondition(fixture.requests == [.reminders] && fixture.reminderReads == 0)

        fixture.permissions[.reminders] = .restricted
        store.updateAccess()
        precondition(store.access(for: .reminders) == .restricted)
        fixture.permissions[.reminders] = .undetermined
        fixture.requestThrows = true
        await store.enableFromSettings(.reminders)
        precondition(store.access(for: .reminders) == .off && store.requestFailure == .reminders)
        fixture.requestThrows = false
        fixture.requestResult = .granted
        await store.enableFromSettings(.reminders)
        precondition(store.isEnabled(.reminders) && store.access(for: .reminders) == .connected)
        precondition(store.requestFailure == nil && fixture.reminderReads == 0)

        fixture.permissions[.reminders] = .denied
        store.updateAccess()
        store.disableFromSettings(.reminders)
        fixture.permissions[.reminders] = .granted
        await store.refresh(.reminders)
        precondition(store.access(for: .reminders) == .off && fixture.reminderReads == 0)
        print("Access: independent opt-in, pregranted/denied/restricted, prompt failure/retry, revocation and off.")
    }

    private static func checkCalendar() async {
        let fixture = Fixture()
        let store = makeStore(fixture)
        let day = calendar.dateInterval(of: .day, for: now)!
        let futureLimit = calendar.date(byAdding: .day, value: 30, to: now)!
        func event(_ id: String, at start: Date, end: Date? = nil, allDay: Bool = false) -> ShelfAgendaEvent {
            ShelfAgendaEvent(identifier: id, title: id, start: start, end: end ?? start + 900, isAllDay: allDay)
        }
        fixture.events = [
            event("tomorrow", at: day.end),
            event("recurrence", at: now + 3_600),
            event("ends-at-midnight", at: day.start - 3_600, end: day.start),
            event("overlap", at: day.start - 3_600, end: day.start + 900),
            event("recurrence", at: now - 1_800),
            event("all-day", at: day.start, end: day.end, allDay: true),
            event("zero-duration", at: day.start, end: day.start),
            event("boundary-outside", at: futureLimit)
        ]
        await store.enableFromSettings(.calendar)
        await store.refresh(.calendar)
        guard case .loaded(let agenda) = store.calendarAgenda else { preconditionFailure("Calendar failed to load") }
        precondition(fixture.eventQueries == [DateInterval(start: day.start, end: futureLimit)])
        precondition(agenda.today.map(\.identifier) == ["overlap", "all-day", "zero-duration", "recurrence", "recurrence"])
        precondition(Set(agenda.today.map(\.id)).count == agenda.today.count)
        precondition(agenda.next?.start == now + 3_600)

        fixture.events.removeAll { $0.identifier == "recurrence" && $0.start > now }
        await store.refresh(.calendar)
        guard case .loaded(let tomorrow) = store.calendarAgenda else { preconditionFailure("Calendar failed to reload") }
        precondition(tomorrow.next?.identifier == "tomorrow")
        fixture.events = fixture.events.filter { $0.identifier == "boundary-outside" }
        await store.refresh(.calendar)
        guard case .loaded(let empty) = store.calendarAgenda else { preconditionFailure("Empty calendar failed to load") }
        precondition(empty.today.isEmpty && empty.next == nil)
        fixture.fetchThrows = true
        await store.refresh(.calendar)
        guard case .failed = store.calendarAgenda else { preconditionFailure("Calendar failure was hidden") }
        print("Calendar: Seoul day boundary, overlapping/all-day/zero-duration events, recurring IDs, next and 30-day limit.")
    }

    private static func checkMonthGrid() {
        var mondayFirst = calendar
        mondayFirst.firstWeekday = 2
        let december = ShelfCalendarMonth(containing: date(2026, 12, 31), calendar: mondayFirst)!
        let decemberDays = december.weeks.flatMap { $0 }.compactMap { $0 }
        precondition(decemberDays.count == 42 && decemberDays.filter(december.contains).count == 31)
        precondition(december.weeks.first?[0] == date(2026, 11, 30) && december.weeks.first?[1] == date(2026, 12, 1))
        precondition(decemberDays.last == date(2027, 1, 10))
        let januaryDate = mondayFirst.date(byAdding: .month, value: 1, to: december.interval.start)!
        let january = ShelfCalendarMonth(containing: januaryDate, calendar: mondayFirst)!
        precondition(january.interval.start == date(2027, 1, 1) && january.weeks.first?[4] == date(2027, 1, 1))
        let february = ShelfCalendarMonth(containing: date(2028, 2, 29), calendar: mondayFirst)!
        precondition(february.weeks.flatMap { $0 }.compactMap { $0 }.last(where: february.contains) == date(2028, 2, 29))

        var newYork = mondayFirst
        newYork.timeZone = TimeZone(identifier: "America/New_York")!
        let civilDate = ShelfCalendarDay(date(2026, 3, 8), calendar: calendar)
        let localDate = civilDate.date(in: newYork)!
        let day = newYork.dateInterval(of: .day, for: localDate)!
        precondition(day.duration == 23 * 3_600 && newYork.component(.day, from: day.start) == 8)
        let march = ShelfCalendarMonth(containing: localDate, calendar: newYork)!
        precondition(march.weeks.flatMap { $0 }.compactMap { $0 }.filter(march.contains).count == 31)
        precondition(march.weeks.allSatisfy { $0.count == 7 })

        var apia = calendar
        apia.firstWeekday = 1
        apia.timeZone = TimeZone(identifier: "Pacific/Apia")!
        let apiaDate = apia.date(from: DateComponents(year: 2011, month: 12, day: 1))!
        let skippedDay = ShelfCalendarMonth(containing: apiaDate, calendar: apia)!
        precondition(skippedDay.weeks[4][5] == nil)
        precondition(skippedDay.weeks[4][6].map { apia.component(.day, from: $0) } == 31)
        print("Month grid: six rows, Monday-first alignment, adjacent months, year rollover, leap day, DST and a skipped civil day.")
    }

    private static func checkSelectedDates() async {
        let fixture = Fixture()
        let store = makeStore(fixture)
        let first = calendar.dateInterval(of: .day, for: date(2026, 12, 1))!
        let second = calendar.dateInterval(of: .day, for: date(2026, 12, 2))!
        fixture.permissions[.calendar] = .granted
        await store.refreshSelectedDay(first)
        precondition(fixture.requests.isEmpty && fixture.eventQueries.isEmpty)
        await store.enableFromSettings(.calendar)
        fixture.events = [
            event("overnight", start: second.start - 300, end: second.start + 300),
            event("previous-only", start: first.start, end: second.start),
            event("all-day", start: second.start, end: second.end, allDay: true),
            event("after-selection", start: second.end, end: second.end + 600),
            event("selected", start: second.start + 3_600, end: second.start + 5_400)
        ]
        fixture.holdNextEventFetch = true
        let older = Task { await store.refreshSelectedDay(first) }
        await waitUntil { fixture.pendingEventFetch != nil }
        await store.refreshSelectedDay(second)
        fixture.finishEventFetch()
        await older.value
        precondition(fixture.eventQueries == [first, second])
        guard case .idle = store.events(for: first), case .loaded(let events) = store.events(for: second) else {
            preconditionFailure("Out-of-order selection overwrote the latest day")
        }
        precondition(events.map(\.identifier) == ["overnight", "all-day", "selected"])
        fixture.fetchThrows = true
        await store.refreshSelectedDay(second)
        guard case .failed = store.events(for: second) else { preconditionFailure("Selected day read failure was hidden") }
        fixture.fetchThrows = false

        fixture.holdNextEventFetch = true
        let revoked = Task { await store.refreshSelectedDay(first) }
        await waitUntil { fixture.pendingEventFetch != nil }
        fixture.permissions[.calendar] = .denied
        store.updateAccess()
        fixture.finishEventFetch()
        await revoked.value
        guard case .idle = store.events(for: first), case .idle = store.events(for: second) else {
            preconditionFailure("Revoked selection retained personal data")
        }
        print("Selected events: one authorized day, exclusive end, overlap and all-day events, late responses and revocation.")
    }

    private static func checkReminders() async {
        let fixture = Fixture()
        let store = makeStore(fixture)
        let dateOnly = ShelfAgendaReminder.Due(
            components: DateComponents(timeZone: TimeZone(identifier: "Pacific/Kiritimati"), year: 2026, month: 11, day: 23),
            calendar: calendar
        )
        let timed = ShelfAgendaReminder.Due(
            components: DateComponents(timeZone: TimeZone(secondsFromGMT: 0), year: 2026, month: 11, day: 24, hour: 11),
            calendar: calendar
        )
        precondition(dateOnly?.includesTime == false && dateOnly?.date == calendar.startOfDay(for: now) - 86_400)
        precondition(timed?.includesTime == true && timed?.date == now + 9 * 3_600)
        fixture.items = [
            reminder("undated", title: "날짜 없는 합성 항목"),
            reminder("readonly", title: "읽기 전용 합성 항목", due: timed, canComplete: false),
            reminder("writable", title: "완료 가능한 합성 항목", due: dateOnly)
        ]
        await store.enableFromSettings(.reminders)
        await store.refresh(.reminders)
        precondition(reminderIDs(store) == ["writable", "readonly", "undated"])
        precondition(!store.completeReminder("unknown") && !store.completeReminder("readonly"))
        precondition(fixture.writes.isEmpty)

        fixture.writeThrows = true
        precondition(!store.completeReminder("writable"))
        precondition(store.completionFailure == "writable" && reminderIDs(store).contains("writable"))
        fixture.writeThrows = false
        fixture.holdNextFetch = true
        let staleFetch = Task { await store.refresh(.reminders) }
        await waitUntil { fixture.pendingFetch != nil }
        precondition(store.completeReminder("writable"))
        fixture.finishFetch()
        await staleFetch.value
        precondition(store.completionFailure == nil && reminderIDs(store) == ["readonly", "undated"])
        precondition(!store.completeReminder("writable") && fixture.writes == ["writable", "writable"])

        fixture.holdNextFetch = true
        let revokedFetch = Task { await store.refresh(.reminders) }
        await waitUntil { fixture.pendingFetch != nil }
        fixture.permissions[.reminders] = .denied
        store.updateAccess()
        fixture.finishFetch()
        await revokedFetch.value
        guard case .idle = store.reminders else { preconditionFailure("Revoked data remained visible") }
        precondition(!store.completeReminder("undated") && fixture.writes.count == 2)
        print("Reminders: due dates/time zones, overdue and undated order, guarded writes, retry, stale-fetch and revocation races.")
    }

    private static func checkViews(evidence: URL?) async throws {
        let fixture = Fixture()
        let store = makeStore(fixture)
        let panel = NSWindow(contentRect: NSRect(x: 80, y: 80, width: 480, height: 230),
                             styleMask: [.titled], backing: .buffered, defer: false)
        panel.isReleasedWhenClosed = false
        panel.title = "합성 일정 QA"
        let groupedSettings = NSHostingView(rootView: Form { ShelfAgendaSettingsView(store: store) }.formStyle(.grouped))
        panel.contentView = groupedSettings
        panel.orderFront(nil)
        defer { panel.close() }
        try await Task.sleep(for: .milliseconds(250))
        try capture(groupedSettings, name: "settings-off", in: evidence)

        // Host the same section directly to traverse its virtual buttons in-process.
        let settings = NSHostingView(rootView: VStack {
            ShelfAgendaSettingsView(store: store)
        }.padding().environment(\.accessibilityEnabled, true))
        panel.contentView = settings

        do {
            let calendarPopover = show(on: settings, view: ShelfAgendaView(store: store, kind: .calendar))
            let disabledView = calendarPopover.contentViewController!.view
            await waitUntil { names(in: disabledView).contains(where: { $0.contains("설정 › 연결") }) }
            precondition(button(named: "캘린더 앱 열기", in: disabledView) != nil)
            press("다음 달", in: disabledView)
            await waitUntil { names(in: disabledView).contains(monthLabel(date(2026, 12, 1))) }
            press(dayLabel(date(2026, 12, 1)), in: disabledView)
            await waitUntil { names(in: disabledView).filter { $0 == dayLabel(date(2026, 12, 1)) }.count >= 2 }
            press("이전 달", in: disabledView)
            await waitUntil { names(in: disabledView).contains(monthLabel(now)) }
            press("오늘로 이동", in: disabledView)
            await waitUntil { names(in: disabledView).filter { $0 == dayLabel(now) }.count >= 2 }
            precondition(fixture.requests.isEmpty && fixture.eventQueries.isEmpty)
            try capture(disabledView, name: "calendar-off", in: evidence)
            close(calendarPopover)
        }

        await waitUntil { button(named: "캘린더 접근 허용", in: settings) != nil }
        precondition(button(named: "미리 알림 접근 허용", in: settings) != nil)
        press("캘린더 접근 허용", in: settings)
        await waitUntil { store.access(for: .calendar) == .connected }
        precondition(fixture.requests == [.calendar] && fixture.eventQueries.isEmpty)

        let emptyCalendar = show(on: settings, view: ShelfAgendaView(store: store, kind: .calendar))
        let calendarView = emptyCalendar.contentViewController!.view
        await waitUntil { names(in: calendarView).contains("오늘 일정이 없습니다.") }
        precondition(names(in: calendarView).contains("다음 일정"))
        precondition(names(in: calendarView).contains(where: { $0.contains("30일") }))
        precondition(button(named: "새로 고침", in: calendarView) != nil)
        try capture(calendarView, name: "calendar-empty", in: evidence)
        fixture.events = [ShelfAgendaEvent(identifier: "sample-event", title: "합성 오늘 일정",
                                           start: now + 3_600, end: now + 5_400, isAllDay: false)]
        press("새로 고침", in: calendarView)
        await waitUntil { names(in: calendarView).contains(where: { $0.contains("합성 오늘 일정") }) }
        try capture(calendarView, name: "calendar-filled", in: evidence)
        close(emptyCalendar)

        await checkCalendarClock(on: settings)
        try await checkCalendarSelection(on: settings, evidence: evidence)

        press("미리 알림 접근 허용", in: settings)
        await waitUntil { store.access(for: .reminders) == .connected }
        fixture.items = [reminder("sample-reminder", title: "합성 장보기")]
        let reminderPopover = show(on: settings, view: ShelfAgendaView(store: store, kind: .reminders))
        let reminderView = reminderPopover.contentViewController!.view
        await waitUntil { button(named: "합성 장보기 완료로 표시", in: reminderView) != nil }
        precondition(button(named: "미리 알림 앱 열기", in: reminderView) != nil)
        precondition(fixture.writes.isEmpty)
        try capture(reminderView, name: "reminders-filled", in: evidence)
        press("합성 장보기 완료로 표시", in: reminderView)
        await waitUntil { shownCompletedReminder("합성 장보기", in: reminderView) }
        precondition(fixture.writes == ["sample-reminder"])
        try capture(reminderView, name: "reminders-completed", in: evidence)
        close(reminderPopover)
        let reopened = show(on: settings, view: ShelfAgendaView(store: store, kind: .reminders))
        let reopenedView = reopened.contentViewController!.view
        await waitUntil { names(in: reopenedView).contains("완료할 미리 알림이 없습니다.") }
        precondition(!shownCompletedReminder("합성 장보기", in: reopenedView))
        try capture(reopenedView, name: "reminders-empty", in: evidence)
        close(reopened)
        try await checkEnglishCalendar(on: settings, evidence: evidence)
        print("Native popovers: accessible settings, refresh, complete and companion-app button names; rendered empty and filled states.")
    }

    private static func checkCalendarSelection(on anchor: NSView, evidence: URL?) async throws {
        let fixture = Fixture()
        let clock = CalendarClock(now: now, calendar: calendar)
        let store = ShelfAgendaStore(source: fixture, now: { clock.now }, calendar: { clock.calendar }, sleep: clock.sleep)
        await store.enableFromSettings(.calendar)
        let december = date(2026, 12, 1)
        let january = date(2027, 1, 1)
        fixture.events = [
            event("12월 합성 일정", start: december + 3_600, end: december + 7_200),
            event("1월 합성 일정", start: january + 3_600, end: january + 7_200)
        ]
        let popover = show(on: anchor, view: ShelfAgendaView(store: store, kind: .calendar))
        let view = popover.contentViewController!.view
        await waitUntil { names(in: view).contains("오늘 일정이 없습니다.") }
        press("다음 달", in: view)
        await waitUntil { names(in: view).contains(monthLabel(december)) }
        precondition(fixture.eventQueries.count == 1)
        fixture.holdNextEventFetch = true
        press(dayLabel(december), in: view)
        await waitUntil { fixture.pendingEventFetch != nil }
        press("다음 달", in: view)
        await waitUntil { names(in: view).contains(monthLabel(january)) }
        press(dayLabel(january), in: view)
        await waitUntil { names(in: view).contains(where: { $0.contains("1월 합성 일정") }) }
        precondition(isSelected(button(named: dayLabel(january), in: view)!))
        fixture.finishEventFetch()
        try await Task.sleep(for: .milliseconds(60))
        precondition(!names(in: view).contains(where: { $0.contains("12월 합성 일정") }))
        precondition(fixture.eventQueries.count == 3 &&
                     fixture.eventQueries.last == calendar.dateInterval(of: .day, for: january))
        try capture(view, name: "calendar-selected-ko", in: evidence)

        clock.calendar.timeZone = TimeZone(identifier: "America/New_York")!
        let januaryInNewYork = clock.calendar.date(from: DateComponents(year: 2027, month: 1, day: 1))!
        let newYorkDay = clock.calendar.dateInterval(of: .day, for: januaryInNewYork)!
        NotificationCenter.default.post(name: .NSSystemTimeZoneDidChange, object: nil)
        await waitUntil {
            fixture.eventQueries.last == newYorkDay && names(in: view).contains("선택한 날짜에 일정이 없습니다.")
        }
        precondition(isSelected(button(named: dayLabel(january), in: view)!))
        clock.calendar = calendar
        NotificationCenter.default.post(name: .NSSystemTimeZoneDidChange, object: nil)
        await waitUntil { names(in: view).contains(where: { $0.contains("1월 합성 일정") }) }

        press(dayLabel(date(2027, 1, 2)), in: view)
        await waitUntil { names(in: view).contains("선택한 날짜에 일정이 없습니다.") }
        press("오늘로 이동", in: view)
        await waitUntil { button(named: dayLabel(now), in: view) != nil && names(in: view).contains("다음 일정") }
        precondition(fixture.requests == [.calendar])
        close(popover)
        print("Calendar interaction: browse before permission, native date controls, year rollover, stable selection across time zones, stale response and Today.")
    }

    private static func checkEnglishCalendar(on anchor: NSView, evidence: URL?) async throws {
        let defaults = UserDefaults.standard
        let previous = defaults.volatileDomain(forName: UserDefaults.argumentDomain)
        defaults.setVolatileDomain([DCLanguage.defaultsKey: DCLanguage.english.rawValue], forName: UserDefaults.argumentDomain)
        defer {
            defaults.removeVolatileDomain(forName: UserDefaults.argumentDomain)
            if !previous.isEmpty { defaults.setVolatileDomain(previous, forName: UserDefaults.argumentDomain) }
        }
        precondition(DCText("이전 달") == "Previous month", "Run QA using the bundled translation resources")
        let fixture = Fixture()
        let store = makeStore(fixture)
        let popover = show(on: anchor, view: ShelfAgendaView(store: store, kind: .calendar))
        let view = popover.contentViewController!.view
        await waitUntil { button(named: "Next month", in: view) != nil }
        precondition(button(named: "Previous month", in: view) != nil && button(named: "Go to today", in: view) != nil)
        precondition(names(in: view).contains("November 2026"))
        press("Next month", in: view)
        let december = date(2026, 12, 1)
        await waitUntil { names(in: view).contains(monthLabel(december)) }
        press(dayLabel(december), in: view)
        await waitUntil { names(in: view).filter { $0 == dayLabel(december) }.count >= 2 }
        precondition(button(named: "Open Calendar", in: view) != nil)
        precondition(fixture.requests.isEmpty && fixture.eventQueries.isEmpty)
        try capture(view, name: "calendar-unconnected-en", in: evidence)
        await store.enableFromSettings(.calendar)
        await waitUntil { names(in: view).contains("No events on the selected date.") }
        fixture.events = [event("Synthetic planning session", start: december + 3_600, end: december + 5_400)]
        press("Refresh", in: view)
        await waitUntil { names(in: view).contains(where: { $0.contains("Synthetic planning session") }) }
        precondition(fixture.requests == [.calendar] &&
                     fixture.eventQueries.allSatisfy { $0 == calendar.dateInterval(of: .day, for: december) })
        try capture(view, name: "calendar-selected-en", in: evidence)
        close(popover)
        print("Calendar localization: English month and date names, accessible navigation and connection hint.")
    }

    private static func checkCalendarClock(on anchor: NSView) async {
        let fixture = Fixture()
        let midnight = calendar.dateInterval(of: .day, for: now)!.end
        let clock = CalendarClock(now: midnight - 60, calendar: calendar)
        let store = ShelfAgendaStore(source: fixture, now: { clock.now }, calendar: { clock.calendar },
                                     sleep: clock.sleep)
        fixture.events = [("first", midnight - 45), ("second", midnight - 30), ("tomorrow", midnight + 30)].map {
            ShelfAgendaEvent(identifier: $0, title: $0, start: $1, end: $1 + 10, isAllDay: false)
        }
        await store.enableFromSettings(.calendar)
        let popover = show(on: anchor, view: ShelfAgendaView(store: store, kind: .calendar))
        let view = popover.contentViewController!.view
        func agenda() -> ShelfTodayAgenda? {
            guard case .loaded(let result) = store.calendarAgenda else { return nil }
            return result
        }

        await waitUntil { agenda()?.next?.identifier == "first" && clock.deadlines.last == midnight - 45 }
        precondition(fixture.eventQueries.count == 1)
        clock.now = midnight - 45
        await waitUntil { agenda()?.next?.identifier == "second" && clock.deadlines.last == midnight - 30 }
        precondition(fixture.eventQueries.count == 1)
        clock.now = midnight - 15
        await waitUntil { agenda()?.next?.identifier == "tomorrow" && clock.deadlines.last == midnight }
        precondition(fixture.eventQueries.count == 1)

        clock.now = midnight
        await waitUntil { agenda()?.day.start == midnight && clock.deadlines.last == midnight + 30 }
        precondition(agenda()?.today.map(\.identifier) == ["tomorrow"] && fixture.eventQueries.count == 2)
        precondition(fixture.eventQueries.last?.start == midnight)
        await waitUntil { names(in: view).filter { $0.contains("tomorrow") }.count >= 2 }
        precondition(!names(in: view).contains { $0.contains("first") || $0.contains("second") })

        clock.now = midnight - 55
        NotificationCenter.default.post(name: .NSSystemClockDidChange, object: nil)
        await waitUntil { agenda()?.next?.identifier == "first" && clock.cancelledWaits == 1 }
        precondition(fixture.eventQueries.count == 3)
        clock.calendar.timeZone = TimeZone(identifier: "Pacific/Kiritimati")!
        let changedDay = clock.calendar.startOfDay(for: clock.now)
        NotificationCenter.default.post(name: .NSSystemTimeZoneDidChange, object: nil)
        await waitUntil { agenda()?.day.start == changedDay && clock.cancelledWaits == 2 }
        precondition(fixture.eventQueries.count == 4)

        fixture.permissions[.calendar] = .denied
        NotificationCenter.default.post(name: .EKEventStoreChanged, object: nil)
        await waitUntil { store.access(for: .calendar) == .denied && clock.cancelledWaits == 3 }
        clock.now = midnight + 10
        precondition(agenda() == nil && fixture.eventQueries.count == 4)

        fixture.permissions[.calendar] = .granted
        NotificationCenter.default.post(name: .EKEventStoreChanged, object: nil)
        await waitUntil { agenda()?.next?.identifier == "tomorrow" && clock.pendingWaits == 1 }
        let queryCount = fixture.eventQueries.count
        close(popover)
        await waitUntil { clock.cancelledWaits == 4 && clock.pendingWaits == 0 }
        clock.now = midnight + 60
        NotificationCenter.default.post(name: .NSSystemClockDidChange, object: nil)
        try? await Task.sleep(for: .milliseconds(60))
        precondition(fixture.eventQueries.count == queryCount && fixture.reminderReads == 0 && fixture.writes.isEmpty)
        print("Open calendar clock: next event advances without EventKit reads, midnight refresh, clock/time zone changes, revocation and close cancel pending work.")
    }

    private static func show<Content: View>(on anchor: NSView, view: Content) -> NSPopover {
        let popover = NSPopover()
        popover.animates = false
        popover.behavior = .applicationDefined
        popover.contentViewController = NSHostingController(rootView:
            view.background(Color(nsColor: .windowBackgroundColor)).environment(\.accessibilityEnabled, true))
        popover.show(relativeTo: anchor.bounds, of: anchor, preferredEdge: .maxY)
        precondition(popover.isShown)
        return popover
    }

    private static func close(_ popover: NSPopover) {
        popover.close()
        popover.contentViewController = nil
    }

    private static func capture(_ view: NSView, name: String, in folder: URL?) throws {
        guard let folder else { return }
        view.layoutSubtreeIfNeeded()
        view.displayIfNeeded()
        guard !view.bounds.isEmpty, let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds) else {
            preconditionFailure("Empty bitmap for \(name)")
        }
        view.cacheDisplay(in: view.bounds, to: bitmap)
        try bitmap.representation(using: .png, properties: [:])!.write(to: folder.appendingPathComponent("\(name).png"))
    }

    // SwiftUI's virtual nodes implement AppKit selectors without formal protocol conformance.
    private static func elements(in element: NSObject) -> [NSObject] {
        var visited: Set<ObjectIdentifier> = []
        func collect(_ element: NSObject, depth: Int) -> [NSObject] {
            guard depth < 20, visited.insert(ObjectIdentifier(element)).inserted else { return [] }
            var children = attribute(#selector(NSAccessibilityProtocol.accessibilityChildren), of: element) as? [NSObject] ?? []
            if children.isEmpty {
                children = attribute(#selector(NSAccessibilityProtocol.accessibilityChildrenInNavigationOrder), of: element) as? [NSObject] ?? []
            }
            if let view = element as? NSView { children += view.subviews }
            return [element] + children.flatMap { collect($0, depth: depth + 1) }
        }
        return collect(element, depth: 0)
    }

    private static func names(in root: NSView) -> [String] {
        elements(in: root).flatMap(names(for:))
    }

    private static func names(for element: NSObject) -> [String] {
        [#selector(NSAccessibilityProtocol.accessibilityLabel), #selector(NSAccessibilityProtocol.accessibilityTitle),
         #selector(NSAccessibilityProtocol.accessibilityValue)].compactMap {
            attribute($0, of: element) as? String
        }
    }

    private static func button(named name: String, in root: NSView) -> NSObject? {
        elements(in: root).first { element in
            attribute(#selector(NSAccessibilityProtocol.accessibilityRole), of: element) as? String == NSAccessibility.Role.button.rawValue
                && names(for: element).contains(name)
        }
    }

    private static func isSelected(_ element: NSObject) -> Bool {
        let target: AnyObject = element
        return target.isAccessibilitySelected?() == true
    }

    private static func shownCompletedReminder(_ title: String, in root: NSView) -> Bool {
        elements(in: root).contains { element in
            let values = names(for: element)
            return values.contains(DCText("완료됨")) && values.contains { $0.contains(title) }
        }
    }

    private static func press(_ name: String, in root: NSView) {
        guard let element = button(named: name, in: root) else {
            preconditionFailure("Accessible press unavailable for \(name)")
        }
        let button: AnyObject = element
        precondition(button.accessibilityPerformPress?() == true, "Could not press \(name)")
    }

    private static func attribute(_ selector: Selector, of element: NSObject) -> Any? {
        guard element.responds(to: selector) else { return nil }
        return element.perform(selector)?.takeUnretainedValue()
    }

    private static func waitUntil(_ condition: () -> Bool, file: StaticString = #fileID, line: UInt = #line) async {
        for _ in 0..<100 {
            if condition() { return }
            try? await Task.sleep(for: .milliseconds(20))
        }
        preconditionFailure("Timed out waiting for synthetic agenda state", file: file, line: line)
    }

    private static func reminder(_ id: String, title: String, due: ShelfAgendaReminder.Due? = nil,
                                 canComplete: Bool = true) -> ShelfAgendaReminder {
        ShelfAgendaReminder(id: id, title: title, list: "합성 목록", due: due, canComplete: canComplete)
    }

    private static func date(_ year: Int, _ month: Int, _ day: Int) -> Date {
        calendar.date(from: DateComponents(year: year, month: month, day: day))!
    }

    private static func dayLabel(_ day: Date) -> String {
        day.formatted(Date.FormatStyle(date: .complete, time: .omitted, locale: DCLanguage.current.locale,
                                      calendar: calendar, timeZone: calendar.timeZone))
    }

    private static func monthLabel(_ day: Date) -> String {
        day.formatted(Date.FormatStyle(locale: DCLanguage.current.locale, calendar: calendar, timeZone: calendar.timeZone)
            .year().month(.wide))
    }

    private static func event(_ title: String, start: Date, end: Date, allDay: Bool = false) -> ShelfAgendaEvent {
        ShelfAgendaEvent(identifier: title, title: title, start: start, end: end, isAllDay: allDay)
    }

    private static func reminderIDs(_ store: ShelfAgendaStore) -> [String] {
        guard case .loaded(let items) = store.reminders else { preconditionFailure("Reminders failed to load") }
        return items.map(\.id)
    }

    @MainActor
    private final class CalendarClock {
        var now: Date
        var calendar: Calendar
        private(set) var deadlines: [Date] = []
        private(set) var pendingWaits = 0
        private(set) var cancelledWaits = 0

        init(now: Date, calendar: Calendar) {
            self.now = now
            self.calendar = calendar
        }

        func sleep(_ delay: TimeInterval) async throws {
            let deadline = now + delay
            deadlines.append(deadline)
            pendingWaits += 1
            defer { pendingWaits -= 1 }
            do {
                while now < deadline { try await Task.sleep(for: .milliseconds(5)) }
            } catch {
                cancelledWaits += 1
                throw error
            }
        }
    }

    private final class Fixture: ShelfAgendaSource {
        enum Failure: Error { case fixture }
        var permissions: [AgendaKind: ShelfAgendaPermission] = [:]
        var requestResult: ShelfAgendaPermission = .granted
        var requestThrows = false
        var fetchThrows = false
        var writeThrows = false
        var requests: [AgendaKind] = []
        var eventQueries: [DateInterval] = []
        var reminderReads = 0
        var writes: [String] = []
        var events: [ShelfAgendaEvent] = []
        var items: [ShelfAgendaReminder] = []
        var holdNextEventFetch = false
        private(set) var pendingEventFetch: CheckedContinuation<[ShelfAgendaEvent], Never>?
        private var pendingEvents: [ShelfAgendaEvent] = []
        var holdNextFetch = false
        private(set) var pendingFetch: CheckedContinuation<[ShelfAgendaReminder], Never>?
        private var pendingItems: [ShelfAgendaReminder] = []

        func permission(for kind: AgendaKind) -> ShelfAgendaPermission { permissions[kind, default: .undetermined] }

        func requestFullAccess(for kind: AgendaKind) async throws -> Bool {
            requests.append(kind)
            if requestThrows { throw Failure.fixture }
            permissions[kind] = requestResult
            return requestResult == .granted
        }

        func events(in interval: DateInterval) async throws -> [ShelfAgendaEvent] {
            eventQueries.append(interval)
            if fetchThrows { throw Failure.fixture }
            if holdNextEventFetch {
                holdNextEventFetch = false
                pendingEvents = events
                return await withCheckedContinuation { pendingEventFetch = $0 }
            }
            return events
        }

        func finishEventFetch() {
            pendingEventFetch!.resume(returning: pendingEvents)
            pendingEventFetch = nil
            pendingEvents = []
        }

        func incompleteReminders(calendar: Calendar) async throws -> [ShelfAgendaReminder] {
            reminderReads += 1
            if fetchThrows { throw Failure.fixture }
            if holdNextFetch {
                holdNextFetch = false
                pendingItems = items
                return await withCheckedContinuation { pendingFetch = $0 }
            }
            return items
        }

        func finishFetch() {
            pendingFetch!.resume(returning: pendingItems)
            pendingFetch = nil
            pendingItems = []
        }

        func completeReminder(_ id: String) throws {
            writes.append(id)
            if writeThrows { throw Failure.fixture }
            items.removeAll { $0.id == id }
        }
    }
}
