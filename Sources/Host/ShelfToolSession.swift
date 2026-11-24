import AppKit
import Combine

/// Keeps the reading app for one detail. A callback from a dismissed view cannot change focus.
@MainActor
final class ShelfToolSession {
    weak var view: NSView?
    private weak var shelf: NotchDropController?
    private var previousApplication: NSRunningApplication?
    private let panelWidth: CGFloat
    private var applicationObservation: AnyCancellable?

    init(shelf: NotchDropController, previousApplication: NSRunningApplication?, panelWidth: CGFloat) {
        self.panelWidth = panelWidth
        self.shelf = shelf
        self.previousApplication = previousApplication
    }

    var isCurrent: Bool {
        guard let view, let shelf else { return false }
        return shelf.isCurrentInlineDetail(view)
    }

    func setReading(_ reading: Bool) {
        guard isCurrent, let view, let shelf else { return }
        if !reading { remember(NSWorkspace.shared.frontmostApplication) }
        shelf.setInlineReading(reading, for: view)
        if reading {
            applicationObservation = NSWorkspace.shared.notificationCenter
                .publisher(for: NSWorkspace.didActivateApplicationNotification)
                .receive(on: RunLoop.main)
                .sink { [weak self] event in
                    guard let self, isCurrent else { return }
                    remember(event.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication)
                }
            if let previousApplication, !previousApplication.isTerminated { previousApplication.activate() }
        } else {
            applicationObservation = nil
            NSApp.activate()
            view.window?.makeKey()
        }
    }

    func resize(toContentHeight height: CGFloat) {
        resize(toPanelSize: NSSize(width: panelWidth, height: height + 54))
    }

    func resize(toPanelSize size: NSSize) {
        guard isCurrent, let view else { return }
        shelf?.resizeInlineDetail(view, to: size)
    }

    func holdForPermission(_ held: Bool) {
        guard isCurrent, let view else { return }
        shelf?.setInlineInteractionHeld(held, for: view)
    }

    func end() {
        applicationObservation = nil
        previousApplication = nil
        view = nil
    }

    private func remember(_ app: NSRunningApplication?) {
        guard let app, app.processIdentifier != NSRunningApplication.current.processIdentifier, !app.isTerminated else { return }
        previousApplication = app
    }
}
