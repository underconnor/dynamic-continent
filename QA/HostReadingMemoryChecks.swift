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
final class FixtureHostingController {
    let rootView: Any
    let view = FixtureHostedView()

    init<Content: View>(rootView: Content) { self.rootView = rootView }
}

@MainActor
final class FixturePopover {
    enum Behavior { case transient, applicationDefined }
    var behavior = Behavior.transient
    weak var delegate: CheckedHost?
    var contentViewController: FixtureHostingController?
    var contentSize = CGSize.zero

    var prompter: FixturePrompter? { contentViewController?.rootView as? FixturePrompter }

    func close() { delegate?.popoverDidClose(Notification(name: NSPopover.didCloseNotification, object: self)) }
    func performClose(_ sender: Any?) { close() }
    func show(relativeTo rect: CGRect, of window: FixtureStatusButton, preferredEdge: NSRectEdge) {
        fatalError("Fixture must use the notch path without displaying a window")
    }
}

struct FixtureStatusButton { var bounds = CGRect.zero }
struct FixtureStatusItem { var button: FixtureStatusButton? }

@MainActor
final class FixtureNotch {
    let isDashboardVisible = false
    var applicationBeforeKeyboardShelf: FixtureApplication?
    var isKeyboardSession = false
    var isNativeToolActive = false
    private(set) var readingTransitions: [Bool] = []

    func setPrompterReading(_ reading: Bool, for popover: FixturePopover) {
        readingTransitions.append(reading)
    }
    func showPopover(_ popover: FixturePopover, closeToCamera: Bool) -> Bool {
        precondition(closeToCamera)
        return true
    }
}

struct FixturePrompter: View {
    let readingChanged: (Bool) -> Void
    let close: () -> Void
    var body: some View { EmptyView() }
}

@main
@MainActor
struct HostReadingMemoryChecks {
    static func main() async throws {
        let finder = FixtureApplication("Finder stand-in", pid: -1)
        let next = FixtureApplication("new external app", pid: -2)
        let discarded = FixtureApplication("terminated app", pid: -3)
        let ignored = FixtureApplication("ignored notification", pid: -4)
        discarded.isTerminated = true
        FixtureWorkspace.frontmost = FixtureApplication.current
        let host = CheckedHost()
        host.notch.applicationBeforeKeyboardShelf = finder
        host.openPrompter()
        let first = try require(host.popover)
        let firstPrompter = try require(first.prompter)
        check(host.remembered === finder, "opening from the keyboard shelf retains the original app")
        firstPrompter.readingChanged(true)
        check(host.observing && first.behavior == .applicationDefined && FixtureWorkspace.activations.last == finder.name,
              "initial Read starts observing and restores the original app")

        FixtureWorkspace.postActivation(next, changesForeground: true)
        await drain()
        check(host.remembered === next, "a real Combine delivery remembers the app activated while reading")
        for bad in [FixtureApplication.current, discarded, nil] {
            FixtureWorkspace.postActivation(bad)
        }
        await drain()
        check(host.remembered === next, "self, terminated app and missing identity do not replace the remembered app")

        firstPrompter.readingChanged(false)
        check(!host.observing && first.behavior == .transient && FixtureWorkspace.activations.last == "host",
              "Edit stops observing and restores the editor")
        FixtureWorkspace.postActivation(ignored)
        await drain()
        check(host.remembered === next, "notification while editing is ignored")
        firstPrompter.readingChanged(true)
        check(host.observing && FixtureWorkspace.activations.last == next.name,
              "Read after Edit returns to the latest external app, not the original")

        host.openPrompter()
        let second = try require(host.popover)
        let secondPrompter = try require(second.prompter)
        check(second !== first && first.contentViewController == nil && !host.observing,
              "replacement retires the first popover and its observation")
        let transitionCount = host.notch.readingTransitions.count
        let activationCount = FixtureWorkspace.activations.count
        firstPrompter.readingChanged(false)
        firstPrompter.readingChanged(true)
        host.popoverDidClose(Notification(name: NSPopover.didCloseNotification, object: first))
        check(host.popover === second && host.notch.readingTransitions.count == transitionCount
              && FixtureWorkspace.activations.count == activationCount && !host.observing,
              "stale Read, Edit and Close callbacks do not change the active popover")

        host.subscribeForFixture(first)
        FixtureWorkspace.postActivation(ignored)
        await drain()
        check(host.remembered === next, "an event delivered to a subscription for a stale popover is ignored")
        secondPrompter.readingChanged(true)
        check(host.observing, "current popover can start a fresh observer")
        second.close()
        check(!host.observing && host.popover == nil && host.remembered == nil && second.contentViewController == nil,
              "Close immediately cancels observation and clears popover state")
        FixtureWorkspace.postActivation(ignored)
        await drain()
        check(!host.observing && host.remembered == nil, "activation after Close cannot restore retired state")

        FixtureWorkspace.frontmost = finder
        host.openPrompter()
        let closeDuringNativeTool = try require(host.popover)
        let beforeNativeClose = FixtureWorkspace.activations.count
        host.notch.isNativeToolActive = true
        closeDuringNativeTool.close()
        await drain()
        check(host.popover == nil && FixtureWorkspace.activations.count == beforeNativeClose,
              "closing a popover to open a native tool does not restore the prior app")

        host.notch.isNativeToolActive = false
        FixtureWorkspace.frontmost = finder
        host.openPrompter()
        let queuedClose = try require(host.popover)
        let beforeQueuedClose = FixtureWorkspace.activations.count
        queuedClose.close()
        host.notch.isNativeToolActive = true
        await drain()
        check(FixtureWorkspace.activations.count == beforeQueuedClose,
              "a queued popover close cannot displace a native tool that opened afterward")

        host.notch.isNativeToolActive = false
        FixtureWorkspace.frontmost = finder
        host.openPrompter()
        let ordinaryClose = try require(host.popover)
        ordinaryClose.close()
        await drain()
        check(FixtureWorkspace.frontmost === finder, "closing a normal popover still restores the prior app")
        print("PASS: no real application activation, workspace access, display, unlock or login")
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

    private static func require<T>(_ value: T?) throws -> T {
        guard let value else { throw CocoaError(.fileNoSuchFile) }
        return value
    }
}
