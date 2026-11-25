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

enum ShelfHapticResponse: String {
    case standard, levelChange

    static let defaultsKey = "shelfHapticPattern"
    static let defaultValue = Self.standard

    static func current(in defaults: UserDefaults = .standard) -> Self {
        defaults.string(forKey: defaultsKey).flatMap(Self.init(rawValue:)) ?? defaultValue
    }
}

enum ShelfAdvancedPreferences {
    static func reset(in defaults: UserDefaults = .standard) {
        defaults.removeObject(forKey: ShelfHoverSensitivity.defaultsKey)
        defaults.removeObject(forKey: ShelfCloseDelay.defaultsKey)
    }
}

@MainActor
enum ShelfHapticFeedback: CaseIterable {
    case opening, dragTarget

    private static let log = Logger(subsystem: "kr.flyjung.DynamicContinent", category: "Haptics")
    var defaultsKey: String {
        switch self {
        case .opening: "shelfOpeningHapticEnabled"
        case .dragTarget: "shelfFileDragHapticEnabled"
        }
    }

    private var isEnabled: Bool {
        let defaults = UserDefaults.standard
        return (defaults.object(forKey: NotchShelfPreferences.openingHapticsKey) as? Bool ?? true) &&
               (defaults.object(forKey: defaultsKey) as? Bool ?? true)
    }

    func play(using request: @MainActor (Self) -> Void = Self.request) {
        guard isEnabled else { return }
        request(self)
    }

    static func playPreview(onRequest: () -> Void = {}) {
        guard !Task.isCancelled, let event = allCases.first(where: \.isEnabled) else { return }
        event.perform()
        onRequest()
    }

    static func request(_ event: Self) { event.perform() }

    private func perform() {
        let pattern: NSHapticFeedbackManager.FeedbackPattern
        switch ShelfHapticResponse.current() {
        case .standard: pattern = self == .dragTarget ? .alignment : .generic
        case .levelChange: pattern = .levelChange
        }
        // The shelf and drop guide can be nonactivating and outside normal window drawing.
        NSHapticFeedbackManager.defaultPerformer.perform(pattern, performanceTime: .now)
        Self.log.debug("Requested AppKit haptic pattern \(pattern.rawValue, privacy: .public)")
    }
}
