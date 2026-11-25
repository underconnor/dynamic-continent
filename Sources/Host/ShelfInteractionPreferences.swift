import AppKit
import os

enum ShelfHoverSensitivity: String, CaseIterable {
    case quick, standard, deliberate

    static let defaultsKey = "shelfHoverSensitivity"
    static let defaultValue = Self.standard

    static func current(in defaults: UserDefaults = .standard) -> Self {
        defaults.string(forKey: defaultsKey).flatMap(Self.init(rawValue:)) ?? defaultValue
    }

    var dwell: TimeInterval {
        switch self {
        case .quick: 0.04
        case .standard: 0.08
        case .deliberate: 0.18
        }
    }

    var title: String {
        switch self {
        case .quick: DCText("빠르게 (40밀리초)")
        case .standard: DCText("기본 (80밀리초)")
        case .deliberate: DCText("천천히 (180밀리초)")
        }
    }
}

enum ShelfCloseDelay: String, CaseIterable {
    case brief, standard, twoSeconds, fourSeconds

    static let defaultsKey = "shelfCloseDelay"
    static let defaultValue = Self.standard

    static func current(in defaults: UserDefaults = .standard) -> Self {
        defaults.string(forKey: defaultsKey).flatMap(Self.init(rawValue:)) ?? defaultValue
    }

    func milliseconds(nearShelf: Bool) -> Int {
        switch self {
        case .brief: nearShelf ? 210 : 100
        case .standard: nearShelf ? 320 : 150
        case .twoSeconds: 2_000
        case .fourSeconds: 4_000
        }
    }

    func duration(nearShelf: Bool) -> TimeInterval {
        TimeInterval(milliseconds(nearShelf: nearShelf)) / 1_000
    }

    var title: String {
        switch self {
        case .brief: DCText("짧게")
        case .standard: DCText("기본")
        case .twoSeconds: DCText("2초")
        case .fourSeconds: DCText("4초")
        }
    }
}

enum ShelfHapticResponse: String, CaseIterable {
    case singlePulse, doublePulse

    static let defaultsKey = "shelfHapticResponse"
    static let defaultValue = Self.singlePulse

    static func current(in defaults: UserDefaults = .standard) -> Self {
        defaults.string(forKey: defaultsKey).flatMap(Self.init(rawValue:)) ?? defaultValue
    }

    var title: String {
        switch self {
        case .singlePulse: DCText("한 번 (기본)")
        case .doublePulse: DCText("두 번")
        }
    }
}

enum ShelfAdvancedPreferences {
    static func reset(in defaults: UserDefaults = .standard) {
        defaults.removeObject(forKey: ShelfHoverSensitivity.defaultsKey)
        defaults.removeObject(forKey: ShelfCloseDelay.defaultsKey)
        defaults.removeObject(forKey: ShelfHapticResponse.defaultsKey)
    }
}

@MainActor
enum ShelfHapticFeedback {
    case opening, dragTarget

    private static let log = Logger(subsystem: "kr.flyjung.DynamicContinent", category: "Haptics")
    private static var pendingRepeat: (event: Self, task: Task<Void, Never>)?
    private static var isEnabled: Bool {
        UserDefaults.standard.object(forKey: NotchShelfPreferences.openingHapticsKey) as? Bool ?? true
    }

    func play(using request: @MainActor (Self) -> Void = Self.request) {
        guard Self.isEnabled else { return }
        request(self)
    }

    func playPreview(onRequest: () -> Void = {}) async {
        guard !Task.isCancelled, Self.isEnabled else { return }
        perform()
        onRequest()
        await repeatIfEnabled()
    }

    static func request(_ event: Self) {
        cancelPendingRepeat()
        event.perform()
        guard ShelfHapticResponse.current() == .doublePulse else { return }
        pendingRepeat = (event, Task {
            await event.repeatIfEnabled()
            if !Task.isCancelled { pendingRepeat = nil }
        })
    }

    static func cancelPendingRepeat(for event: Self? = nil) {
        guard let pendingRepeat, event == nil || event == pendingRepeat.event else { return }
        pendingRepeat.task.cancel()
        self.pendingRepeat = nil
    }

    private func repeatIfEnabled() async {
        guard ShelfHapticResponse.current() == .doublePulse else { return }
        do { try await Task.sleep(for: .milliseconds(100)) } catch { return }
        guard !Task.isCancelled, Self.isEnabled, ShelfHapticResponse.current() == .doublePulse else { return }
        perform()
    }

    private func perform() {
        let pattern: NSHapticFeedbackManager.FeedbackPattern = self == .dragTarget ? .alignment : .generic
        // The shelf and drop guide can be nonactivating and outside normal window drawing.
        NSHapticFeedbackManager.defaultPerformer.perform(pattern, performanceTime: .now)
        Self.log.debug("Requested AppKit haptic pattern \(pattern.rawValue, privacy: .public)")
    }
}
