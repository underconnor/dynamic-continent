import Foundation

#if os(macOS) && NATIVE_ACTIVITY
import ActivityKit
import os
#endif

@MainActor
enum NativeActivityBridge {
    enum Status: Equatable, Sendable {
        case unsupported
        case idle
        case registered
        case dismissedOrEnded
        case notAuthorized
        case startFailed
    }

    static var status: Status {
        #if os(macOS) && NATIVE_ACTIVITY
        if #available(macOS 27.3, *) {
            return NativeActivityController.shared.status
        }
        #endif
        return .unsupported
    }

    static func isStale(sessionID: UUID, revision: Int) -> Bool {
        #if os(macOS) && NATIVE_ACTIVITY
        if #available(macOS 27.3, *) {
            return Activity<ShareSessionActivityAttributes>.activities.contains { activity in
                guard activity.attributes.sessionID == sessionID else { return false }
                let content = activity.content
                return content.state.revision == revision
                    && (activity.activityState == .stale || content.staleDate.map { $0 <= .now } == true)
            }
        }
        #endif
        return false
    }

    static func sync(sessionID: UUID, revision: Int, fileCount: Int, phase: String) async {
        #if os(macOS) && NATIVE_ACTIVITY
        if #available(macOS 27.3, *), revision >= 0, fileCount >= 0 {
            await NativeActivityController.shared.sync(
                sessionID: sessionID,
                state: .init(
                    revision: revision,
                    fileCount: fileCount,
                    phase: .init(phaseName: phase),
                    languageCode: DCLanguage.current.languageCode
                )
            )
        }
        #endif
    }
}

#if os(macOS) && NATIVE_ACTIVITY
@available(macOS 27.3, *)
@MainActor
private final class NativeActivityController {
    typealias SessionActivity = Activity<ShareSessionActivityAttributes>
    typealias State = ShareSessionActivityAttributes.ContentState

    static let shared = NativeActivityController()

    private let log = Logger(
        subsystem: Bundle.main.bundleIdentifier ?? "DynamicContinent",
        category: "LiveActivity"
    )
    private let presentedKey = "nativeActivity.lastPresentedSession"
    private var pending: Task<Void, Never>?
    private var latest: (sessionID: UUID, revision: Int)?
    private(set) var status: NativeActivityBridge.Status = .idle

    func sync(sessionID: UUID, state: State) async {
        await enqueue {
            if let latest = self.latest, latest.sessionID == sessionID, latest.revision > state.revision {
                return
            }
            self.latest = (sessionID, state.revision)
            await self.reconcile(sessionID: sessionID, state: state)
        }
    }

    private func enqueue(_ operation: @escaping @MainActor () async -> Void) async {
        let previous = pending
        let work = Task {
            await previous?.value
            await operation()
        }
        pending = work
        await work.value
    }

    private func reconcile(sessionID: UUID, state: State) async {
        let activities = SessionActivity.activities
        let matching = activities.filter { $0.attributes.sessionID == sessionID }
        guard !matching.contains(where: { $0.content.state.revision > state.revision }) else { return }
        let current = state.fileCount == 0 ? nil : matching
            .filter { $0.activityState == .active || $0.activityState == .stale }
            .max { $0.content.state.revision < $1.content.state.revision }

        for activity in activities where activity.id != current?.id && activity.activityState != .dismissed {
            await Self.endActivity(id: activity.id)
        }
        if state.fileCount == 0 {
            if UserDefaults.standard.string(forKey: presentedKey) == sessionID.uuidString {
                UserDefaults.standard.removeObject(forKey: presentedKey)
            }
            status = .idle
            return
        }

        let staleDate = state.phase.isTransient ? Date.now.addingTimeInterval(10 * 60) : nil
        if let current {
            markAsPresented(sessionID)
            if current.content.state != state {
                await Self.updateActivity(id: current.id, state: state, staleDate: staleDate)
            }
            status = .registered
            return
        }

        guard ActivityAuthorizationInfo().areActivitiesEnabled else {
            status = .notAuthorized
            return
        }
        guard UserDefaults.standard.string(forKey: presentedKey) != sessionID.uuidString else {
            status = .dismissedOrEnded
            return
        }
        do {
            let content = ActivityContent(state: state, staleDate: staleDate)
            _ = try SessionActivity.request(attributes: .init(sessionID: sessionID), content: content)
            markAsPresented(sessionID)
            status = .registered
        } catch {
            status = .startFailed
            log.error("Live Activity request failed: \(String(describing: error), privacy: .private)")
        }
    }

    // ActivityKit's async methods run concurrently. Resolve a fresh Activity
    // here so controller-owned references are never sent across actors.
    @concurrent
    private static func endActivity(id: String) async {
        guard let activity = SessionActivity.activities.first(where: { $0.id == id }) else { return }
        await activity.end(nil, dismissalPolicy: .immediate)
    }

    @concurrent
    private static func updateActivity(id: String, state: State, staleDate: Date?) async {
        guard let activity = SessionActivity.activities.first(where: { $0.id == id }) else { return }
        await activity.update(ActivityContent(state: state, staleDate: staleDate))
    }

    private func markAsPresented(_ sessionID: UUID) {
        // Remember a successful presentation across launches. If the activity
        // later disappears while the host is stopped, leave the session hidden.
        UserDefaults.standard.set(sessionID.uuidString, forKey: presentedKey)
    }
}
#endif
