// Run with python3 QA/check-airdrop-presentation.py.
import AppKit
import IslandCore

@MainActor
final class SystemAirDrop {
    static var current: SystemAirDrop?
    var willShare: ((UUID) -> Void)?
    var finish: ((UUID, ShareOutcome) -> Bool)?
    var presented: UUID?
    var serviceAvailable = true

    init() { Self.current = self }
    func service(for batch: StagedBatch) -> Bool? { serviceAvailable ? true : nil }
    func present(_ service: Bool, batch: StagedBatch, sourceWindow: NSWindow?) { presented = batch.attemptID }
}

final class NotchPanel: NSWindow {}

@main
@MainActor
struct AirDropPresentationChecks {
    static func main() async throws {
        let root = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
        let original = root.appendingPathComponent("share.txt")
        let bytes = Data("Synthetic AirDrop fixture".utf8)
        try bytes.write(to: original)
        try await checkSharing(original: original, at: root.appendingPathComponent("session"))
        try checkRecovery(original: original, at: root.appendingPathComponent("recovery"))
        try check(Data(contentsOf: original) == bytes, "original stays intact")
        print("AirDrop presentation, stored outcomes and original checks passed")
    }

    private static func checkSharing(original: URL, at directory: URL) async throws {
        let model = HostSessionModel(checkDirectory: directory)
        let service = try require(SystemAirDrop.current)
        var shelfMessages = [String]()
        model.onDropFeedback = { shelfMessages.append($0) }
        _ = model.add([original])
        _ = model.add([original])
        try check(model.feedback?.contains("이미 추가한 파일") == true, "genuine storage feedback remains available")

        for outcome: ShareOutcome in [.completed, .cancelled, .serviceEnded, .unknown, .failed] {
            service.presented = nil
            try check(model.shareDroppedFiles([original], from: nil) == nil, "drop starts without an error")
            try check(shelfMessages.isEmpty, "starting the drop emits no temporary shelf message")
            let direct = try await presentedAttempt(service)
            try check(shelfMessages.isEmpty, "staging and presenting the system picker stay silent")
            service.willShare?(direct)
            try check(shelfMessages.isEmpty, "system handoff stays silent")
            try check(service.finish?(direct, outcome) == true && model.checkedDropOutcome == outcome,
                      "drop persists the actual \(outcome) outcome")
            if outcome == .failed {
                try check(shelfMessages.count == 1 && shelfMessages[0].contains("다시 드롭"), "drop failure remains actionable")
                shelfMessages.removeAll()
            } else {
                try check(shelfMessages.isEmpty, "normal \(outcome) drop creates no shelf hold")
            }

            service.presented = nil
            model.share(from: nil)
            let tray = try await presentedAttempt(service)
            service.willShare?(tray)
            try check(model.trayShareStatus == nil, "the tray stays quiet while the system picker owns the flow")
            try check(service.finish?(tray, outcome) == true && model.session?.lastOutcome == outcome,
                      "tray persists the actual \(outcome) outcome")
            try check((model.trayShareStatus != nil) == (outcome == .failed), "only tray failures have a status message")
            try check(shelfMessages.isEmpty, "tray completion does not open the feedback shelf")
        }

        service.serviceAvailable = false
        try check(model.shareDroppedFiles([original], from: nil) == nil, "local preparation is asynchronous")
        for _ in 0..<200 where shelfMessages.isEmpty { try await Task.sleep(for: .milliseconds(10)) }
        try check(shelfMessages == ["현재 이 파일에 AirDrop을 사용할 수 없습니다."], "preparation errors still reach the shelf")
        print("Both share entry points recorded all five outcomes without routine shelf or menu presentation")
    }

    private static func checkRecovery(original: URL, at directory: URL) throws {
        let dropDirectory = directory.appendingPathComponent("drop")
        do {
            let existing = try SessionStore(directory: dropDirectory)
            let drop = try existing.beginDrop([original])
            let dropBatch = try existing.vault.stage(drop)
            try check(existing.markPresenting(dropBatch), "interrupted drop fixture reaches the system picker")
        }
        let model = HostSessionModel(checkDirectory: dropDirectory)
        var messages = [String]()
        model.onDropFeedback = { messages.append($0) }
        try check(model.checkedDropOutcome == .unknown && !model.isSharing && model.canPurgePreviousStages,
                  "startup records interrupted share truth and offers cleanup")
        try check(messages.isEmpty && model.trayShareStatus == nil && model.feedback == nil,
                  "hydrating the interrupted result and installing the shelf callback stay silent")

        let trayDirectory = directory.appendingPathComponent("tray")
        do {
            let existing = try SessionStore(directory: trayDirectory)
            try existing.add([original])
            let share = try require(existing.beginShare())
            try check(existing.markPresenting(existing.vault.stage(share)), "interrupted tray fixture reaches the system picker")
        }
        let tray = HostSessionModel(checkDirectory: trayDirectory)
        try check(tray.session?.phase == .outcomeUnknown && tray.session?.lastOutcome == .unknown && tray.canShare,
                  "startup retains an interrupted tray outcome and its files")
        try check(tray.trayShareStatus == nil && tray.feedback == nil, "an interrupted tray result remains unannounced")
        print("Startup recovery preserved unknown result and temporary-file cleanup without a notification")
    }

    private struct CheckFailure: Error { let reason: String }

    private static func check(_ test: @autoclosure () throws -> Bool, _ reason: String) throws {
        guard try test() else { throw CheckFailure(reason: reason) }
    }
    private static func require<T>(_ value: T?) throws -> T {
        guard let value else { throw CheckFailure(reason: "Expected fixture value is absent") }
        return value
    }
    private static func presentedAttempt(_ service: SystemAirDrop) async throws -> UUID {
        for _ in 0..<200 where service.presented == nil { try await Task.sleep(for: .milliseconds(10)) }
        return try require(service.presented)
    }
}
