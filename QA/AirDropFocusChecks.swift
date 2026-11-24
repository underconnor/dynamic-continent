// Run through QA/check-airdrop-focus.sh to exercise the production methods.
import Foundation

@MainActor
final class ProcessFixture {
    let processIdentifier: Int
    var isTerminated = false
    private(set) var activations = 0
    init(_ id: Int) { processIdentifier = id }
    func activate() { activations += 1 }
}

@MainActor
class WindowFixture {
    let title: String
    var isVisible = true
    var canBecomeKey = true
    init(_ title: String) { self.title = title }
}

@MainActor
final class NotchPanel: WindowFixture {}

@MainActor
final class AppFixture: NSObject {
    var activateHandler: (() -> Void)?
    var isActive = false
    var windows: [WindowFixture] = []
    var keyWindow: WindowFixture?
    func activate() { activateHandler?() }
}

@MainActor
final class AirDropFocusFixture {
    static let current = ProcessFixture(1)
    static let resigned = Notification.Name("SyntheticHostResignedActive")
    let previous = ProcessFixture(2)
    let other = ProcessFixture(3)
    let appFixture = AppFixture()
    var isSharing = false
    var frontmost: ProcessFixture?
    private var airDropFocus: (id: UUID, previous: ProcessFixture, resignation: any NSObjectProtocol)?
    private var airDropFocusTask: Task<Void, Never>?

    enum Outcome { case serviceEnded, cancelled, failed, unknown }

    init() {
        frontmost = previous
        appFixture.activateHandler = { [weak self] in
            self?.frontmost = Self.current
            self?.appFixture.isActive = true
        }
    }

    func begin(_ id: UUID, anchored: Bool = false) {
        // @PREPARE_FOCUS@
        struct Batch { let attemptID: UUID }
        let batch = Batch(attemptID: id)
        let sourceWindow: WindowFixture? = anchored ? WindowFixture("Share source") : nil
        // @PRESENT_FOCUS@
    }

    func finish(_ id: UUID, _ outcome: Outcome, accepted: Bool = true) {
        // @FINISH_FOCUS@
    }

    func leaveAndReenter() {
        appFixture.isActive = false
        NotificationCenter.default.post(name: Self.resigned, object: appFixture)
        appFixture.isActive = true
        frontmost = Self.current
    }

    // @FOCUS_METHODS@

}

@main
@MainActor
enum FocusCheck {
    static func main() async {
        let model = AirDropFocusFixture()
        let id = UUID()
        let picker = WindowFixture("AirDrop")
        model.begin(id)
        model.appFixture.windows = [picker, NotchPanel("Passive feedback")]
        model.appFixture.keyWindow = picker
        model.finish(id, .serviceEnded)
        await wait()
        check(model.previous.activations == 0, "serviceEnded waits for the actual picker to dismiss")
        picker.isVisible = false
        await wait()
        model.finish(id, .serviceEnded)
        await wait()
        check(model.previous.activations == 1, "Cancel's serviceEnded returns focus once after the picker closes, even with passive feedback")

        let switcher = AirDropFocusFixture()
        let switched = UUID()
        switcher.begin(switched)
        switcher.leaveAndReenter()
        switcher.finish(switched, .cancelled)
        await wait()
        check(switcher.previous.activations == 0, "leaving the host invalidates return focus, even after re-entering")

        let editor = AirDropFocusFixture()
        let edited = UUID()
        editor.begin(edited)
        editor.appFixture.windows = [WindowFixture("Settings")]
        editor.finish(edited, .failed)
        await wait()
        check(editor.previous.activations == 0, "focus is never taken from another interactive host window")

        let keyboard = AirDropFocusFixture()
        let keyed = UUID()
        keyboard.begin(keyed)
        keyboard.appFixture.keyWindow = NotchPanel("Manual shelf")
        keyboard.finish(keyed, .cancelled)
        await wait()
        check(keyboard.previous.activations == 0, "application-owned keyboard shelf vetoes restoration")

        let retry = AirDropFocusFixture()
        let old = UUID()
        retry.begin(old)
        retry.finish(old, .cancelled)
        let new = UUID()
        retry.frontmost = retry.other
        retry.begin(new)
        retry.finish(old, .serviceEnded)
        await wait()
        check(retry.previous.activations == 0 && retry.other.activations == 0, "a pending old completion cannot take over a newer attempt")
        retry.finish(new, .serviceEnded)
        await wait()
        check(retry.other.activations == 1, "new attempt returns to its own recorded foreground application")

        let timeout = AirDropFocusFixture()
        let stale = UUID()
        timeout.begin(stale)
        timeout.finish(stale, .unknown)
        timeout.finish(stale, .serviceEnded)
        await wait()
        check(timeout.previous.activations == 0, "timeout gives up focus ownership before a late service result")

        let anchored = AirDropFocusFixture()
        let share = UUID()
        anchored.begin(share, anchored: true)
        anchored.finish(share, .serviceEnded)
        await wait()
        check(!anchored.appFixture.isActive && anchored.previous.activations == 0,
              "an anchored share never acquires foreground ownership")

        let rejected = AirDropFocusFixture()
        let uncommitted = UUID()
        rejected.begin(uncommitted)
        rejected.finish(uncommitted, .serviceEnded, accepted: false)
        await wait()
        check(rejected.previous.activations == 0, "a rejected terminal result cannot move focus")
        rejected.isSharing = true
        rejected.finish(uncommitted, .serviceEnded)
        await wait()
        check(rejected.previous.activations == 0, "focus never returns while another share is active")
    }

    private static func wait() async { try? await Task.sleep(for: .milliseconds(170)) }

    private static func check(_ condition: @autoclosure () -> Bool, _ description: String) {
        precondition(condition(), description)
        print("PASS " + description)
    }
}
