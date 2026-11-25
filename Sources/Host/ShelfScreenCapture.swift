import AppKit

enum ShelfScreenCapture {
    case screenshot
    case recording

    private enum PresentationError: Error { case unexpectedExit }

    static let screenshotApp = URL(fileURLWithPath: "/System/Applications/Utilities/Screenshot.app", isDirectory: true)

    static func screenshotProcess() -> Process {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
        // Selection allows Space to switch to a window and Esc to cancel.
        // -p uses the system's configured destination and capture preferences.
        process.arguments = ["-i", "-p", "-J", "selection"]
        process.standardError = FileHandle.nullDevice
        return process
    }

    func usesSelectionShortcut(hasScreenAccess: Bool) -> Bool {
        self == .screenshot && hasScreenAccess
    }

    /// Return whether the shelf can reopen immediately. A toolbar action may start a recording.
    @MainActor
    func present() async throws -> Bool {
        if usesSelectionShortcut(hasScreenAccess: CGPreflightScreenCaptureAccess()) {
            let process = Self.screenshotProcess()
            try await withCheckedThrowingContinuation { (completion: CheckedContinuation<Void, Error>) in
                process.terminationHandler = { terminated in
                    if terminated.terminationReason == .exit, terminated.terminationStatus == 0 {
                        completion.resume()
                    } else {
                        completion.resume(throwing: PresentationError.unexpectedExit)
                    }
                }
                do { try process.run() }
                catch { completion.resume(throwing: error) }
            }
            return true
        }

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
        return false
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
