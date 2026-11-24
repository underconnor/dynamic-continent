import AppKit
import IslandCore
import Observation

@MainActor
@Observable
final class HostSessionModel {
    static let nativeActivityPreferenceKey = "nativeActivityEnabled"

    private(set) var session: ShareSession?
    private(set) var feedback: String?
    private(set) var storageError: String?
    private(set) var nativeStatus = NativeActivityBridge.status
    private(set) var canPurgePreviousStages = false
    private(set) var nativeActivityEnabled = UserDefaults.standard.bool(forKey: HostSessionModel.nativeActivityPreferenceKey)
    var onDropFeedback: ((String) -> Void)? {
        didSet {
            guard hasInterruptedDrop, let onDropFeedback else { return }
            hasInterruptedDrop = false
            onDropFeedback("이전 AirDrop 결과를 확인할 수 없습니다.")
        }
    }

    private let store: SessionStore?
    private let airDrop = SystemAirDrop()
    private(set) var isSharing = false
    private var hasInterruptedDrop = false
    private var needsActivitySync = false
    private var syncingActivity = false
    @ObservationIgnored private var airDropFocus: (id: UUID, previous: NSRunningApplication, resignation: any NSObjectProtocol)?
    @ObservationIgnored private var airDropFocusTask: Task<Void, Never>?

    var canShare: Bool {
        guard let session else { return false }
        return !isSharing && !session.files.isEmpty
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
        hasInterruptedDrop = store?.recoveredInterruptedDrop == true
        refresh()
        scheduleActivitySync()
    }

    isolated deinit {
        airDropFocusTask?.cancel()
        if let airDropFocus { NotificationCenter.default.removeObserver(airDropFocus.resignation) }
    }

    func updateActivityPreference() {
        nativeActivityEnabled = UserDefaults.standard.bool(forKey: Self.nativeActivityPreferenceKey)
        scheduleActivitySync()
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

    func revealOriginal(_ id: UUID) throws {
        let (vault, file) = try shelfFileSource(id)
        try vault.withOriginalURL(of: file) { url in
            NSWorkspace.shared.activateFileViewerSelecting([url])
        }
    }

    func shelfFileSource(_ id: UUID) throws -> (vault: FileVault, file: SessionFile) {
        guard let store, let file = store.session.files.first(where: { $0.id == id }) else {
            throw FileVaultError.unavailable
        }
        return (store.vault, file)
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
        guard let attempt else {
            if let feedback { onDropFeedback?(feedback) }
            return
        }
        let vault = store.vault
        prepare(attempt.id, from: window) { try vault.stage(attempt) }
    }

    /// Call inside the drop handler so the Finder URLs' temporary access is still available.
    @discardableResult
    func shareDroppedFiles(_ urls: [URL], from _: NSWindow) -> String? {
        guard let store else { return storageError ?? "AirDrop을 시작할 수 없습니다." }
        do {
            let drop = try store.beginDrop(urls)
            refresh()
            let vault = store.vault
            // The drop target is ordered out before sharing. Let AppKit place its own window.
            prepare(drop.id, from: nil) { try vault.stage(drop) }
            return nil
        } catch let error as DroppedShareError {
            return error.errorDescription
        } catch let error as FileVaultError {
            return dropFileError(error)
        } catch {
            return "AirDrop 시도를 저장하지 못했습니다. 저장 공간과 접근 권한을 확인하세요."
        }
    }

    private func prepare(
        _ id: UUID, from window: NSWindow?,
        stage: @escaping @Sendable () throws -> StagedBatch
    ) {
        clearAirDropFocus()
        Task { [weak self] in
            guard let self else { return }
            let isDrop = store?.droppedAttemptID == id
            if isDrop { onDropFeedback?("AirDrop에 보낼 파일을 준비하는 중…") }
            do {
                let batch = try await Task.detached(priority: .userInitiated, operation: stage).value
                present(batch, from: window)
            } catch {
                let message: String
                if isDrop, let error = error as? FileVaultError {
                    message = dropFileError(error)
                } else {
                    message = (error as? FileVaultError)?.errorDescription ?? "AirDrop에 사용할 파일을 준비할 수 없습니다."
                }
                preparationFailed(id, message: message)
            }
        }
    }

    private func dropFileError(_ error: FileVaultError) -> String {
        switch error {
        case .unavailable: "일부 파일을 열 수 없습니다. 위치와 접근 권한을 확인한 뒤 전체 파일을 다시 드롭하세요."
        case .replacedFile: "드롭한 파일이 다른 파일로 교체되었습니다. 전체 파일을 다시 드롭하세요."
        default: error.localizedDescription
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
            let isDrop = store.droppedAttemptID == batch.attemptID
            if isDrop { onDropFeedback?("시스템 AirDrop에서 계속하세요.") }
            let sourceWindow = window.flatMap { $0.isVisible ? $0 : nil }
            if sourceWindow == nil { activateForAirDrop(batch.attemptID) }
            airDrop.present(service, batch: batch, sourceWindow: sourceWindow)
        } catch {
            preparationFailed(batch.attemptID, message: "공유 상태를 저장할 수 없습니다. AirDrop을 열지 못했습니다.")
        }
    }

    private func preparationFailed(_ id: UUID, message: String) {
        guard let store else { return }
        let isDrop = store.droppedAttemptID == id
        var rejected = false
        withStore(isDrop: isDrop) { rejected = try store.preparationFailed(id) }
        if rejected {
            if !isDrop { feedback = message }
            onDropFeedback?(message)
        }
    }

    private func willShare(_ id: UUID) {
        guard let store else { return }
        withStore(isDrop: store.droppedAttemptID == id) { try store.markWillShare(id) }
    }

    private func finish(_ id: UUID, outcome: ShareOutcome) -> Bool {
        guard let store else { return false }
        let isDrop = store.droppedAttemptID == id
        var accepted = false
        withStore(isDrop: isDrop) { accepted = try store.finish(id, as: outcome) }
        if accepted {
            if outcome == .unknown { clearAirDropFocus(for: id) }
            else { restoreAirDropFocusAfterDismissal(id) }
        }
        if accepted, isDrop {
            let message = switch outcome {
            case .completed: "AirDrop이 공유를 완료했습니다."
            case .cancelled: "AirDrop이 취소되었습니다."
            case .failed: "AirDrop을 완료할 수 없습니다. 다시 드롭해 시도하세요."
            case .serviceEnded: "AirDrop이 닫혔습니다. 수신 결과는 확인할 수 없습니다."
            case .unknown: "AirDrop 결과를 확인할 수 없습니다."
            }
            onDropFeedback?(message)
        }
        return accepted
    }

    private func activateForAirDrop(_ id: UUID) {
        let app = NSApplication.shared
        if let previous = NSWorkspace.shared.frontmostApplication,
           previous.processIdentifier != NSRunningApplication.current.processIdentifier {
            let observer = NotificationCenter.default.addObserver(
                forName: NSApplication.didResignActiveNotification, object: app, queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated { self?.clearAirDropFocus(for: id) }
            }
            airDropFocus = (id, previous, observer)
        }
        app.activate()
    }

    private func clearAirDropFocus(for id: UUID? = nil) {
        guard let airDropFocus, id == nil || airDropFocus.id == id else { return }
        NotificationCenter.default.removeObserver(airDropFocus.resignation)
        self.airDropFocus = nil
        airDropFocusTask?.cancel()
        airDropFocusTask = nil
    }

    private func restoreAirDropFocusAfterDismissal(_ id: UUID) {
        guard airDropFocus?.id == id, airDropFocusTask == nil else { return }
        airDropFocusTask = Task { [weak self] in
            // The service delegate can be called before the picker orders out.
            for _ in 0..<30 {
                do { try await Task.sleep(for: .milliseconds(50)) } catch { return }
                guard let self, let focus = airDropFocus, focus.id == id else { return }
                let app = NSApplication.shared
                let windows = app.windows.filter(\.isVisible)
                let otherKeyWindow = app.keyWindow.map { $0.isVisible && $0.title != "AirDrop" } == true
                let otherWindow = windows.contains { $0.title != "AirDrop" && $0.canBecomeKey && !($0 is NotchPanel) }
                guard app.isActive, !focus.previous.isTerminated, !isSharing, !otherKeyWindow, !otherWindow,
                      NSWorkspace.shared.frontmostApplication?.processIdentifier == NSRunningApplication.current.processIdentifier else {
                    clearAirDropFocus(for: id)
                    return
                }
                if !windows.contains(where: { $0.title == "AirDrop" }) {
                    clearAirDropFocus(for: id)
                    focus.previous.activate()
                    return
                }
            }
            self?.clearAirDropFocus(for: id)
        }
    }

    @discardableResult
    private func withStore(isDrop: Bool = false, _ change: () throws -> Void) -> Bool {
        do {
            try change()
            refresh()
            return true
        } catch {
            let message = "공유 세션을 저장할 수 없습니다. 저장 공간과 접근 권한을 확인하세요."
            if isDrop {
                onDropFeedback?(message)
            } else {
                feedback = message
            }
            return false
        }
    }

    private func refresh() {
        canPurgePreviousStages = store?.canPurgePreviousStages == true
        isSharing = store?.isSharing == true
        guard let latest = store?.session, session != latest else { return }
        session = latest
        scheduleActivitySync()
    }

    private func scheduleActivitySync() {
        needsActivitySync = true
        guard !syncingActivity else { return }
        syncingActivity = true
        Task { [weak self] in await self?.syncActivity() }
    }

    private func syncActivity() async {
        while needsActivitySync {
            needsActivitySync = false
            let snapshot = session
            let enabled = nativeActivityEnabled
            await NativeActivityBridge.sync(
                sessionID: snapshot?.id ?? UUID(), revision: snapshot?.revision ?? 0,
                fileCount: enabled ? (snapshot?.activityFileCount ?? 0) : 0,
                phase: snapshot?.phase.rawValue ?? SharePhase.collecting.rawValue
            )
            if !needsActivitySync { nativeStatus = NativeActivityBridge.status }
        }
        syncingActivity = false
    }
}
