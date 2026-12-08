import AppKit
import EventKit
import SwiftUI

enum AgendaKind: CaseIterable, Hashable {
    case calendar, reminders

    var title: String {
        switch self {
        case .calendar: DCText("캘린더")
        case .reminders: DCText("미리 알림")
        }
    }

    fileprivate var symbol: String {
        switch self {
        case .calendar: "calendar"
        case .reminders: "checklist"
        }
    }

    fileprivate var bundleIdentifier: String {
        switch self {
        case .calendar: "com.apple.iCal"
        case .reminders: "com.apple.reminders"
        }
    }

    fileprivate var preferenceKey: String {
        switch self {
        case .calendar: "shelfAgendaCalendarEnabled"
        case .reminders: "shelfAgendaRemindersEnabled"
        }
    }
}

struct ShelfAgendaEvent: Equatable, Identifiable, Sendable {
    struct Occurrence: Hashable, Sendable {
        let identifier: String
        let start: Date
    }

    let identifier: String
    let title: String?
    let start: Date
    let end: Date
    let isAllDay: Bool

    var id: Occurrence { Occurrence(identifier: identifier, start: start) }
    var displayTitle: String { title ?? DCText("제목 없는 일정") }

    static func comesBefore(_ lhs: Self, _ rhs: Self) -> Bool {
        if lhs.start != rhs.start { return lhs.start < rhs.start }
        if lhs.isAllDay != rhs.isAllDay { return lhs.isAllDay }
        return lhs.identifier < rhs.identifier
    }

    func occurs(in day: DateInterval) -> Bool {
        start < day.end && (end > day.start || start >= day.start)
    }
}

struct ShelfCalendarDay: Hashable {
    private let components: DateComponents

    init(_ date: Date, calendar: Calendar) {
        components = calendar.dateComponents([.era, .year, .month, .day], from: date)
    }

    func date(in calendar: Calendar) -> Date? {
        var noon = components
        noon.hour = 12
        guard let date = calendar.date(from: noon), Self(date, calendar: calendar) == self else { return nil }
        return date
    }
}

struct ShelfCalendarMonth {
    let interval: DateInterval
    let weeks: [[Date?]]

    init?(containing date: Date, calendar: Calendar) {
        guard let interval = calendar.dateInterval(of: .month, for: date),
              let firstWeek = calendar.dateInterval(of: .weekOfYear, for: interval.start) else { return nil }
        self.interval = interval
        let cellCount = 6 * 7
        var cells: [Date?] = []
        var day = firstWeek.start
        while cells.count < cellCount {
            let column = (calendar.component(.weekday, from: day) - calendar.firstWeekday + 7) % 7
            // A time zone can skip a civil day entirely.
            while cells.count < cellCount, cells.count % 7 != column { cells.append(nil) }
            guard cells.count < cellCount else { break }
            cells.append(day)
            guard let end = calendar.dateInterval(of: .day, for: day)?.end, end > day else { return nil }
            day = end
        }
        weeks = stride(from: 0, to: cellCount, by: 7).map { Array(cells[$0..<$0 + 7]) }
    }

    func contains(_ day: Date) -> Bool {
        interval.start <= day && day < interval.end
    }
}

struct ShelfTodayAgenda: Equatable {
    let day: DateInterval
    let today: [ShelfAgendaEvent]
    let next: ShelfAgendaEvent?

    static let upcomingDays = 30
    private let nextAfterToday: ShelfAgendaEvent?

    var nextBoundary: Date { min(next?.start ?? day.end, day.end) }

    init(events: [ShelfAgendaEvent], today: DateInterval, until: Date, now: Date) {
        let ordered = events.sorted(by: ShelfAgendaEvent.comesBefore)
        let todaysEvents = ordered.filter { $0.occurs(in: today) }
        let later = ordered.first { $0.start >= today.end && $0.start < until }
        self.init(day: today, today: todaysEvents, nextAfterToday: later, now: now)
    }

    private init(day: DateInterval, today: [ShelfAgendaEvent], nextAfterToday: ShelfAgendaEvent?, now: Date) {
        self.day = day
        self.today = today
        self.nextAfterToday = nextAfterToday
        self.next = today.first { $0.start > now } ?? nextAfterToday
    }

    func advancing(to now: Date) -> Self {
        Self(day: day, today: today, nextAfterToday: nextAfterToday, now: now)
    }
}

struct ShelfAgendaReminder: Equatable, Identifiable, Sendable {
    fileprivate static let untitled = "제목 없는 미리 알림"

    struct Due: Equatable, Sendable {
        let date: Date
        let includesTime: Bool

        init?(components: DateComponents?, calendar: Calendar) {
            guard var components, components.year != nil, components.month != nil,
                  components.day != nil else { return nil }
            let includesTime = components.hour != nil || components.minute != nil
            var dueCalendar = components.calendar ?? calendar
            dueCalendar.timeZone = includesTime ? components.timeZone ?? calendar.timeZone : calendar.timeZone
            components.calendar = nil
            components.timeZone = nil
            guard let date = dueCalendar.date(from: components) else { return nil }
            self.date = date
            self.includesTime = includesTime
        }
    }

    let id: String
    let title: String?
    let list: String?
    let due: Due?
    let canComplete: Bool

    var displayTitle: String { title ?? DCText(Self.untitled) }
    var completionLabel: String { DCText("%@ 완료로 표시", displayTitle) }

    static func comesBefore(_ lhs: Self, _ rhs: Self) -> Bool {
        if lhs.due?.date != rhs.due?.date {
            return (lhs.due?.date ?? .distantFuture) < (rhs.due?.date ?? .distantFuture)
        }
        let titleOrder = (lhs.title ?? untitled).localizedStandardCompare(rhs.title ?? untitled)
        return titleOrder == .orderedSame ? lhs.id < rhs.id : titleOrder == .orderedAscending
    }
}

enum ShelfAgendaPermission {
    case undetermined, granted, denied, restricted
}

@MainActor
protocol ShelfAgendaSource {
    func permission(for kind: AgendaKind) -> ShelfAgendaPermission
    func requestFullAccess(for kind: AgendaKind) async throws -> Bool
    func events(in interval: DateInterval) async throws -> [ShelfAgendaEvent]
    func incompleteReminders(calendar: Calendar) async throws -> [ShelfAgendaReminder]
    func completeReminder(_ id: String) throws
}

@MainActor
private final class EventKitAgendaSource: ShelfAgendaSource {
    private enum Failure: Error {
        case permission, fetch, reminderUnavailable
    }

    private lazy var store = EKEventStore()
    private let calendarReader = EventKitCalendarReader()

    private actor EventKitCalendarReader {
        private lazy var store = EKEventStore()

        func events(in interval: DateInterval) throws -> [ShelfAgendaEvent] {
            try Task.checkCancellation()
            guard EKEventStore.authorizationStatus(for: .event) == .fullAccess else { throw Failure.permission }
            let predicate = store.predicateForEvents(withStart: interval.start, end: interval.end, calendars: nil)
            return store.events(matching: predicate).compactMap { event in
                guard event.status != .canceled, let start = event.startDate, let end = event.endDate else { return nil }
                return ShelfAgendaEvent(identifier: event.eventIdentifier ?? event.calendarItemIdentifier,
                                        title: event.title, start: start, end: end, isAllDay: event.isAllDay)
            }
        }
    }

    func permission(for kind: AgendaKind) -> ShelfAgendaPermission {
        switch EKEventStore.authorizationStatus(for: kind == .calendar ? .event : .reminder) {
        case .fullAccess: .granted
        case .denied: .denied
        case .restricted: .restricted
        case .notDetermined, .writeOnly: .undetermined
        @unknown default: .restricted
        }
    }

    func requestFullAccess(for kind: AgendaKind) async throws -> Bool {
        switch kind {
        case .calendar: try await store.requestFullAccessToEvents()
        case .reminders: try await store.requestFullAccessToReminders()
        }
    }

    func events(in interval: DateInterval) async throws -> [ShelfAgendaEvent] {
        try await calendarReader.events(in: interval)
    }

    func incompleteReminders(calendar: Calendar) async throws -> [ShelfAgendaReminder] {
        guard permission(for: .reminders) == .granted else { throw Failure.permission }
        let predicate = store.predicateForIncompleteReminders(withDueDateStarting: nil, ending: nil, calendars: nil)
        return try await withCheckedThrowingContinuation { continuation in
            _ = store.fetchReminders(matching: predicate) { @Sendable reminders in
                guard let reminders else {
                    continuation.resume(throwing: Failure.fetch)
                    return
                }
                let items = reminders.filter { !$0.isCompleted }.map { reminder in
                    ShelfAgendaReminder(id: reminder.calendarItemIdentifier, title: reminder.title,
                                        list: reminder.calendar?.title,
                                        due: .init(components: reminder.dueDateComponents, calendar: calendar),
                                        canComplete: reminder.calendar?.allowsContentModifications == true)
                }
                continuation.resume(returning: items)
            }
        }
    }

    func completeReminder(_ id: String) throws {
        guard permission(for: .reminders) == .granted else { throw Failure.permission }
        guard let reminder = store.calendarItem(withIdentifier: id) as? EKReminder else {
            throw Failure.reminderUnavailable
        }
        guard !reminder.isCompleted else { return }
        guard reminder.calendar?.allowsContentModifications == true else {
            throw Failure.reminderUnavailable
        }
        reminder.isCompleted = true
        do {
            try store.save(reminder, commit: true)
        } catch {
            reminder.rollback()
            throw error
        }
    }
}

@MainActor
final class ShelfAgendaStore: ObservableObject {
    var beginPermissionRequest: (() -> (() -> Void)?)?
    enum Access: Equatable {
        case off, connected, needsPermission, denied, restricted
    }

    enum Load<Value> {
        case idle, loaded(Value), failed
    }

    @Published private var access: [AgendaKind: Access] = [:]
    @Published private(set) var requesting: AgendaKind?
    @Published private(set) var requestFailure: AgendaKind?
    @Published private(set) var calendarAgenda: Load<ShelfTodayAgenda> = .idle
    @Published private var selectedAgenda: (day: DateInterval, events: Load<[ShelfAgendaEvent]>)?
    @Published private(set) var reminders: Load<[ShelfAgendaReminder]> = .idle
    @Published private(set) var completionFailure: String?

    private let source: any ShelfAgendaSource
    private let defaults: UserDefaults?
    private let now: () -> Date
    private let calendar: () -> Calendar
    private let sleep: @MainActor (TimeInterval) async throws -> Void
    @Published private var enabled: Set<AgendaKind>
    private var refreshes: [AgendaKind: UUID] = [:]

    convenience init() {
        self.init(source: EventKitAgendaSource(), defaults: .standard)
    }

    init(source: any ShelfAgendaSource, defaults: UserDefaults? = nil,
         now: @escaping () -> Date = Date.init, calendar: @escaping () -> Calendar = { .autoupdatingCurrent },
         sleep: @escaping @MainActor (TimeInterval) async throws -> Void = { try await Task.sleep(for: .seconds($0)) }) {
        self.source = source
        self.defaults = defaults
        self.now = now
        self.calendar = calendar
        self.sleep = sleep
        enabled = Set(AgendaKind.allCases.filter { defaults?.bool(forKey: $0.preferenceKey) == true })
        updateAccess()
    }

    func access(for kind: AgendaKind) -> Access { access[kind, default: .off] }

    fileprivate var displayCalendar: Calendar { calendar() }
    fileprivate var currentDate: Date { now() }

    func isEnabled(_ kind: AgendaKind) -> Bool { enabled.contains(kind) }

    func updateAccess() {
        for kind in AgendaKind.allCases {
            let newAccess: Access
            switch source.permission(for: kind) {
            case .granted: newAccess = isEnabled(kind) ? .connected : .off
            case .undetermined: newAccess = isEnabled(kind) ? .needsPermission : .off
            case .denied: newAccess = .denied
            case .restricted: newAccess = .restricted
            }
            if newAccess != access(for: kind) {
                access[kind] = newAccess
                if newAccess != .connected { clear(kind) }
            }
        }
    }

    func enableFromSettings(_ kind: AgendaKind) async {
        guard requesting == nil else { return }
        updateAccess()
        requestFailure = nil
        switch source.permission(for: kind) {
        case .denied, .restricted:
            return
        case .granted:
            break
        case .undetermined:
            requesting = kind
            let restoreSettings = beginPermissionRequest?()
            defer {
                requesting = nil
                restoreSettings?()
            }
            do {
                let granted = try await source.requestFullAccess(for: kind)
                updateAccess()
                guard granted, source.permission(for: kind) == .granted else {
                    if source.permission(for: kind) == .undetermined { requestFailure = kind }
                    return
                }
            } catch {
                updateAccess()
                if access(for: kind) == .off || access(for: kind) == .needsPermission { requestFailure = kind }
                return
            }
        }
        enabled.insert(kind)
        defaults?.set(true, forKey: kind.preferenceKey)
        updateAccess()
    }

    func disableFromSettings(_ kind: AgendaKind) {
        guard requesting != kind else { return }
        enabled.remove(kind)
        defaults?.removeObject(forKey: kind.preferenceKey)
        updateAccess()
    }

    func clear(_ kind: AgendaKind) {
        refreshes[kind] = nil
        switch kind {
        case .calendar:
            calendarAgenda = .idle
            selectedAgenda = nil
        case .reminders:
            reminders = .idle
            completionFailure = nil
        }
    }

    func refresh(_ kind: AgendaKind) async {
        _ = await refreshReturningToken(kind)
    }

    private func refreshReturningToken(_ kind: AgendaKind) async -> UUID? {
        guard !Task.isCancelled else { return nil }
        updateAccess()
        guard access(for: kind) == .connected else { return nil }
        let token = UUID()
        refreshes[kind] = token
        do {
            let calendar = calendar()
            switch kind {
            case .calendar:
                let instant = now()
                guard let day = calendar.dateInterval(of: .day, for: instant),
                      let end = calendar.date(byAdding: .day, value: ShelfTodayAgenda.upcomingDays, to: instant)
                else { calendarAgenda = .failed; return nil }
                let events = try await source.events(in: DateInterval(start: day.start, end: end))
                guard canPublish(kind, token: token) else { return nil }
                calendarAgenda = .loaded(ShelfTodayAgenda(events: events, today: day, until: end, now: instant))
            case .reminders:
                let items = try await source.incompleteReminders(calendar: calendar)
                guard canPublish(kind, token: token) else { return nil }
                reminders = .loaded(items.sorted(by: ShelfAgendaReminder.comesBefore))
            }
        } catch {
            guard canPublish(kind, token: token) else { return nil }
            switch kind {
            case .calendar: calendarAgenda = .failed
            case .reminders: reminders = .failed
            }
        }
        return token
    }

    func events(for day: DateInterval) -> Load<[ShelfAgendaEvent]> {
        guard selectedAgenda?.day == day else { return .idle }
        return selectedAgenda?.events ?? .idle
    }

    func refreshSelectedDay(_ day: DateInterval) async {
        guard !Task.isCancelled else { return }
        updateAccess()
        guard access(for: .calendar) == .connected else { return }
        let token = UUID()
        refreshes[.calendar] = token
        if selectedAgenda?.day != day { selectedAgenda = (day, .idle) }
        do {
            let events = try await source.events(in: day)
            guard canPublish(.calendar, token: token) else { return }
            selectedAgenda = (day, .loaded(events.filter { $0.occurs(in: day) }.sorted(by: ShelfAgendaEvent.comesBefore)))
        } catch {
            guard canPublish(.calendar, token: token) else { return }
            selectedAgenda = (day, .failed)
        }
    }

    func refreshWhilePresented(_ kind: AgendaKind) async {
        guard var token = await refreshReturningToken(kind), kind == .calendar else { return }
        while canPublish(.calendar, token: token), case .loaded(let agenda) = calendarAgenda {
            let boundary = agenda.nextBoundary
            let delay = boundary.timeIntervalSince(now())
            if delay > 0 {
                do { try await sleep(delay) } catch { return }
            }
            guard canPublish(.calendar, token: token) else { return }
            let instant = now()
            if instant < agenda.day.start || instant >= agenda.day.end {
                guard let refreshed = await refreshReturningToken(.calendar) else { return }
                token = refreshed
            } else if instant >= boundary {
                calendarAgenda = .loaded(agenda.advancing(to: instant))
            }
        }
    }

    @discardableResult
    func completeReminder(_ id: String) -> Bool {
        updateAccess()
        guard access(for: .reminders) == .connected, case .loaded(let items) = reminders,
              items.contains(where: { $0.id == id && $0.canComplete }) else { return false }
        do {
            try source.completeReminder(id)
            refreshes[.reminders] = nil
            reminders = .loaded(items.filter { $0.id != id })
            completionFailure = nil
            return true
        } catch {
            updateAccess()
            if access(for: .reminders) == .connected { completionFailure = id }
            return false
        }
    }

    private func canPublish(_ kind: AgendaKind, token: UUID) -> Bool {
        guard !Task.isCancelled, refreshes[kind] == token else { return false }
        updateAccess()
        return access(for: kind) == .connected
    }
}

struct ShelfAgendaView: View {
    @ObservedObject var store: ShelfAgendaStore
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.colorSchemeContrast) private var colorSchemeContrast
    let kind: AgendaKind
    var embedded = false
    var openConnections: (() -> Void)? = nil
    var onContentHeightChange: ((CGFloat) -> Void)? = nil
    @State private var refreshCount = 0
    @State private var openFailed = false
    @State private var selectedDate: ShelfCalendarDay?
    @State private var visibleMonth: ShelfCalendarDay?
    @State private var completedReminders: [ShelfAgendaReminder.ID: ShelfAgendaReminder] = [:]
    @FocusState private var focusedReminderControl: ReminderControl?

    private static let todayRed = Color(red: 0.80, green: 0.14, blue: 0.20)
    private static let todayRedOnLight = Color(red: 0.60, green: 0.04, blue: 0.11)

    private enum ReminderControl: Hashable {
        case item(ShelfAgendaReminder.ID), refresh
    }

    private struct CalendarKeyboardCell: PreferenceKey {
        static var defaultValue: Anchor<CGRect>? { nil }

        static func reduce(value: inout Anchor<CGRect>?, nextValue: () -> Anchor<CGRect>?) {
            value = nextValue() ?? value
        }
    }

    static func embeddedContentHeight(for kind: AgendaKind, store: ShelfAgendaStore? = nil) -> CGFloat {
        if kind == .calendar { return 244 }
        guard let store, store.access(for: .reminders) == .connected, case .loaded(let items) = store.reminders else { return 112 }
        return remindersContentHeight(count: items.count, showError: store.completionFailure != nil)
    }

    private static func remindersContentHeight(count: Int, showError: Bool) -> CGFloat {
        count == 0 ? 112 : 89 + 33 * CGFloat(min(count, 4)) + (showError ? 30 : 0)
    }

    private struct Refresh: Equatable {
        let kind: AgendaKind
        let access: ShelfAgendaStore.Access
        let count: Int
        // Today uses the overview with the next event. Other selections use a single-day query.
        let selectedDay: DateInterval?
    }

    var body: some View {
        if embedded {
            GeometryReader { geometry in
                let wide = geometry.size.width >= 460
                let height = geometry.size.width > 0 ? embeddedHeight(wide: wide) : nil
                agendaBody(wide: wide)
                    .onChange(of: height, initial: true) { _, height in
                        if let height { onContentHeightChange?(height) }
                    }
            }
        } else {
            agendaBody(wide: false)
        }
    }

    private func embeddedHeight(wide: Bool) -> CGFloat {
        if kind == .calendar { return wide ? Self.embeddedContentHeight(for: kind) : 348 }
        guard store.access(for: kind) == .connected else { return Self.embeddedContentHeight(for: kind) }
        let showError = store.completionFailure != nil || remindersReadFailed
        return Self.remindersContentHeight(count: displayedReminders.count, showError: showError)
    }

    private var displayedReminders: [ShelfAgendaReminder] {
        let incomplete: [ShelfAgendaReminder]
        if case .loaded(let items) = store.reminders { incomplete = items }
        else { incomplete = [] }
        guard !completedReminders.isEmpty else { return incomplete }
        return (incomplete.filter { completedReminders[$0.id] == nil } + completedReminders.values)
            .sorted(by: ShelfAgendaReminder.comesBefore)
    }

    private var remindersReadFailed: Bool {
        if case .failed = store.reminders { return true }
        return false
    }

    private var secondaryText: Color {
        if colorSchemeContrast == .increased { return .primary }
        return colorScheme == .light ? Color.primary.opacity(0.78) : .secondary
    }

    private func agendaBody(wide: Bool) -> some View {
        let calendar = store.displayCalendar
        let now = store.currentDate
        let today = calendar.dateInterval(of: .day, for: now)
        let date = selectedDate?.date(in: calendar) ?? now
        let day = calendar.dateInterval(of: .day, for: date)
        let selectedDay = day == today ? nil : day
        return VStack(alignment: .leading, spacing: embedded ? 7 : 12) {
            if !embedded {
                HStack {
                    Label(kind.title, systemImage: kind.symbol)
                        .font(.headline)
                        .accessibilityAddTraits(.isHeader)
                    Spacer()
                    if store.access(for: kind) == .connected { refreshButton }
                }
            }
            if kind == .calendar, let today, let day,
               let month = ShelfCalendarMonth(containing: visibleMonth?.date(in: calendar) ?? date, calendar: calendar) {
                if wide {
                    HStack(alignment: .top, spacing: 13) {
                        monthView(month, today: today, selected: day, calendar: calendar)
                            .frame(width: 223)
                        Divider()
                        selectedDayView(day, today: today, calendar: calendar)
                            .padding(.top, 3)
                    }
                } else {
                    monthView(month, today: today, selected: day, calendar: calendar)
                    Divider()
                    selectedDayView(day, today: today, calendar: calendar)
                }
            } else if embedded && kind == .reminders {
                VStack(alignment: .leading, spacing: 8) {
                    if store.access(for: kind) == .connected, !displayedReminders.isEmpty {
                        let incompleteCount = displayedReminders.count - completedReminders.count
                        if incompleteCount == 0 {
                            heading(DCText("완료된 항목"))
                        } else if completedReminders.isEmpty {
                            heading(DCText("미완료 %d개", incompleteCount))
                        } else {
                            heading(DCText("미완료 %d개 · 완료 %d개", incompleteCount, completedReminders.count))
                        }
                    }
                    agendaReminders
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            } else {
                agendaReminders
            }
            if let failure = store.completionFailure, kind == .reminders,
               case .loaded(let items) = store.reminders, let item = items.first(where: { $0.id == failure }) {
                Label(DCText("%@ 완료를 저장하지 못했습니다. 다시 시도해 주세요.", item.displayTitle),
                      systemImage: "exclamationmark.circle")
                    .font(.caption)
                    .lineLimit(2)
            }
            Divider()
            if openFailed && (!embedded || kind == .reminders) {
                openFailureMessage
            }
            if embedded {
                embeddedActions
            } else {
                Button(DCText("%@ 앱 열기", kind.title)) { openApp() }
            }
        }
        .padding(embedded ? 0 : 16)
        .padding(.horizontal, embedded ? 6 : 0)
        .padding(.top, embedded ? 4 : 0)
        .frame(width: embedded ? nil : 330, alignment: .leading)
        .frame(maxWidth: embedded ? .infinity : nil, maxHeight: embedded ? .infinity : nil, alignment: .topLeading)
        .task(id: Refresh(kind: kind, access: store.access(for: kind), count: refreshCount, selectedDay: selectedDay)) {
            if kind == .calendar, let selectedDay {
                await store.refreshSelectedDay(selectedDay)
            } else {
                await store.refreshWhilePresented(kind)
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .EKEventStoreChanged).receive(on: RunLoop.main)) { _ in
            store.updateAccess()
            refreshCount += 1
        }
        .onReceive(NotificationCenter.default.publisher(for: .NSSystemClockDidChange)
            .merge(with: NotificationCenter.default.publisher(for: .NSSystemTimeZoneDidChange))
            .receive(on: RunLoop.main)) { _ in
            if kind == .calendar { refreshCount += 1 }
        }
        .onReceive(NotificationCenter.default.publisher(for: .NSCalendarDayChanged).receive(on: RunLoop.main)) { _ in
            guard kind == .calendar else { return }
            // The loaded today overview already schedules a refresh at its day boundary.
            if selectedDay == nil, store.access(for: .calendar) == .connected, case .loaded = store.calendarAgenda { return }
            refreshCount += 1
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            store.updateAccess()
            refreshCount += 1
        }
        .onReceive(store.$reminders) { load in
            guard kind == .reminders, !completedReminders.isEmpty, case .loaded(let items) = load else { return }
            // A reminder can be marked incomplete in Reminders while this detail remains open.
            for item in items where completedReminders[item.id] != nil {
                completedReminders.removeValue(forKey: item.id)
            }
        }
        .onChange(of: store.access(for: kind)) { _, access in
            if access != .connected { completedReminders.removeAll() }
        }
        .onDisappear {
            completedReminders.removeAll()
            store.clear(kind)
        }
    }

    private func selectedDayView(_ day: DateInterval, today: DateInterval, calendar: Calendar) -> some View {
        VStack(alignment: .leading, spacing: embedded ? 7 : 12) {
            VStack(alignment: .leading, spacing: 2) {
                if day == today {
                    Text(DCText("오늘"))
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(colorScheme == .dark ? Color(nsColor: .systemRed) : Self.todayRedOnLight)
                }
                let date = day.start.formatted(
                    Date.FormatStyle(locale: DCLanguage.current.locale, calendar: calendar, timeZone: calendar.timeZone)
                        .weekday(.wide).month(.abbreviated).day()
                )
                Text(date)
                    .font(.title3.weight(.semibold))
                    .lineLimit(2)
                    .accessibilityLabel(formattedDate(day.start, calendar: calendar, date: .complete))
                    .accessibilityAddTraits(.isHeader)
            }
            if embedded && openFailed { openFailureMessage }
            calendarContent(day: day, today: today, calendar: calendar)
        }
        .frame(maxWidth: .infinity, maxHeight: embedded ? .infinity : nil, alignment: .topLeading)
    }

    private var openFailureMessage: some View {
        Text(DCText("%@ 앱을 열 수 없습니다.", kind.title))
            .font(.caption)
            .foregroundStyle(secondaryText)
    }

    @ViewBuilder
    private var agendaReminders: some View {
        if kind == .reminders && store.access(for: kind) == .connected {
            remindersContent
        } else {
            accessMessage
        }
    }

    private var refreshButton: some View {
        agendaButton { refreshCount += 1 } label: {
            Image(systemName: "arrow.clockwise")
                .foregroundStyle(secondaryText)
                .frame(minWidth: embedded ? 24 : nil, minHeight: embedded ? 24 : nil)
                .contentShape(Rectangle())
        }
        .accessibilityLabel(DCText("새로 고침"))
        .help(DCText("새로 고침"))
        .focused($focusedReminderControl, equals: .refresh)
    }

    private var embeddedActions: some View {
        HStack(spacing: 8) {
            if store.access(for: kind) == .connected {
                refreshButton
            } else if [.off, .needsPermission].contains(store.access(for: kind)), let openConnections {
                agendaButton(action: openConnections) {
                    Text(DCText("연결 설정 열기"))
                        .foregroundStyle(colorScheme == .light ? Color.primary : .accentColor)
                        .frame(minHeight: 24)
                        .contentShape(Rectangle())
                }
            }
            Spacer(minLength: 0)
            agendaButton(action: openApp) {
                Label(DCText("%@ 앱 열기", kind.title), systemImage: "arrow.up.right")
                    .foregroundStyle(secondaryText)
                    .lineLimit(1)
                    .frame(minHeight: 24)
                    .contentShape(Rectangle())
            }
        }
        .font(.callout)
        .buttonStyle(.borderless)
        .frame(minHeight: 24)
    }

    @ViewBuilder
    private var accessMessage: some View {
        switch store.access(for: kind) {
        case .off, .needsPermission:
            message(embedded && openConnections != nil
                    ? DCText("연결 설정에서 %@ 접근을 허용하세요.", kind.title)
                    : DCText("Dynamic Continent 설정 › 연결에서 %@ 접근을 허용하면 여기에 표시됩니다.", kind.title))
        case .denied:
            message(DCText("시스템 설정의 개인정보 보호 및 보안에서 %@ 접근을 허용해 주세요.", kind.title))
        case .restricted:
            message(DCText("이 Mac에서는 %@ 접근이 제한되어 있습니다.", kind.title))
        case .connected: message(DCText("캘린더를 불러오지 못했습니다. 새로 고침해 주세요."))
        }
    }

    private func monthView(_ month: ShelfCalendarMonth, today: DateInterval, selected: DateInterval,
                           calendar: Calendar) -> some View {
        let locale = DCLanguage.current.locale
        var namedCalendar = calendar
        namedCalendar.locale = locale
        let weekdays = namedCalendar.shortStandaloneWeekdaySymbols
        let monthLabel = month.interval.start.formatted(
            Date.FormatStyle(locale: locale, calendar: calendar, timeZone: calendar.timeZone).year().month(.wide)
        )
        let keyboardDay = month.contains(selected.start) ? selected.start : month.interval.start
        return VStack(spacing: 7) {
            HStack(spacing: 3) {
                Text(monthLabel)
                    .font(.title3.weight(.semibold))
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
                    .layoutPriority(1)
                    .accessibilityAddTraits(.isHeader)
                Spacer(minLength: 0)
                agendaButton {
                    selectedDate = nil
                    visibleMonth = nil
                } label: {
                    Text(DCText("오늘"))
                        .font(.caption.weight(.medium))
                        .foregroundStyle(secondaryText)
                        .fixedSize(horizontal: true, vertical: false)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(.primary.opacity(0.08), in: Capsule())
                        .frame(minHeight: embedded ? 24 : nil)
                        .contentShape(Rectangle())
                }
                .accessibilityLabel(DCText("오늘로 이동"))
                .controlSize(.small)
                monthButton("이전 달", symbol: "chevron.backward", offset: -1, from: month.interval.start, calendar: calendar)
                monthButton("다음 달", symbol: "chevron.forward", offset: 1, from: month.interval.start, calendar: calendar)
            }
            .buttonStyle(.borderless)
            Grid(horizontalSpacing: 3, verticalSpacing: embedded ? 2.5 : 3) {
                GridRow {
                    ForEach(0..<7) { column in
                        let date = month.weeks.lazy.compactMap { $0[column] }.first
                        let weekend = date.map { calendar.isDateInWeekend($0) } ?? false
                        Text(weekdays[(calendar.firstWeekday - 1 + column) % 7])
                            .font(.caption.weight(.medium))
                            .foregroundStyle(weekend ? secondaryText : .primary)
                            .frame(maxWidth: .infinity)
                            .accessibilityHidden(true)
                    }
                }
                ForEach(month.weeks.indices, id: \.self) { row in
                    GridRow {
                        ForEach(0..<7) { column in
                            if let date = month.weeks[row][column] {
                                if embedded && date == keyboardDay {
                                    Color.clear.frame(height: dayCellHeight)
                                        .anchorPreference(key: CalendarKeyboardCell.self, value: .bounds) { $0 }
                                        .accessibilityHidden(true)
                                } else {
                                    dateButton(date, isInMonth: month.contains(date),
                                               isToday: today.start == date, isSelected: selected.start == date,
                                               isKeyboardEntry: false, calendar: calendar)
                                        .id(date)
                                }
                            } else {
                                Color.clear.frame(height: dayCellHeight).accessibilityHidden(true)
                            }
                        }
                    }
                }
            }
            .overlayPreferenceValue(CalendarKeyboardCell.self) { anchor in
                GeometryReader { geometry in
                    if let anchor {
                        let cell = geometry[anchor]
                        // Keep the focusable AppKit control mounted while the selected date moves to another row or month.
                        dateButton(keyboardDay, isInMonth: true, isToday: today.start == keyboardDay,
                                   isSelected: selected.start == keyboardDay, isKeyboardEntry: true, calendar: calendar)
                            .frame(width: cell.width, height: cell.height)
                            .position(x: cell.midX, y: cell.midY)
                    }
                }
            }
        }
    }

    private var dayCellHeight: CGFloat { embedded ? 23 : 25 }

    private func monthButton(_ label: String, symbol: String, offset: Int, from month: Date,
                             calendar: Calendar) -> some View {
        agendaButton {
            guard let moved = calendar.date(byAdding: .month, value: offset, to: month) else { return }
            visibleMonth = ShelfCalendarDay(moved, calendar: calendar)
        } label: {
            Image(systemName: symbol)
                .foregroundStyle(secondaryText)
                .frame(width: embedded ? 24 : 14, height: embedded ? 24 : nil)
                .contentShape(Rectangle())
        }
        .controlSize(.small)
        .accessibilityLabel(DCText(label))
        .help(DCText(label))
    }

    private func dateButton(_ date: Date, isInMonth: Bool, isToday: Bool, isSelected: Bool, isKeyboardEntry: Bool,
                            calendar: Calendar) -> some View {
        let day = ShelfCalendarDay(date, calendar: calendar)
        let textColor: Color
        if isToday {
            textColor = .white
        } else if isSelected {
            textColor = .primary
        } else if !isInMonth {
            let opacity = colorScheme == .dark ? 0.56 : 0.71
            textColor = Color.primary.opacity(colorSchemeContrast == .increased ? 0.84 : opacity)
        } else {
            textColor = calendar.isDateInWeekend(date) ? secondaryText : .primary
        }
        return agendaButton(isKeyboardEntry: isKeyboardEntry) {
            selectedDate = day
            if !isInMonth { visibleMonth = day }
        } label: {
            Text(calendar.component(.day, from: date).formatted(.number.locale(DCLanguage.current.locale)))
                .font(.callout.weight(isSelected || isToday ? .semibold : .regular))
                .monospacedDigit()
                .foregroundStyle(textColor)
                .frame(width: 20, height: 20)
                .background(isToday ? Self.todayRed : .clear, in: Circle())
                .frame(width: dayCellHeight, height: dayCellHeight)
                .overlay {
                    if isSelected {
                        let contrast = colorSchemeContrast == .increased
                        Circle().strokeBorder(Color.primary.opacity(contrast || colorScheme == .light ? 0.9 : 0.65),
                                              lineWidth: contrast ? 2 : 1.25)
                    }
                }
                .frame(maxWidth: .infinity)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(formattedDate(date, calendar: calendar, date: .complete))
        .accessibilityValue(isToday ? DCText("오늘") : "")
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .onKeyPress(keys: [.leftArrow, .rightArrow, .upArrow, .downArrow]) { press in
            guard embedded, press.modifiers.intersection([.command, .option, .control, .shift]).isEmpty else { return .ignored }
            let offset: Int
            switch press.key {
            case .leftArrow: offset = -1
            case .rightArrow: offset = 1
            case .upArrow: offset = -7
            case .downArrow: offset = 7
            default: return .ignored
            }
            guard let target = calendar.date(byAdding: .day, value: offset, to: date) else { return .ignored }
            let targetDay = ShelfCalendarDay(target, calendar: calendar)
            selectedDate = targetDay
            visibleMonth = targetDay
            return .handled
        }
    }

    @ViewBuilder
    private func agendaButton<Label: View>(isKeyboardEntry: Bool = true, action: @escaping () -> Void,
                                           @ViewBuilder label: () -> Label) -> some View {
        let button = Button(action: action, label: label)
        if embedded {
            // The island's keyboard session supports editing and traversing the agenda
            // even when activation-only controls are skipped by the system Tab policy.
            button.focusable(isKeyboardEntry, interactions: .edit)
                .onKeyPress(keys: [.space, .return], phases: .down) { press in
                    guard press.modifiers.intersection([.command, .option, .control, .shift]).isEmpty else { return .ignored }
                    action()
                    return .handled
                }
        } else {
            button
        }
    }

    @ViewBuilder
    private func calendarContent(day: DateInterval, today: DateInterval, calendar: Calendar) -> some View {
        if store.access(for: kind) != .connected {
            accessMessage
        } else if day == today {
            switch store.calendarAgenda {
            case .failed:
                calendarReadFailed
            case .loaded(let agenda) where agenda.day == day:
                let upcoming = agenda.next.flatMap { $0.occurs(in: day) ? nil : $0 }
                if embedded {
                    dayEvents(agenda.today, on: day, isToday: true, calendar: calendar, next: agenda.next?.id,
                              upcoming: upcoming)
                } else {
                    VStack(alignment: .leading, spacing: 10) {
                        dayEvents(agenda.today, on: day, isToday: true, calendar: calendar)
                        if let next = agenda.next {
                            upcomingEvent(next, calendar: calendar)
                        } else {
                            heading(DCText("다음 일정"))
                            message(DCText("앞으로 %lld일 동안 예정된 일정이 없습니다.", Int64(ShelfTodayAgenda.upcomingDays)))
                        }
                    }
                }
            default: loading
            }
        } else {
            switch store.events(for: day) {
            case .idle: loading
            case .failed: calendarReadFailed
            case .loaded(let events): dayEvents(events, on: day, isToday: false, calendar: calendar)
            }
        }
    }

    private var calendarReadFailed: some View {
        message(DCText("캘린더를 불러오지 못했습니다. 새로 고침해 주세요."))
    }

    @ViewBuilder
    private func dayEvents(_ events: [ShelfAgendaEvent], on day: DateInterval, isToday: Bool, calendar: Calendar,
                           next: ShelfAgendaEvent.ID? = nil, upcoming: ShelfAgendaEvent? = nil) -> some View {
        if events.count + (upcoming == nil ? 0 : 1) <= 2 {
            if events.isEmpty {
                message(isToday ? DCText("오늘 일정이 없습니다.") : DCText("선택한 날짜에 일정이 없습니다."))
            } else {
                eventRows(events, on: day, calendar: calendar, next: next)
            }
            if let upcoming { upcomingEvent(upcoming, calendar: calendar) }
        } else if embedded {
            List {
                ForEach(events) { event in
                    eventRow(event, showDate: !event.isAllDay && event.start < day.start, calendar: calendar,
                             isNext: event.id == next)
                        .listRowInsets(.init(top: 3, leading: 0, bottom: 3, trailing: 0))
                        .listRowBackground(Color.clear)
                }
                if let upcoming {
                    upcomingEvent(upcoming, calendar: calendar)
                        .listRowInsets(.init(top: 7, leading: 0, bottom: 3, trailing: 0))
                        .listRowBackground(Color.clear)
                }
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
            .accessibilityLabel(isToday ? DCText("오늘 일정") : DCText("선택한 날짜의 일정"))
            .id(day)
        } else {
            ScrollView { eventRows(events, on: day, calendar: calendar) }
                .frame(idealHeight: 108, maxHeight: 108)
                .accessibilityLabel(DCText("선택한 날짜의 일정"))
        }
    }

    private func upcomingEvent(_ event: ShelfAgendaEvent, calendar: Calendar) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            heading(DCText("다음 일정"))
            eventRow(event, showDate: true, calendar: calendar)
        }
    }

    private func eventRows(_ events: [ShelfAgendaEvent], on day: DateInterval, calendar: Calendar,
                           next: ShelfAgendaEvent.ID? = nil) -> some View {
        LazyVStack(alignment: .leading, spacing: 9) {
            ForEach(events) { event in
                eventRow(event, showDate: !event.isAllDay && event.start < day.start, calendar: calendar,
                         isNext: event.id == next)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder
    private var remindersContent: some View {
        let items = displayedReminders
        switch store.reminders {
        case .idle:
            if items.isEmpty { loading }
        case .failed: message(DCText("미리 알림을 불러오지 못했습니다. 새로 고침해 주세요."))
        case .loaded:
            if items.isEmpty { message(DCText("완료할 미리 알림이 없습니다.")) }
        }
        if !items.isEmpty {
            if items.count <= 3 {
                reminderRows(items)
            } else if embedded {
                List(items) { reminder in
                    reminderRow(reminder)
                        .listRowInsets(.init(top: 4, leading: 0, bottom: 4, trailing: 0))
                        .listRowBackground(Color.clear)
                }
                .listStyle(.plain)
                .scrollContentBackground(.hidden)
                .accessibilityLabel(DCText("미리 알림 목록"))
            } else {
                ScrollView { reminderRows(items) }
                    .frame(idealHeight: 200, maxHeight: 200)
                    .accessibilityLabel(DCText("미리 알림 목록"))
            }
        }
    }

    private func reminderRows(_ items: [ShelfAgendaReminder]) -> some View {
        LazyVStack(alignment: .leading, spacing: embedded ? 7 : 10) {
            ForEach(items) { reminder in
                if embedded, reminder.id != items.first?.id { Divider() }
                reminderRow(reminder)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var loading: some View {
        ProgressView(DCText("%@ 불러오는 중", kind.title))
            .controlSize(.small)
    }

    private func heading(_ title: String) -> some View {
        Text(title)
            .font(.subheadline.weight(.semibold))
            .accessibilityAddTraits(.isHeader)
    }

    private func message(_ value: String) -> some View {
        Text(value)
            .font(.callout)
            .foregroundStyle(secondaryText)
            .fixedSize(horizontal: false, vertical: true)
    }

    private func eventRow(_ event: ShelfAgendaEvent, showDate: Bool, calendar: Calendar, isNext: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(event.displayTitle)
                    .font((embedded ? Font.callout : .body).weight(.medium))
                    .lineLimit(2)
                if isNext {
                    Text(DCText("다음 일정"))
                        .font(.caption2.weight(.semibold))
                        .padding(.horizontal, 5)
                        .padding(.vertical, 2)
                        .background(.primary.opacity(0.08), in: Capsule())
                        .fixedSize()
                }
            }
            Text(eventTime(event, showDate: showDate, calendar: calendar))
                .font(.caption)
                .foregroundStyle(secondaryText)
        }
        .padding(.leading, 9)
        .padding(.vertical, 1)
        .overlay(alignment: .leading) {
            Capsule()
                .fill(Color.accentColor.opacity(event.isAllDay || isNext ? 1 : 0.65))
                .frame(width: 2)
                .accessibilityHidden(true)
        }
        .accessibilityElement(children: .combine)
    }

    private func formattedDate(_ value: Date, calendar: Calendar, date: Date.FormatStyle.DateStyle,
                               time: Date.FormatStyle.TimeStyle = .omitted) -> String {
        value.formatted(Date.FormatStyle(date: date, time: time, locale: DCLanguage.current.locale,
                                        calendar: calendar, timeZone: calendar.timeZone))
    }

    private func eventTime(_ event: ShelfAgendaEvent, showDate: Bool, calendar: Calendar) -> String {
        let day = showDate ? formattedDate(event.start, calendar: calendar, date: .abbreviated) + " · " : ""
        if event.isAllDay { return day + DCText("종일") }
        let time = formattedDate(event.start, calendar: calendar, date: .omitted, time: .shortened)
        guard event.start < event.end else { return day + time }
        let sameDay = calendar.isDate(event.start, inSameDayAs: event.end)
        let end = formattedDate(event.end, calendar: calendar, date: sameDay ? .omitted : .abbreviated, time: .shortened)
        return day + time + " – " + end
    }

    private func reminderRow(_ reminder: ShelfAgendaReminder) -> some View {
        let isCompleted = completedReminders[reminder.id] != nil
        return HStack(alignment: .top, spacing: 8) {
            if isCompleted {
                Image(systemName: "checkmark.circle.fill")
                    .foregroundStyle(.tint)
                    .frame(width: 24, height: 22)
                    .accessibilityHidden(true)
            } else if reminder.canComplete {
                agendaButton {
                    completeReminder(reminder)
                } label: {
                    Image(systemName: "circle")
                        .frame(width: 24, height: 22)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.borderless)
                .help(DCText("완료로 표시"))
                .accessibilityLabel(reminder.completionLabel)
                .focused($focusedReminderControl, equals: .item(reminder.id))
            } else {
                Image(systemName: "lock")
                    .foregroundStyle(secondaryText)
                    .frame(width: 24, height: 22)
                    .accessibilityLabel(DCText("읽기 전용"))
                    .accessibilityHidden(embedded)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(reminder.displayTitle)
                    .font(embedded ? .callout : .body)
                    .strikethrough(isCompleted)
                    .foregroundStyle(Color.primary.opacity(isCompleted ? 0.75 : 1))
                    .lineLimit(embedded ? 1 : 2)
                    .help(reminder.displayTitle)
                if embedded {
                    let details = [reminder.list, reminder.due.map(reminderDue), reminder.canComplete ? nil : DCText("읽기 전용")]
                        .compactMap { $0 }
                    if !details.isEmpty {
                        Text(details.joined(separator: " · "))
                            .font(.caption)
                            .foregroundStyle(secondaryText)
                            .lineLimit(1)
                    }
                } else {
                    if let list = reminder.list { Text(list).font(.caption).foregroundStyle(secondaryText) }
                    if let due = reminder.due {
                        Text(reminderDue(due))
                            .font(.caption)
                            .foregroundStyle(secondaryText)
                    }
                }
            }
            .accessibilityElement(children: .combine)
            .accessibilityValue(isCompleted ? DCText("완료됨") : "")
        }
    }

    private func completeReminder(_ reminder: ShelfAgendaReminder) {
        let hadFocus = focusedReminderControl == .item(reminder.id)
        guard store.completeReminder(reminder.id) else { return }
        completedReminders[reminder.id] = reminder
        refreshCount += 1
        guard hadFocus else { return }

        let rows = displayedReminders
        // A scrolling list may not have mounted the next control yet. The footer stays visible.
        let next = rows.count <= 3 ? rows.drop(while: { $0.id != reminder.id }).dropFirst()
            .first { $0.canComplete && completedReminders[$0.id] == nil } : nil
        focusedReminderControl = next.map { .item($0.id) } ?? .refresh
    }

    private func reminderDue(_ due: ShelfAgendaReminder.Due) -> String {
        let dueDate = due.date.formatted(Date.FormatStyle(date: .abbreviated, time: due.includesTime ? .shortened : .omitted,
                                                         locale: DCLanguage.current.locale))
        return DCText("기한 %@", dueDate)
    }

    private func openApp() {
        let workspace = NSWorkspace.shared
        guard let app = workspace.urlForApplication(withBundleIdentifier: kind.bundleIdentifier) else {
            openFailed = true
            return
        }
        openFailed = false
        Task {
            do {
                _ = try await workspace.openApplication(at: app, configuration: .init())
            } catch {
                openFailed = true
            }
        }
    }
}

struct ShelfAgendaSettingsView: View {
    @ObservedObject var store: ShelfAgendaStore

    var body: some View {
        Section(DCText("일정 및 미리 알림")) {
            ForEach(AgendaKind.allCases, id: \.self) { kind in
                LabeledContent {
                    HStack {
                        if store.requesting == kind {
                            ProgressView(DCText("권한 확인 중")).controlSize(.small)
                        } else if [.off, .needsPermission].contains(store.access(for: kind)) {
                            Button(DCText("접근 허용…")) { Task { await store.enableFromSettings(kind) } }
                                .accessibilityLabel(DCText("%@ 접근 허용", kind.title))
                                .disabled(store.requesting != nil)
                        }
                        if store.isEnabled(kind) && store.requesting != kind {
                            Button(DCText("끄기")) { store.disableFromSettings(kind) }
                                .accessibilityLabel(DCText("선반에서 %@ 끄기", kind.title))
                        }
                    }
                } label: {
                    Text(kind.title)
                    Text(description(for: kind))
                }
            }
        }
        .onAppear { store.updateAccess() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            store.updateAccess()
        }
        .onReceive(NotificationCenter.default.publisher(for: .EKEventStoreChanged).receive(on: RunLoop.main)) { _ in
            store.updateAccess()
        }
    }

    private func description(for kind: AgendaKind) -> String {
        if store.requestFailure == kind { return DCText("권한을 확인하지 못했습니다. 다시 시도해 주세요.") }
        switch store.access(for: kind) {
        case .off, .needsPermission:
            switch kind {
            case .calendar: return DCText("달력에서 선택한 날짜의 일정을 표시합니다.")
            case .reminders: return DCText("미완료 항목을 표시하며 직접 완료할 수 있습니다.")
            }
        case .connected: return DCText("선반에서 사용 중")
        case .denied: return DCText("시스템 설정 › 개인정보 보호 및 보안에서 허용해 주세요.")
        case .restricted: return DCText("이 Mac에서 접근이 제한되어 있습니다.")
        }
    }
}
