import AppKit

enum ShelfScreenCapture {
    static let screenshotApp = URL(fileURLWithPath: "/System/Applications/Utilities/Screenshot.app", isDirectory: true)

    @MainActor
    static func present() async throws {
        let workspace = NSWorkspace.shared
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = false
        configuration.addsToRecentItems = false
        configuration.promptsUserIfNeeded = false
        // Screenshot owns the toolbar, recording, Stop control and destination.
        try await withCheckedThrowingContinuation { (completion: CheckedContinuation<Void, Error>) in
            workspace.openApplication(at: Self.screenshotApp, configuration: configuration) { _, error in
                if let error { completion.resume(throwing: error) }
                else { completion.resume() }
            }
        }
        await Self.waitForToolbarDismissal()
    }

    private static func waitForToolbarDismissal() async {
        // The Screenshot launcher exits before the system toolbar appears.
        // It can also dismiss immediately if the user presses Esc.
        let clock = ContinuousClock()
        let launchDeadline = clock.now.advanced(by: .seconds(2))
        while clock.now < launchDeadline, !toolbarIsVisible {
            guard (try? await clock.sleep(for: .milliseconds(80))) != nil else { return }
        }
        while toolbarIsVisible {
            guard (try? await clock.sleep(for: .milliseconds(160))) != nil else { return }
        }
    }

    private static var toolbarIsVisible: Bool {
        guard let windows = CGWindowListCopyWindowInfo(.optionOnScreenOnly, kCGNullWindowID)
                as? [[String: Any]] else { return false }
        let overlayLevel = Int(CGWindowLevelForKey(.screenSaverWindow))
        return windows.contains { window in
            window[kCGWindowOwnerName as String] as? String == "Screenshot"
                && (window[kCGWindowLayer as String] as? Int ?? 0) >= overlayLevel
        }
    }
}
