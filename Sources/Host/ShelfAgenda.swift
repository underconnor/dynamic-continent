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
}

struct ShelfTodayAgenda: Equatable {
    let day: DateInterval
    let today: [ShelfAgendaEvent]
    let next: ShelfAgendaEvent?

    static let upcomingDays = 30
    private let nextAfterToday: ShelfAgendaEvent?

    var nextBoundary: Date { min(next?.start ?? day.end, day.end) }

    init(events: [ShelfAgendaEvent], today: DateInterval, until: Date, now: Date) {
        let ordered = events.sorted {
            if $0.start != $1.start { return $0.start < $1.start }
            if $0.isAllDay != $1.isAllDay { return $0.isAllDay }
            return $0.identifier < $1.identifier
        }
        let todaysEvents = ordered.filter {
            $0.start < today.end && ($0.end > today.start || $0.start >= today.start)
        }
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
}

enum ShelfAgendaPermission {
    case undetermined, granted, denied, restricted
}

@MainActor
protocol ShelfAgendaSource {
    func permission(for kind: AgendaKind) -> ShelfAgendaPermission
    func requestFullAccess(for kind: AgendaKind) async throws -> Bool
    func events(in interval: DateInterval) throws -> [ShelfAgendaEvent]
    func incompleteReminders(calendar: Calendar) async throws -> [ShelfAgendaReminder]
    func completeReminder(_ id: String) throws
}

@MainActor
private final class EventKitAgendaSource: ShelfAgendaSource {
    private enum Failure: Error {
        case permission, fetch, reminderUnavailable
    }

    private lazy var store = EKEventStore()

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

    func events(in interval: DateInterval) throws -> [ShelfAgendaEvent] {
        guard permission(for: .calendar) == .granted else { throw Failure.permission }
        let predicate = store.predicateForEvents(withStart: interval.start, end: interval.end, calendars: nil)
        return store.events(matching: predicate).compactMap { event in
            guard event.status != .canceled, let start = event.startDate, let end = event.endDate else { return nil }
            return ShelfAgendaEvent(identifier: event.eventIdentifier ?? event.calendarItemIdentifier,
                                    title: event.title, start: start, end: end,
                                    isAllDay: event.isAllDay)
        }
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
            defer { requesting = nil }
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
        case .calendar: calendarAgenda = .idle
        case .reminders:
            reminders = .idle
            completionFailure = nil
        }
    }

    func refresh(_ kind: AgendaKind) async {
        guard !Task.isCancelled else { return }
        updateAccess()
        guard access(for: kind) == .connected else { return }
        let token = UUID()
        refreshes[kind] = token
        do {
            let calendar = calendar()
            switch kind {
            case .calendar:
                let instant = now()
                guard let day = calendar.dateInterval(of: .day, for: instant),
                      let end = calendar.date(byAdding: .day, value: ShelfTodayAgenda.upcomingDays, to: instant)
                else { calendarAgenda = .failed; return }
                let events = try source.events(in: DateInterval(start: day.start, end: end))
                guard canPublish(kind, token: token) else { return }
                calendarAgenda = .loaded(ShelfTodayAgenda(events: events, today: day, until: end, now: instant))
            case .reminders:
                let items = try await source.incompleteReminders(calendar: calendar)
                guard canPublish(kind, token: token) else { return }
                reminders = .loaded(items.sorted {
                    if $0.due?.date != $1.due?.date {
                        return ($0.due?.date ?? .distantFuture) < ($1.due?.date ?? .distantFuture)
                    }
                    let titleOrder = ($0.title ?? ShelfAgendaReminder.untitled)
                        .localizedStandardCompare($1.title ?? ShelfAgendaReminder.untitled)
                    return titleOrder == .orderedSame ? $0.id < $1.id : titleOrder == .orderedAscending
                })
            }
        } catch {
            guard canPublish(kind, token: token) else { return }
            switch kind {
            case .calendar: calendarAgenda = .failed
            case .reminders: reminders = .failed
            }
        }
    }

    func refreshWhilePresented(_ kind: AgendaKind) async {
        await refresh(kind)
        guard kind == .calendar, var token = refreshes[.calendar] else { return }
        while canPublish(.calendar, token: token), case .loaded(let agenda) = calendarAgenda {
            let boundary = agenda.nextBoundary
            let delay = boundary.timeIntervalSince(now())
            if delay > 0 {
                do { try await sleep(delay) } catch { return }
            }
            guard canPublish(.calendar, token: token) else { return }
            let instant = now()
            if instant < agenda.day.start || instant >= agenda.day.end {
                await refresh(.calendar)
                guard let refreshed = refreshes[.calendar] else { return }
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
    let kind: AgendaKind
    @State private var refreshCount = 0
    @State private var openFailed = false

    private struct Refresh: Equatable {
        let kind: AgendaKind
        let access: ShelfAgendaStore.Access
        let count: Int
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Label(kind.title, systemImage: kind.symbol)
                    .font(.headline)
                    .accessibilityAddTraits(.isHeader)
                Spacer()
                if store.access(for: kind) == .connected {
                    Button { refreshCount += 1 } label: {
                        Image(systemName: "arrow.clockwise")
                    }
                    .accessibilityLabel(DCText("새로 고침"))
                    .help(DCText("새로 고침"))
                }
            }
            content
            if let failure = store.completionFailure, kind == .reminders,
               case .loaded(let items) = store.reminders, let item = items.first(where: { $0.id == failure }) {
                Label(DCText("%@ 완료를 저장하지 못했습니다. 다시 시도해 주세요.", item.displayTitle),
                      systemImage: "exclamationmark.circle")
                    .font(.caption)
            }
            Divider()
            if openFailed {
                Text(DCText("%@ 앱을 열 수 없습니다.", kind.title))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Button(DCText("%@ 앱 열기", kind.title)) { openApp() }
        }
        .padding(16)
        .frame(width: 330, alignment: .leading)
        .task(id: Refresh(kind: kind, access: store.access(for: kind), count: refreshCount)) {
            await store.refreshWhilePresented(kind)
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
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            store.updateAccess()
            refreshCount += 1
        }
        .onDisappear { store.clear(kind) }
    }

    @ViewBuilder
    private var content: some View {
        switch store.access(for: kind) {
        case .off, .needsPermission:
            message(DCText("Dynamic Continent 설정 › 연결에서 %@ 접근을 허용하면 여기에 표시됩니다.", kind.title))
        case .denied:
            message(DCText("시스템 설정의 개인정보 보호 및 보안에서 %@ 접근을 허용해 주세요.", kind.title))
        case .restricted:
            message(DCText("이 Mac에서는 %@ 접근이 제한되어 있습니다.", kind.title))
        case .connected:
            switch kind {
            case .calendar: calendarContent
            case .reminders: remindersContent
            }
        }
    }

    @ViewBuilder
    private var calendarContent: some View {
        switch store.calendarAgenda {
        case .idle: loading
        case .failed: message(DCText("캘린더를 불러오지 못했습니다. 새로 고침해 주세요."))
        case .loaded(let agenda):
            heading(DCText("오늘"))
            if agenda.today.isEmpty {
                message(DCText("오늘 일정이 없습니다."))
            } else if agenda.today.count <= 3 {
                todayRows(agenda)
            } else {
                ScrollView { todayRows(agenda) }
                    .frame(idealHeight: 140, maxHeight: 140)
                    .accessibilityLabel(DCText("오늘 일정"))
            }
            heading(DCText("다음 일정"))
            if let next = agenda.next {
                eventRow(next, showDate: true)
            } else {
                message(DCText("앞으로 %lld일 동안 예정된 일정이 없습니다.", Int64(ShelfTodayAgenda.upcomingDays)))
            }
        }
    }

    private func todayRows(_ agenda: ShelfTodayAgenda) -> some View {
        LazyVStack(alignment: .leading, spacing: 9) {
            ForEach(agenda.today) { event in
                eventRow(event, showDate: !event.isAllDay && event.start < agenda.day.start)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder
    private var remindersContent: some View {
        switch store.reminders {
        case .idle: loading
        case .failed: message(DCText("미리 알림을 불러오지 못했습니다. 새로 고침해 주세요."))
        case .loaded(let items):
            if items.isEmpty {
                message(DCText("완료할 미리 알림이 없습니다."))
            } else if items.count <= 3 {
                reminderRows(items)
            } else {
                ScrollView { reminderRows(items) }
                    .frame(idealHeight: 200, maxHeight: 200)
                    .accessibilityLabel(DCText("미완료 미리 알림"))
            }
        }
    }

    private func reminderRows(_ items: [ShelfAgendaReminder]) -> some View {
        LazyVStack(alignment: .leading, spacing: 10) {
            ForEach(items) { reminder in reminderRow(reminder) }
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
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
    }

    private func eventRow(_ event: ShelfAgendaEvent, showDate: Bool) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(event.displayTitle).lineLimit(2)
            Text(eventTime(event, showDate: showDate))
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .accessibilityElement(children: .combine)
    }

    private func eventTime(_ event: ShelfAgendaEvent, showDate: Bool) -> String {
        let locale = DCLanguage.current.locale
        let day = showDate ? event.start.formatted(Date.FormatStyle(date: .abbreviated, time: .omitted, locale: locale)) + " · " : ""
        if event.isAllDay { return day + DCText("종일") }
        let time = event.start.formatted(Date.FormatStyle(date: .omitted, time: .shortened, locale: locale))
        guard event.start < event.end else { return day + time }
        let sameDay = Calendar.autoupdatingCurrent.isDate(event.start, inSameDayAs: event.end)
        let end = event.end.formatted(Date.FormatStyle(date: sameDay ? .omitted : .abbreviated, time: .shortened, locale: locale))
        return day + time + " – " + end
    }

    private func reminderRow(_ reminder: ShelfAgendaReminder) -> some View {
        HStack(alignment: .top, spacing: 8) {
            if reminder.canComplete {
                Button {
                    if store.completeReminder(reminder.id) { refreshCount += 1 }
                } label: {
                    Image(systemName: "circle")
                        .frame(width: 24, height: 22)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.borderless)
                .help(DCText("완료로 표시"))
                .accessibilityLabel(reminder.completionLabel)
            } else {
                Image(systemName: "lock")
                    .foregroundStyle(.secondary)
                    .frame(width: 24, height: 22)
                    .accessibilityLabel(DCText("읽기 전용"))
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(reminder.displayTitle).lineLimit(2)
                if let list = reminder.list { Text(list).font(.caption).foregroundStyle(.secondary) }
                if let due = reminder.due {
                    let dueDate = due.date.formatted(Date.FormatStyle(date: .abbreviated, time: due.includesTime ? .shortened : .omitted,
                                                                     locale: DCLanguage.current.locale))
                    Text(DCText("기한 %@", dueDate))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .accessibilityElement(children: .combine)
        }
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
                                .accessibilityLabel(DCText("노치에서 %@ 끄기", kind.title))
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
            case .calendar: return DCText("오늘 일정과 다음 일정을 표시합니다.")
            case .reminders: return DCText("미완료 항목을 표시하며 직접 완료할 수 있습니다.")
            }
        case .connected: return DCText("노치에서 사용 중")
        case .denied: return DCText("시스템 설정 › 개인정보 보호 및 보안에서 허용해 주세요.")
        case .restricted: return DCText("이 Mac에서 접근이 제한되어 있습니다.")
        }
    }
}
