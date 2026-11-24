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
        app.setActivationPolicy(.accessory)
        Task { @MainActor in
            await checkAccess()
            await checkCalendar()
            checkMonthGrid()
            await checkSelectedDates()
            await checkReminders()
            let folder = CommandLine.arguments.dropFirst().first.map { URL(fileURLWithPath: $0, isDirectory: true) }
            do {
                if let folder { try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true) }
                try await checkViews(evidence: folder)
            } catch {
                fatalError("Agenda view checks failed: \(error)")
            }
            print("All synthetic agenda checks passed. Only the fixture source was used.")
            exit(EXIT_SUCCESS)
        }
        app.run()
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
        precondition(december.weeks.flatMap { $0 }.compactMap { $0 }.count == 31)
        precondition(december.weeks.first?[0] == nil && december.weeks.first?[1] == date(2026, 12, 1))
        let januaryDate = mondayFirst.date(byAdding: .month, value: 1, to: december.interval.start)!
        let january = ShelfCalendarMonth(containing: januaryDate, calendar: mondayFirst)!
        precondition(january.interval.start == date(2027, 1, 1) && january.weeks.first?[4] == date(2027, 1, 1))
        let february = ShelfCalendarMonth(containing: date(2028, 2, 29), calendar: mondayFirst)!
        precondition(february.weeks.flatMap { $0 }.compactMap { $0 }.last == date(2028, 2, 29))

        var newYork = mondayFirst
        newYork.timeZone = TimeZone(identifier: "America/New_York")!
        let civilDate = ShelfCalendarDay(date(2026, 3, 8), calendar: calendar)
        let localDate = civilDate.date(in: newYork)!
        let day = newYork.dateInterval(of: .day, for: localDate)!
        precondition(day.duration == 23 * 3_600 && newYork.component(.day, from: day.start) == 8)
        let march = ShelfCalendarMonth(containing: localDate, calendar: newYork)!
        precondition(march.weeks.flatMap { $0 }.compactMap { $0 }.count == 31)
        precondition(march.weeks.allSatisfy { $0.count == 7 })
        print("Month grid: Monday-first alignment, December/January rollover, leap day and DST calendar day.")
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
            await waitUntil { button(named: dayLabel(date(2026, 12, 1)), in: disabledView) != nil }
            press(dayLabel(date(2026, 12, 1)), in: disabledView)
            await waitUntil { names(in: disabledView).filter { $0 == dayLabel(date(2026, 12, 1)) }.count >= 2 }
            press("이전 달", in: disabledView)
            await waitUntil { button(named: dayLabel(now), in: disabledView) != nil }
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
        await waitUntil { names(in: reminderView).contains("완료할 미리 알림이 없습니다.") }
        precondition(fixture.writes == ["sample-reminder"])
        try capture(reminderView, name: "reminders-empty", in: evidence)
        close(reminderPopover)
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
        await waitUntil { button(named: dayLabel(december), in: view) != nil }
        precondition(fixture.eventQueries.count == 1)
        fixture.holdNextEventFetch = true
        press(dayLabel(december), in: view)
        await waitUntil { fixture.pendingEventFetch != nil }
        press("다음 달", in: view)
        await waitUntil { button(named: dayLabel(january), in: view) != nil }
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
        await waitUntil { button(named: dayLabel(december), in: view) != nil }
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
        var children = attribute(#selector(NSAccessibilityProtocol.accessibilityChildren), of: element) as? [NSObject] ?? []
        if children.isEmpty {
            children = attribute(#selector(NSAccessibilityProtocol.accessibilityChildrenInNavigationOrder), of: element) as? [NSObject] ?? []
        }
        if children.isEmpty, let scrollView = element as? NSScrollView, let document = scrollView.documentView {
            children = [document]
        }
        return [element] + children.flatMap(elements(in:))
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
