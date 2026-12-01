// Compiled into the isolated copy of DynamicContinentApp.swift by check-host-usage-wiring.py.
extension HostAppDelegate {
    fileprivate static func runUsageWiringChecks() {
        let id = "kr.flyjung.DynamicContinent.QA.HostUsageWiring"
        precondition(Bundle.main.bundleIdentifier == id && NSHomeDirectory().contains("/Containers/\(id)/"))
        let app = NSApplication.shared
        app.setActivationPolicy(.prohibited)
        let defaults = UserDefaults.standard
        defaults.removePersistentDomain(forName: id)
        for key in ["codexUsageLiveEnabled", "claudeQuotaEnabled", "antigravityQuotaEnabled",
                    "distributionShareStatistics", "distributionAutomaticChecks",
                    "notchDropEnabled", "nativeActivityEnabled", NotchShelfPreferences.openingHapticsKey] {
            defaults.set(false, forKey: key)
        }
        defaults.set(DCLanguage.english.rawValue, forKey: DCLanguage.defaultsKey)
        defaults.set(ShelfHoverPlacement.manual.rawValue, forKey: ShelfHoverPlacement.defaultsKey)
        defaults.set(true, forKey: HostSettingsView.codexVisibilityKey)
        defaults.set("aiUsage", forKey: NotchShelfPreferences.toolsKey)
        let host = HostAppDelegate()
        Task { @MainActor in
            await host.checkUsageWiring()
            defaults.removePersistentDomain(forName: id)
            exit(EXIT_SUCCESS)
        }
        app.run()
    }

    private func checkUsageWiring() async {
        notch.openToolsForUsageWiringCheck()
        let shelf = notch.usageWiringWindow
        precondition(shelf.isVisible && NSScreen.screens.allSatisfy { !$0.frame.intersects(shelf.frame) })
        let root = shelf.contentView!
        let finder = DCText("도구 찾기")
        precondition(makeShelfState().showsToolFinder && wiringButton(finder, in: root) != nil)

        settingsSelection.pane = .tools
        showSettings()
        let settings = settingsWindow!
        precondition(NSScreen.screens.allSatisfy { !$0.frame.intersects(settings.frame) },
                     "Settings moved onto a display: \(settings.frame)")
        await waitForWiring("Tools settings renders a toggle with its default on") {
            settings.contentView?.layoutSubtreeIfNeeded()
            settings.contentView?.displayIfNeeded()
            return UsageWiringToggleStyle.binding?.wrappedValue == true
        }
        for enabled in [false, true] {
            UsageWiringToggleStyle.binding!.wrappedValue = enabled
            await waitForWiring("Finder toggle changes host state and the visible shelf to \(enabled)") {
                UserDefaults.standard.object(forKey: NotchShelfPreferences.showsToolFinderKey) as? Bool == enabled &&
                    self.makeShelfState().showsToolFinder == enabled &&
                    (self.wiringButton(finder, in: root) != nil) == enabled
            }
        }
        settings.orderOut(nil)

        let usage = DCText("%@ 열기", NotchShelfTool.aiUsage.title)
        let details = DCText("AI 사용량 상세 보기")
        let back = DCText("뒤로")
        wiringButton(usage, in: root)!.performClick(nil)
        await waitForWiring("host opens the summary from the usage tile") {
            self.notch.visibleInlineUsageProviders == [.codex] && self.wiringButton(details, in: root) != nil
        }
        wiringButton(details, in: root)!.performClick(nil)
        await waitForWiring("host presents Details over the usage summary") {
            self.notch.isInlineDetailVisible && self.notch.visibleInlineUsageProviders == nil
        }
        wiringButton(back, in: root)!.performClick(nil)
        await waitForWiring("host Back from Details restores the same usage summary") {
            self.notch.visibleInlineUsageProviders == [.codex] && self.wiringButton(details, in: root) != nil
        }
        wiringButton(back, in: root)!.performClick(nil)
        await waitForWiring("host Back from the summary restores Tools") {
            !self.notch.isInlineDetailVisible && self.wiringButton(usage, in: root) != nil
        }
        notch.dismissForSettings()
    }

    private func wiringButton(_ label: String, in view: NSView) -> NSButton? {
        guard !view.isHiddenOrHasHiddenAncestor else { return nil }
        if let button = view as? NSButton, button.accessibilityLabel() == label { return button }
        return view.subviews.lazy.compactMap { self.wiringButton(label, in: $0) }.first
    }

    private func waitForWiring(_ message: String, until condition: () -> Bool) async {
        for _ in 0..<100 {
            if condition() {
                print("PASS \(message)")
                return
            }
            try? await Task.sleep(for: .milliseconds(20))
        }
        preconditionFailure(message)
    }
}

private final class OffscreenSettingsWindow: NSWindow {
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }
}

@MainActor
private struct UsageWiringToggleStyle: ToggleStyle {
    static var binding: Binding<Bool>?

    func makeBody(configuration: Configuration) -> some View {
        configuration.label.onAppear { Self.binding = configuration.$isOn }
    }
}
