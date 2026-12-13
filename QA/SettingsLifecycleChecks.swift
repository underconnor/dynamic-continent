// Compiled into the isolated DynamicContinentApp.swift by check-settings-lifecycle.py.
extension HostAppDelegate {
    fileprivate static func runSettingsLifecycleChecks() {
        let isCompanion = CommandLine.arguments.last == "--focus-companion"
        let id = "kr.flyjung.DynamicContinent.QA.SettingsFocus" + (isCompanion ? ".Companion" : "")
        precondition(Bundle.main.bundleIdentifier == id && NSHomeDirectory().contains("/Containers/\(id)/"))
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        if isCompanion {
            let cover = focusFixtureWindow()
            cover.orderBack(nil)
            withExtendedLifetime(cover) { app.run() }
            return
        }
        let defaults = UserDefaults.standard
        defaults.removePersistentDomain(forName: id)
        defaults.set(false, forKey: NotchShelfPreferences.openingHapticsKey)
        let host = HostAppDelegate()
        let bridge = FixtureLifecycleDelegate(host: host)
        app.delegate = bridge
        Task { @MainActor in
            let result = await host.checkSettingsLifecycle(companionID: id + ".Companion")
            defaults.removePersistentDomain(forName: id)
            print("\(result ? "PASS" : "FAIL") Settings focus suite")
            exit(result ? EXIT_SUCCESS : EXIT_FAILURE)
        }
        withExtendedLifetime(bridge) { app.run() }
    }

    private func checkSettingsLifecycle(companionID: String) async -> Bool {
        var failures = 0
        let exerciseLoginItems = CommandLine.arguments.contains("--login-items")
        guard await focusFixtureWait({ NSRunningApplication.runningApplications(withBundleIdentifier: companionID).first?.isFinishedLaunching == true }),
              let companion = NSRunningApplication.runningApplications(withBundleIdentifier: companionID).first else {
            print("FAIL focus companion never launched")
            return false
        }
        let otherWindow = focusFixtureWindow()
        defer { otherWindow.orderOut(nil) }

        func takeFocus() async {
            NSApp.yieldActivation(to: companion)
            _ = try? await NSWorkspace.shared.openApplication(at: companion.bundleURL!, configuration: .init())
            let focusLost = await focusFixtureWait { companion.isActive && !NSApp.isActive }
            precondition(focusLost, "The prompt fixture must take activation")
        }

        for placement in [ShelfHoverPlacement.notch, .manual] {
            UserDefaults.standard.set(placement.rawValue, forKey: ShelfHoverPlacement.defaultsKey)
            for (prompt, pane) in [("Calendar", HostSettingsPane.connections), ("Reminders", .connections),
                                   ("Location", .dashboard), ("Camera", .connections), ("Accessibility", .advanced),
                                   ("Open", .usage), ("Save", .about), ("Login Items", .usage)] {
                notch.dismissForSettings()
                settingsSelection.pane = pane
                otherWindow.makeKeyAndOrderFront(nil)
                showSettings()
                let settings = settingsWindow!
                var initiallyFocused = false
                for _ in 0..<4 {
                    if !NSApp.isActive {
                        NSApp.activate(ignoringOtherApps: true)
                        _ = try? await NSWorkspace.shared.openApplication(at: Bundle.main.bundleURL, configuration: .init())
                    }
                    settings.makeKeyAndOrderFront(nil)
                    initiallyFocused = await focusFixtureWait(timeout: .milliseconds(750)) { NSApp.isActive && settings.isKeyWindow }
                    if initiallyFocused { break }
                }
                guard initiallyFocused else {
                    print("FAIL fixture setup: active=\(NSApp.isActive), key=\(settings.isKeyWindow), visible=\(settings.isVisible)")
                    return false
                }

                if prompt == "Calendar" || prompt == "Reminders" {
                    let kind: AgendaKind = prompt == "Calendar" ? .calendar : .reminders
                    fixtureAgenda.permissions[kind] = .undetermined
                    fixtureAgenda.onPrompt = takeFocus
                    await agenda.enableFromSettings(kind)
                    precondition(agenda.access(for: kind) == .connected)
                } else if prompt == "Location" {
                    fixtureLocation.authorization = .notDetermined
                    fixtureLocation.onPrompt = takeFocus
                    weather.useCurrentLocation()
                    let completed = await focusFixtureWait { fixtureLocation.authorization == .authorizedAlways }
                    precondition(completed && weather.usesCurrentLocation)
                } else if prompt == "Open" || prompt == "Save" {
                    let panel: NSSavePanel = prompt == "Open" ? NSOpenPanel() : NSSavePanel()
                    panel.directoryURL = URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
                    panel.nameFieldStringValue = "Settings focus fixture"
                    let restore = beginSettingsReturn()
                    var cancelled = false
                    panel.beginSheetModal(for: settings) { result in
                        cancelled = result == .cancel
                        restore?()
                    }
                    let shown = await focusFixtureWait { settings.attachedSheet != nil }
                    precondition(shown, "The native panel must attach to Settings")
                    await takeFocus()
                    panel.cancel(nil)
                    let finished = await focusFixtureWait { cancelled }
                    precondition(finished, "The native panel must complete cancellation")
                } else {
                    let external = prompt == "Login Items" || prompt == "Accessibility"
                    let realLoginItems = prompt == "Login Items" && exerciseLoginItems
                    let restore = external ? nil : beginSettingsReturn()
                    if realLoginItems {
                        beginSettingsHandoff()
                        BundledUsageService.shared.showLoginItems()
                    } else {
                        if external { beginSettingsHandoff(to: companionID) }
                        await takeFocus()
                    }
                    if external {
                        let handoffObserved = await focusFixtureWait { settingsHandoff != nil }
                        precondition(handoffObserved, "The selected destination must be observed")
                        otherWindow.makeKeyAndOrderFront(nil)
                        // Model the user re-entering Dynamic Continent while its other window is in front.
                        _ = try? await NSWorkspace.shared.openApplication(at: Bundle.main.bundleURL, configuration: .init())
                    } else {
                        restore?()
                    }
                }

                func isRestored() -> Bool {
                    NSApp.isActive && NSApp.keyWindow === settings && settings.isVisible
                        && settings.occlusionState.contains(.visible)
                        && NSScreen.screens.contains { $0.visibleFrame.contains(settings.frame) }
                        && NSApp.orderedWindows.first(where: { $0.isVisible }) === settings
                }
                let focusRestored = await focusFixtureWait(timeout: .seconds(1), isRestored)
                let preserved = focusRestored && settingsWindow === settings && settingsSelection.pane == pane && !notch.isShelfVisible
                let front = NSApp.orderedWindows.first(where: { $0.isVisible }) === settings
                let route = (prompt == "Login Items" && exerciseLoginItems) ? "Login Items (System Settings)" : prompt
                print("\(preserved ? "PASS" : "FAIL") \(placement.rawValue) \(route): active=\(NSApp.isActive), key=\(settings.isKeyWindow), visible=\(settings.isVisible), onscreen=\(settings.occlusionState.contains(.visible)), front=\(front)")
                if !preserved { failures += 1 }
            }
        }
        showSettings()
        await takeFocus()
        try? await Task.sleep(for: .milliseconds(250))
        let didNotSteal = companion.isActive && !NSApp.isActive
        print("\(didNotSteal ? "PASS" : "FAIL") unrelated deactivation leaves the other process active")
        if !didNotSteal { failures += 1 }

        _ = try? await NSWorkspace.shared.openApplication(at: Bundle.main.bundleURL, configuration: .init())
        showSettings()
        let settingsReady = await focusFixtureWait { NSApp.isActive && settingsWindow?.isKeyWindow == true }
        precondition(settingsReady)
        let restore = beginSettingsReturn()
        precondition(restore != nil)
        notch.openToolsForUsageWiringCheck()
        restore?()
        try? await Task.sleep(for: .milliseconds(150))
        let keptShelf = notch.isShelfVisible && notch.usageWiringWindow.isVisible
        print("\(keptShelf ? "PASS" : "FAIL") a completion leaves the subsequently opened shelf visible")
        if !keptShelf { failures += 1 }
        notch.dismissForSettings()

        if exerciseLoginItems {
            showSettings()
            beginSettingsHandoff()
            BundledUsageService.shared.showLoginItems()
            let armed = await focusFixtureWait { settingsHandoff != nil }
            precondition(armed)
            await takeFocus()
            let cleared = await focusFixtureWait { settingsHandoff == nil }
            print("\(cleared ? "PASS" : "FAIL") visiting another app cancels the Login Items return")
            if !cleared { failures += 1 }
        }
        settingsWindow?.orderOut(nil)
        return failures == 0
    }
}

@MainActor
private func focusFixtureWindow() -> NSWindow {
    let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 750, height: 540),
                          styleMask: [.titled, .closable], backing: .buffered, defer: false)
    window.title = "Settings focus fixture"
    window.center()
    window.isReleasedWhenClosed = false
    return window
}

@MainActor
private func focusFixtureWait(timeout: Duration = .seconds(3), _ condition: () -> Bool) async -> Bool {
    let deadline = ContinuousClock.now + timeout
    while !condition() {
        if ContinuousClock.now >= deadline { return false }
        try? await Task.sleep(for: .milliseconds(20))
    }
    return true
}

@MainActor
private final class FixtureLifecycleDelegate: NSObject, NSApplicationDelegate {
    let host: HostAppDelegate

    init(host: HostAppDelegate) { self.host = host }

    func applicationDidBecomeActive(_ notification: Notification) { host.applicationDidBecomeActive(notification) }
}

@MainActor
private final class FixtureAgenda: ShelfAgendaSource {
    var permissions: [AgendaKind: ShelfAgendaPermission] = [:]
    var onPrompt: (() async -> Void)?

    func permission(for kind: AgendaKind) -> ShelfAgendaPermission { permissions[kind, default: .undetermined] }
    func requestFullAccess(for kind: AgendaKind) async throws -> Bool {
        await onPrompt?()
        onPrompt = nil
        permissions[kind] = .granted
        return true
    }
    func events(in interval: DateInterval) async throws -> [ShelfAgendaEvent] { [] }
    func incompleteReminders(calendar: Calendar) async throws -> [ShelfAgendaReminder] { [] }
    func completeReminder(_ id: String) throws { preconditionFailure("Unexpected write") }
}

@MainActor
private final class FixtureLocation: ShelfWeatherLocating {
    var authorization: CLAuthorizationStatus = .notDetermined
    var authorizationChanged: (() -> Void)?
    var onPrompt: (() async -> Void)?

    func requestAuthorization() {
        Task {
            await onPrompt?()
            onPrompt = nil
            authorization = .authorizedAlways
            authorizationChanged?()
        }
    }
    func requestLocation(_ completion: @escaping (ShelfWeatherCoordinates?) -> Void) { completion(nil) }
    func cancelLocation() {}
}
