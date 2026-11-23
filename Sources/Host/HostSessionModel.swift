import AppKit
import IslandCore
import Observation

@MainActor
@Observable
final class HostSessionModel {
    private(set) var session: ShareSession?
    private(set) var feedback: String?
    private(set) var storageError: String?
    private(set) var nativeStatus = NativeActivityBridge.status
    private(set) var canPurgePreviousStages = false
    private let store: SessionStore?
    private let airDrop = SystemAirDrop()
    private var pendingActivity: [ShareSession] = []
    private var syncingActivity = false

    var canShare: Bool {
        guard let session else { return false }
        return session.attempt == nil && !session.files.isEmpty
    }

    init() {
        do {
            let appSupport = try FileManager.default.url(
                for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true
            )
            store = try SessionStore(directory: appSupport.appendingPathComponent("DynamicContinent", isDirectory: true))
        } catch {
            store = nil
            storageError = (error as? SessionStoreError)?.errorDescription
                ?? "공유 세션 저장소를 열 수 없습니다. 파일은 그대로 보관됩니다."
        }
        airDrop.willShare = { [weak self] id in self?.willShare(id) }
        airDrop.finish = { [weak self] id, outcome in self?.finish(id, outcome: outcome) ?? false }
        refresh()
    }

    @discardableResult
    func add(_ urls: [URL]) -> String? {
        guard let store else { return storageError ?? "공유 세션을 열 수 없습니다." }
        guard !urls.isEmpty else { return nil }
        var rejection: String?
        let saved = withStore {
            let result = try store.add(urls)
            var messages: [String] = []
            if result.duplicates > 0 {
                messages.append("이미 추가한 파일 \(result.duplicates)개를 건너뛰었습니다.")
            }
            if let first = result.rejected.first {
                let message = "파일 \(result.rejected.count)개를 추가하지 못했습니다. \(first.localizedDescription)"
                rejection = message
                messages.append(message)
            }
            feedback = messages.isEmpty ? nil : messages.joined(separator: " ")
        }
        return saved ? rejection : feedback
    }

    func remove(_ ids: Set<UUID>) {
        guard let store else { return }
        withStore {
            try store.remove(ids)
            feedback = nil
        }
    }

    func setActivityHidden(_ hidden: Bool) {
        guard let store else { return }
        withStore { try store.setActivityHidden(hidden) }
    }

    func purgePreviousStages() {
        guard let store, store.canPurgePreviousStages else { return }
        withStore {
            try store.purgePreviousStages()
            feedback = "이전 실행의 AirDrop 임시 사본을 정리했습니다."
        }
    }

    func share(from window: NSWindow?) {
        guard let store, canShare else { return }
        var attempt: ShareAttempt?
        withStore {
            attempt = try store.beginShare()
            feedback = nil
        }
        guard let attempt else { return }
        let vault = store.vault
        Task { [weak self, weak window] in
            do {
                let batch = try await Task.detached(priority: .userInitiated) { try vault.stage(attempt) }.value
                self?.present(batch, from: window)
            } catch {
                self?.preparationFailed(
                    attempt.id, message: (error as? FileVaultError)?.errorDescription
                        ?? "AirDrop에 사용할 파일을 준비할 수 없습니다."
                )
            }
        }
    }

    private func present(_ batch: StagedBatch, from window: NSWindow?) {
        guard let store else { return }
        guard let service = airDrop.service(for: batch) else {
            preparationFailed(batch.attemptID, message: "현재 이 파일에 AirDrop을 사용할 수 없습니다.")
            return
        }
        do {
            guard try store.markPresenting(batch) else { return }
            refresh()
            airDrop.present(service, batch: batch, sourceWindow: window)
        } catch {
            preparationFailed(batch.attemptID, message: "공유 상태를 저장할 수 없습니다. AirDrop을 열지 못했습니다.")
        }
    }

    private func preparationFailed(_ id: UUID, message: String) {
        guard let store else { return }
        withStore {
            if try store.preparationFailed(id) { feedback = message }
        }
    }

    private func willShare(_ id: UUID) {
        guard let store else { return }
        withStore { try store.markWillShare(id) }
    }

    private func finish(_ id: UUID, outcome: ShareOutcome) -> Bool {
        guard let store else { return false }
        var accepted = false
        withStore { accepted = try store.finish(id, as: outcome) }
        return accepted
    }

    @discardableResult
    private func withStore(_ change: () throws -> Void) -> Bool {
        do {
            try change()
            refresh()
            return true
        } catch {
            feedback = "공유 세션을 저장할 수 없습니다. 저장 공간과 접근 권한을 확인하세요."
            return false
        }
    }

    private func refresh() {
        canPurgePreviousStages = store?.canPurgePreviousStages == true
        guard let latest = store?.session, session != latest else { return }
        session = latest
        pendingActivity.append(latest)
        guard !syncingActivity else { return }
        syncingActivity = true
        Task { [weak self] in await self?.syncActivity() }
    }

    private func syncActivity() async {
        while !pendingActivity.isEmpty {
            let snapshot = pendingActivity.removeFirst()
            await NativeActivityBridge.sync(
                sessionID: snapshot.id, revision: snapshot.revision,
                fileCount: snapshot.activityFileCount, phase: snapshot.phase.rawValue
            )
            nativeStatus = NativeActivityBridge.status
        }
        syncingActivity = false
    }
}
