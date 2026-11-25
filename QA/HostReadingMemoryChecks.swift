// Run with python3 QA/check-host-reading-memory.py.
import AppKit
import Combine
import SwiftUI

@MainActor
final class FixtureApplication {
    static let current = FixtureApplication("host", pid: ProcessInfo.processInfo.processIdentifier)
    let name: String
    let processIdentifier: Int32
    var isTerminated = false

    init(_ name: String, pid: Int32) {
        self.name = name
        processIdentifier = pid
    }

    func activate() {
        FixtureWorkspace.activations.append(name)
        FixtureWorkspace.frontmost = self
    }
}

@MainActor
enum FixtureWorkspace {
    static let notifications = NotificationCenter()
    static var frontmost: FixtureApplication?
    static var activations: [String] = []
    static var keyWindow: FixtureWindow?
    static var hostIsActive: Bool { frontmost === FixtureApplication.current }

    static func activateHost() { FixtureApplication.current.activate() }

    static func postActivation(_ app: FixtureApplication?, changesForeground: Bool = false) {
        if changesForeground { frontmost = app }
        notifications.post(name: NSWorkspace.didActivateApplicationNotification, object: nil,
                           userInfo: app.map { [NSWorkspace.applicationUserInfoKey: $0] })
    }
}

@MainActor
class FixtureWindow { func makeKey() { FixtureWorkspace.keyWindow = self } }
@MainActor
final class FixtureNotchWindow: FixtureWindow {}

@MainActor
final class FixtureHostedView {
    let window: FixtureWindow? = FixtureNotchWindow()
    let fittingSize = CGSize(width: 380, height: 320)
    func layoutSubtreeIfNeeded() {}
}

@MainActor
final class FixtureNotch {
    var current: FixtureHostedView?
    var reading = false
    var held = false
    var keepsWorkVisible = false
    var size = NSSize.zero

    func isCurrentInlineDetail(_ view: FixtureHostedView) -> Bool { current === view }
    func showInlineDetail(_ view: FixtureHostedView, title: String, symbol: String, size: NSSize,
                          focusesInput: Bool, onDismiss: () -> Void, pushes: Bool, keepsSourceHeight: Bool, keepsSourceWidth: Bool) -> Bool {
        current = view
        self.size = size
        return true
    }
    func setInlineReading(_ flag: Bool, for view: FixtureHostedView) { reading = flag }
    func setInlineInteractionHeld(_ flag: Bool, for view: FixtureHostedView) { held = flag }
    func setInlineWorkVisible(_ flag: Bool, for view: FixtureHostedView) { keepsWorkVisible = flag }
    func resizeInlineDetail(_ view: FixtureHostedView, to size: NSSize) { self.size = size }
}

@main @MainActor
enum HostReadingMemoryChecks {
    static func main() async {
        let shelf = FixtureNotch()
        let view = FixtureHostedView()
        let finder = FixtureApplication("Files", pid: 771)
        let editor = FixtureApplication("Editor", pid: 772)
        let terminated = FixtureApplication("Closed", pid: 773)
        terminated.isTerminated = true
        let session = ShelfToolSession(shelf: shelf, previousApplication: finder, panelWidth: 436)
        session.resize(toContentHeight: 156)
        session.resize(toContentHeight: 180)
        session.resize(toPanelSize: .zero)
        check(shelf.size == .zero && !session.isCurrent, "pre-mount resize stays local to its session")
        check(session.present(view, title: "Editor", symbol: "text.alignleft", size: NSSize(width: 436, height: 120)) &&
              shelf.size == NSSize(width: 436, height: 234) && session.isCurrent,
              "the latest valid pre-mount resize supplies the first presentation target")

        session.setReading(true)
        check(shelf.reading && FixtureWorkspace.frontmost === finder, "Read returns to the app used before entering the island")
        FixtureWorkspace.postActivation(editor, changesForeground: true)
        await drain()
        session.setReading(false)
        check(!shelf.reading && FixtureWorkspace.keyWindow === view.window, "Edit returns keyboard focus to the same island")
        session.setReading(true)
        check(FixtureWorkspace.frontmost === editor, "the latest foreground editor is remembered")
        for invalid in [FixtureApplication.current, terminated, nil] { FixtureWorkspace.postActivation(invalid) }
        await drain()
        session.setReading(true)
        check(FixtureWorkspace.frontmost === editor, "system callbacks do not replace a valid reading target with a stale one")
        session.holdForPermission(true)
        session.keepWorkVisible(true)
        session.resize(toContentHeight: 180)
        check(shelf.held && shelf.keepsWorkVisible && shelf.size == NSSize(width: 436, height: 234),
              "current detail can hold and resize its own panel")

        let activations = FixtureWorkspace.activations.count
        shelf.current = FixtureHostedView()
        session.setReading(false)
        session.holdForPermission(false)
        session.keepWorkVisible(false)
        session.resize(toPanelSize: .zero)
        check(FixtureWorkspace.activations.count == activations && shelf.held && shelf.keepsWorkVisible && shelf.size.height == 234,
              "callbacks from replaced views cannot change the current screen or steal keyboard focus")
        session.end()
        FixtureWorkspace.postActivation(finder)
        await drain()
        session.setReading(true)
        check(!session.isCurrent && FixtureWorkspace.activations.count == activations,
              "Back, HUD dismissal and native tool transitions retire the session")
    }

    private static func drain() async {
        await withCheckedContinuation { continuation in
            RunLoop.main.perform { continuation.resume() }
        }
    }

    private static func check(_ condition: @autoclosure () -> Bool, _ label: String) {
        precondition(condition(), label)
        print("PASS: \(label)")
    }

}
