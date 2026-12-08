import AppKit
import Combine
import IslandCore
import Observation
import SwiftUI
import UniformTypeIdentifiers

@main
@MainActor
enum DynamicContinentApp {
    static func main() {
        let app = NSApplication.shared
        UserDefaults.standard.register(defaults: ["notchDropEnabled": true, "nativeActivityEnabled": false])
        let delegate = HostAppDelegate()
        app.delegate = delegate
        withExtendedLifetime(delegate) { app.run() }
    }
}

@MainActor
final class HostAppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate, NSWindowDelegate {
    private let model = HostSessionModel()
    private let usage = CodexUsageStore()
    private let agenda = ShelfAgendaStore()
    private let weather = ShelfWeatherStore()
    private let claude = ClaudeUsageStore()
    private let antigravity = AntigravityUsageStore()
    private let settingsSelection = HostSettingsSelection()
    private var usageObservation: AnyCancellable?
    private var usageRegistrationObservation: AnyCancellable?
    private var usageTick: Timer?
    private var dashboardRefresh: Task<Void, Never>?
    private var settingsWindow: NSWindow?
    private var settingsFocusRequest: UUID?
    private var settingsHandoff: (() -> Void)?
    private var settingsHandoffObservation: AnyCancellable?
    private var choosingWidgetPhoto = false
    private var statusItem: NSStatusItem?
    private let statusMenu = NSMenu()
    private let timerKey = "focusTimerEnd"
    private var focusTimer: Timer?

    private lazy var notch = makeNotch()

    private func makeNotch() -> NotchDropController {
        NotchDropController(
            onDrop: { [weak self] urls, window in
                guard let self else { return DCText("AirDrop을 준비할 수 없습니다.") }
                return model.shareDroppedFiles(urls, from: window)
            },
            onStore: { [weak self] urls in
                guard let self else { return DCText("보관함을 열 수 없습니다.") }
                return model.add(urls)
            },
            shelfState: { [weak self] in self?.makeShelfState() ?? NotchShelfState() },
            onShelfAction: { [weak self] action in self?.perform(action) },
            onShelfPresented: { [weak self] in self?.refreshDisplayedWidgets() },
            shareInProgress: { [weak self] in self?.model.isSharing == true }
        )
    }

    override init() {
        super.init()
        agenda.beginPermissionRequest = { [weak self] in self?.beginSettingsReturn() }
        weather.beginPermissionRequest = { [weak self] in self?.beginSettingsReturn(fromShelf: true) }
        FinderInputBridge.install { [weak self] urls in
            guard let self else { return DCText("보관함을 열 수 없습니다.") }
            let rejection = model.add(urls)
            if rejection == nil { notch.showFeedback(model.feedback ?? DCText("보관함에 담았습니다.")) }
            return rejection
        }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        if Bundle.main.bundleIdentifier == "kr.flyjung.DynamicContinent" {
            AppDistribution.shared.beginSettingsReturn = { [weak self] in self?.beginSettingsReturn() }
            AppDistribution.shared.start()
        }
        NotchShelfPreferences.reconcilePhotoLibrary()
        FinderInputBridge.activate()
        statusMenu.delegate = self
        updateStatusItem()
        NotificationCenter.default.addObserver(self, selector: #selector(updateStatusItem), name: .dcMenuBarVisibilityDidChange, object: nil)
        installApplicationMenu()
        NotificationCenter.default.addObserver(self, selector: #selector(applyLanguage), name: .dcLanguageDidChange, object: nil)
        notch.start()
        observeTrayChanges()
        model.onDropFeedback = { [weak self] message in self?.notch.showFeedback(message) }
        usageObservation = Publishers.MergeMany([usage.objectWillChange, claude.objectWillChange,
                                                 antigravity.objectWillChange, agenda.objectWillChange,
                                                 weather.objectWillChange, BundledUsageService.shared.objectWillChange])
            .receive(on: RunLoop.main)
            .sink { [weak self] in
                guard let self, notch.isShelfVisible else { return }
                notch.refresh()
            }
        usageRegistrationObservation = BundledUsageService.shared.$status.removeDuplicates().dropFirst()
            .filter { $0 == .enabled }
            .sink { [weak self] _ in
                guard let self else { return }
                if usage.isLiveEnabled { usage.refresh() }
                if claude.isEnabled { claude.refresh() }
                if antigravity.isEnabled { antigravity.refresh() }
            }
        let tick = Timer(timeInterval: 60, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, self.notch.isShelfVisible else { return }
                self.refreshDisplayedWidgets()
            }
        }
        tick.tolerance = 8
        RunLoop.main.add(tick, forMode: .common)
        usageTick = tick
        restoreTimer()
        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(restoreTimer),
            name: NSWorkspace.didWakeNotification, object: nil)
        #if NATIVE_ACTIVITY
        NativeSessionActionDispatcher.shared.register { [weak self] url in
            guard let self else { throw NativeSessionActionError.hostUnavailable }
            try performNativeSessionAction(url)
        }
        #endif
    }

    private func observeTrayChanges() {
        withObservationTracking {
            _ = model.session?.files
        } onChange: { [weak self] in
            Task { @MainActor in
                guard let self else { return }
                self.observeTrayChanges()
                if self.notch.isShelfVisible { self.notch.refresh() }
            }
        }
    }

    func applicationDidBecomeActive(_ notification: Notification) {
        let finishHandoff = settingsHandoff
        settingsHandoff = nil
        finishHandoff?()
        BundledUsageService.shared.checkApproval()
        guard weather.usesCurrentLocation else { return }
        let weatherSettingsVisible = settingsSelection.pane == .dashboard
            && settingsWindow?.occlusionState.contains(.visible) == true
        let weatherWidgetVisible = dashboardWidgets.contains(.weather) && (notch.isDashboardVisible || weatherSettingsVisible)
        if weatherWidgetVisible || notch.isCurrentInlineDetail(id: Self.weatherDetailID) {
            weather.refreshIfNeeded()
        }
    }

    @objc private func updateStatusItem() {
        guard UserDefaults.standard.bool(forKey: HostSettingsView.menuBarIconVisibilityKey) else {
            if let statusItem { NSStatusBar.system.removeStatusItem(statusItem) }
            statusItem = nil
            return
        }
        guard statusItem == nil else { return }
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        if let url = Bundle.main.url(forResource: "MenuBarMark", withExtension: "svg"),
           let icon = NSImage(contentsOf: url) {
            icon.size = NSSize(width: 18, height: 18)
            icon.isTemplate = true
            item.button?.image = icon
        } else {
            item.button?.title = "DC"
        }
        item.button?.toolTip = "Dynamic Continent"
        item.button?.setAccessibilityLabel("Dynamic Continent")
        item.menu = statusMenu
        statusItem = item
    }

    @objc private func applyLanguage() {
        let settingsWereKey = settingsWindow?.isKeyWindow == true
        notch.dismissForSettings()
        notch = makeNotch()
        notch.start()
        installApplicationMenu()
        settingsWindow?.title = DCText("Dynamic Continent 설정")
        if settingsWereKey { settingsWindow?.makeKey() }
        model.updateActivityPreference()
    }

    func applicationShouldOpenUntitledFile(_ sender: NSApplication) -> Bool { true }

    func applicationOpenUntitledFile(_ sender: NSApplication) -> Bool {
        let event = NSAppleEventManager.shared().currentAppleEvent
        let launchReason = event?.paramDescriptor(forKeyword: keyAEPropData)?.enumCodeValue
        guard launchReason != keyAELaunchedAsLogInItem, launchReason != keyAELaunchedAsServiceItem else { return true }
        if statusItem == nil {
            if ShelfHoverPlacement.current() == .manual || NSScreen.screens.isEmpty { showSettings() }
            else if event != nil { notch.showShelf() }
        }
        return true
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if let settingsWindow, settingsWindow.isVisible {
            if settingsWindow.attachedSheet == nil && sender.modalWindow == nil { showSettings() }
        } else if NSScreen.screens.isEmpty {
            showSettings()
        } else {
            notch.showShelf()
        }
        return false
    }

    func windowWillClose(_ notification: Notification) {
        guard notification.object as? NSWindow === settingsWindow else { return }
        settingsFocusRequest = nil
        settingsHandoff = nil
        settingsHandoffObservation = nil
    }

    private func beginSettingsReturn(fromShelf: Bool = false) -> (() -> Void)? {
        guard let window = settingsWindow, window.isVisible,
              window.isKeyWindow || (fromShelf && NSApp.isActive) else { return nil }
        let request = UUID()
        settingsFocusRequest = request
        return { [weak self, weak window] in
            // Sheet callbacks can arrive before AppKit detaches the sheet.
            DispatchQueue.main.async { [weak self, weak window] in
                guard let self, settingsFocusRequest == request else { return }
                settingsFocusRequest = nil
                guard let window, window.isVisible, !window.isMiniaturized, window.attachedSheet == nil,
                      NSApp.modalWindow == nil else { return }
                if notch.isShelfVisible { notch.dismissForSettings() }
                if !NSApp.isActive { NSApp.activate(ignoringOtherApps: true) }
                window.makeKeyAndOrderFront(nil)
            }
        }
    }

    private func beginSettingsHandoff(to bundleIdentifier: String = "com.apple.systempreferences") {
        guard let restore = beginSettingsReturn() else { return }
        settingsHandoff = nil
        settingsHandoffObservation = NSWorkspace.shared.notificationCenter
            .publisher(for: NSWorkspace.didActivateApplicationNotification)
            .compactMap { $0.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication }
            .filter { $0.processIdentifier != NSRunningApplication.current.processIdentifier }
            .receive(on: RunLoop.main)
            .sink { [weak self] active in
                guard let self else { return }
                settingsHandoffObservation = nil
                if active.bundleIdentifier == bundleIdentifier { settingsHandoff = restore }
            }
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        guard UserDefaults.standard.bool(forKey: "nativeActivityEnabled"),
              urls.contains(where: { HostSessionActionRouting.externalOpen($0, session: model.session) != nil })
        else { return }
        showTray()
    }

    #if NATIVE_ACTIVITY
    private func performNativeSessionAction(_ url: URL) throws {
        guard UserDefaults.standard.bool(forKey: "nativeActivityEnabled") else { throw NativeSessionActionError.staleRequest }
        let link = try HostSessionActionRouting.nativeAction(url, session: model.session)
        switch link.action {
        case .open: throw NativeSessionActionError.invalidRequest
        case .share:
            guard model.canShare else { throw NativeSessionActionError.shareUnavailable }
            model.share(from: nil)
            guard model.session?.attempt != nil else { throw NativeSessionActionError.operationFailed }
        case .close:
            model.setActivityHidden(true)
            guard model.session?.activityHidden == true else { throw NativeSessionActionError.operationFailed }
        }
    }
    #endif

    func menuNeedsUpdate(_ menu: NSMenu) {
        guard menu === statusMenu else { return }
        menu.removeAllItems()
        menu.autoenablesItems = false
        add(DCText("선반 열기"), #selector(openShelf), to: menu)
        let tray = NSMenuItem(title: DCText("보관함 (%d)", model.session?.files.count ?? 0), action: nil, keyEquivalent: "")
        tray.submenu = makeTrayMenu()
        menu.addItem(tray)
        add(DCText("AI 사용량 보기"), #selector(showUsage), to: menu)
        add(DCText("빠른 메모"), #selector(showQuickNote), to: menu)
        add(DCText("시계 열기"), #selector(openClock), to: menu)
        if timerEnd != nil { add(DCText("이전 타이머 취소"), #selector(cancelLegacyTimer), to: menu) }
        menu.addItem(.separator())
        add(DCText("설정…"), #selector(showSettings), to: menu, key: ",")
        add(DCText("종료"), #selector(NSApplication.terminate(_:)), to: menu, target: NSApp, key: "q")
    }

    private func makeTrayMenu() -> NSMenu {
        let menu = NSMenu(title: DCText("파일 보관함"))
        menu.autoenablesItems = false
        let files = model.session?.files ?? []
        if let status = model.storageError ?? model.feedback ?? model.trayShareStatus {
            menu.addItem(withTitle: status, action: nil, keyEquivalent: "").isEnabled = false
        }
        if files.isEmpty {
            menu.addItem(withTitle: DCText("보관함이 비어 있습니다"), action: nil, keyEquivalent: "").isEnabled = false
        } else {
            let names = Dictionary(grouping: files, by: \.name)
            for file in files {
                let label = names[file.name, default: []].count > 1 ? "\(file.name) — \(file.selectedFolder)" : file.name
                let entry = NSMenuItem(title: label, action: nil, keyEquivalent: "")
                let actions = NSMenu()
                add(DCText("Finder에서 보기"), #selector(revealFile(_:)), to: actions).representedObject = file.id
                add(DCText("파일 이름 복사"), #selector(copyFileName(_:)), to: actions).representedObject = file.name
                actions.addItem(.separator())
                add(DCText("보관함에서 제거"), #selector(removeFile(_:)), to: actions).representedObject = file.id
                entry.submenu = actions
                menu.addItem(entry)
            }
        }
        menu.addItem(.separator())
        add(DCText("파일 선택해 담기…"), #selector(chooseFiles), to: menu).isEnabled = model.session != nil
        add(DCText("복사한 파일 담기"), #selector(storeClipboardFiles), to: menu).isEnabled = model.session != nil
        add(DCText("보관함 파일 AirDrop…"), #selector(shareTray), to: menu).isEnabled = model.canShare
        if !files.isEmpty {
            add(DCText("파일 이름 목록 복사"), #selector(copyAllNames), to: menu)
            add(DCText("보관함 비우기"), #selector(clearTray), to: menu)
        }
        if model.session?.activityHidden == true && UserDefaults.standard.bool(forKey: "nativeActivityEnabled") {
            add(DCText("보관함 활동 다시 표시"), #selector(restoreActivity), to: menu)
        }
        return menu
    }

    @discardableResult
    private func add(_ title: String, _ action: Selector, to menu: NSMenu,
                     target: AnyObject? = nil, key: String = "") -> NSMenuItem {
        let item = menu.addItem(withTitle: title, action: action, keyEquivalent: key)
        item.target = target ?? self
        return item
    }

    private func installApplicationMenu() {
        let root = NSMenu()
        let app = NSMenu(title: "Dynamic Continent")
        add(DCText("설정…"), #selector(showSettings), to: app, key: ",")
        let services = NSMenu(title: DCText("서비스"))
        app.addItem(withTitle: DCText("서비스"), action: nil, keyEquivalent: "").submenu = services
        NSApp.servicesMenu = services
        add(DCText("종료"), #selector(NSApplication.terminate(_:)), to: app, target: NSApp, key: "q")
        root.addItem(withTitle: app.title, action: nil, keyEquivalent: "").submenu = app
        let edit = ShelfEditCommands.makeMenu()
        root.addItem(withTitle: edit.title, action: nil, keyEquivalent: "").submenu = edit
        let window = NSMenu(title: DCText("윈도우"))
        window.addItem(withTitle: DCText("윈도우 닫기"), action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        root.addItem(withTitle: window.title, action: nil, keyEquivalent: "").submenu = window
        NSApp.mainMenu = root
    }

    private func showTray() {
        let menu = makeTrayMenu()
        menu.popUp(positioning: nil, at: NSEvent.mouseLocation, in: nil)
    }

    @objc private func removeFile(_ item: NSMenuItem) {
        if let id = item.representedObject as? UUID { model.remove([id]) }
    }
    @objc private func clearTray() {
        guard let files = model.session?.files else { return }
        model.remove(Set(files.map(\.id)))
    }
    @objc private func shareTray() { model.share(from: nil) }
    @objc private func restoreActivity() { model.setActivityHidden(false) }

    @objc private func chooseFiles() {
        let shelf = notch
        let restoreSettings = beginSettingsReturn(fromShelf: true)
        guard shelf.beginNativeTool() else { return }
        let panel = NSOpenPanel()
        panel.title = DCText("보관함에 담을 파일")
        panel.prompt = DCText("담기")
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = true
        panel.resolvesAliases = false
        NSApp.activate()
        panel.begin { [weak self, weak shelf] response in
            let urls = response == .OK ? panel.urls : nil
            DispatchQueue.main.async { [weak self, weak shelf] in
                guard let self else { return }
                if let shelf, notch === shelf { shelf.endNativeTool(closingWindow: panel) }
                restoreSettings?()
                guard let urls else { return }
                let rejection = model.add(urls)
                notch.showFeedback(rejection ?? model.feedback ?? DCText("보관함에 담았습니다."))
            }
        }
    }

    private func chooseWidgetPhoto(_ original: ShelfPhotoWidget?, fromSettings: Bool = false) {
        guard !choosingWidgetPhoto, ShelfPhotoWidgetsPreference.isEnabled() else { return }
        let sourceWindow = fromSettings ? settingsWindow : nil
        if fromSettings && sourceWindow == nil { return }
        let restoreSettings = beginSettingsReturn(fromShelf: !fromSettings)
        let shelf = notch
        if sourceWindow == nil, !shelf.beginNativeTool(returningToShelf: true) { return }
        choosingWidgetPhoto = true

        let panel = NSOpenPanel()
        panel.title = DCText("사진 선택")
        panel.prompt = original == nil ? DCText("사진 추가") : DCText("사진 변경")
        panel.allowedContentTypes = [.image]
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        let finish: (NSApplication.ModalResponse) -> Void = { [weak self, weak shelf, weak sourceWindow] response in
            let url = response == .OK ? panel.url : nil
            DispatchQueue.main.async { [weak self, weak shelf, weak sourceWindow] in
                guard let self else { return }
                if !fromSettings, let shelf, notch === shelf { shelf.endNativeTool(closingWindow: panel) }
                restoreSettings?()
                guard let url else { choosingWidgetPhoto = false; return }
                importWidgetPhoto(url, replacing: original, from: sourceWindow)
            }
        }
        NSApp.activate()
        if let sourceWindow {
            panel.beginSheetModal(for: sourceWindow, completionHandler: finish)
        } else {
            panel.begin(completionHandler: finish)
        }
    }

    private func importWidgetPhoto(_ url: URL, replacing original: ShelfPhotoWidget?, from window: NSWindow?) {
        Task { [weak self, weak window] in
            defer { self?.choosingWidgetPhoto = false }
            let library = ShelfPhotoLibrary.current
            do {
                let photo = try await Task.detached(priority: .userInitiated) {
                    try library.importSelectedImage(url, replacing: original)
                }.value
                guard let self, ShelfPhotoWidgetsPreference.isEnabled(),
                      let widgets = ShelfPhotoWidget.setting(photo, replacing: original, in: dashboardWidgets) else {
                    library.remove(photo)
                    return
                }
                perform(.setWidgets(widgets))
            } catch {
                guard let self else { return }
                let message = DCText("선택한 사진을 저장할 수 없습니다.")
                if let window, window.isVisible {
                    let alert = NSAlert()
                    alert.messageText = message
                    alert.addButton(withTitle: DCText("닫기"))
                    alert.beginSheetModal(for: window) { _ in }
                } else {
                    notch.showFeedback(message, page: .dashboard)
                }
            }
        }
    }

    private func makeShelfState() -> NotchShelfState {
        var state = NotchShelfState()
        state.musicPlayer = ShelfMusicPlayer.current()
        state.usageTabOverride = UserDefaults.standard.object(forKey: HostSettingsView.usageTabKey) as? Bool
        state.showsCodexUsage = HostSettingsView.showsCodex(sourceConfigured: usage.isConnected)
        state.showsClaude = HostSettingsView.showsClaude()
        state.showsAntigravity = HostSettingsView.showsAntigravity()
        switch usage.state {
        case .disconnected: state.codex = .disconnected
        case .loading: state.codex = .loading
        case .unavailable(let message):
            state.codex = .unavailable
            state.codexIssue = message
        case .available(let snapshot):
            state.codex = .ready(
                fiveHourRemaining: snapshot.fiveHour.map { Int($0.remainingPercent.rounded()) },
                weeklyRemaining: snapshot.weekly.map { Int($0.remainingPercent.rounded()) },
                observedAt: snapshot.observedAt, isStale: snapshot.isStale(at: .now) || snapshot.warning != nil
            )
        }
        state.trayCount = model.session?.files.count ?? 0
        state.canStoreClipboardFiles = model.session != nil
        let defaults = UserDefaults.standard
        state.theme = .current(in: defaults)
        state.lastSampledColor = defaults.string(forKey: NotchShelfPreferences.lastColorKey)
        state.accent = defaults.string(forKey: NotchShelfPreferences.accentKey).flatMap(NotchShelfAccent.init(rawValue:)) ?? .system
        state.density = defaults.string(forKey: NotchShelfPreferences.densityKey).flatMap(NotchShelfDensity.init(rawValue:)) ?? .comfortable
        state.homeColumns = NotchShelfPreferences.homeColumns(in: defaults)
        state.toolColumns = NotchShelfPreferences.toolColumns(in: defaults)
        state.showsToolFinder = NotchShelfPreferences.showsToolFinder(in: defaults)
        state.tools = NotchShelfPreferences.tools(in: defaults)
        if let quota = claude.lastQuota {
            state.claude = .ready(limits: quota.windowsByRemainingQuota.map {
                NotchShelfLimit(period: $0.title, remaining: Int(($0.remainingFraction * 100).rounded()))
            }, isStale: quota.isStale(at: .now) || claude.problem != nil)
        } else {
            state.claude = .status(claude.problem?.message ?? Self.connectionStatus(connected: claude.isEnabled, refreshing: claude.isRefreshing))
        }
        if let quota = antigravity.lastQuota {
            let limits = quota.groups.flatMap { group in
                group.windows.map { NotchShelfLimit(period: $0.name, remaining: Int(($0.remainingFraction * 100).rounded()), group: group.name) }
            }
            state.antigravity = .ready(limits: limits, isStale: quota.isStale(at: .now) || antigravity.problem != nil)
        } else {
            state.antigravity = .status(antigravity.problem?.message ?? Self.connectionStatus(connected: antigravity.isEnabled, refreshing: antigravity.isRefreshing))
        }
        state.widgets = dashboardWidgets
        state.showsPackingList = ShelfPackingListPreference.isEnabled()
        state.showsMap = ShelfMapExperiment.isEnabled(in: defaults)
        state.showsAskAI = defaults.bool(forKey: ShelfLanguageLabs.askAIKey)
        state.showsPhotoWidgets = ShelfPhotoWidgetsPreference.isEnabled(in: defaults)
        if usage.isConnected { state.connectedProviders.append(.codex) }
        if claude.isEnabled { state.connectedProviders.append(.claude) }
        if antigravity.isEnabled { state.connectedProviders.append(.antigravity) }
        state.widgetContent = dashboardContent(for: state)
        return state
    }

    private func dashboardContent(for state: NotchShelfState) -> [NotchShelfWidget: NotchShelfWidgetContent] {
        let now = Date()
        let locale = DCLanguage.current.locale
        let calendar = Calendar.autoupdatingCurrent
        var content: [NotchShelfWidget: NotchShelfWidgetContent] = [:]
        if state.widgets.contains(.agenda) {
            let summary: NotchShelfWidgetContent.CalendarSummary
            switch agenda.access(for: .calendar) {
            case .off: summary = .notConnected
            case .needsPermission, .denied: summary = .needsPermission
            case .restricted: summary = .restricted
            case .connected:
                switch agenda.calendarAgenda {
                case .loaded(let snapshot) where snapshot.day.start <= now && now < snapshot.day.end:
                    let remaining = snapshot.today.lazy.filter { $0.end > now || $0.start >= now }
                    if let event = remaining.first(where: { !$0.isAllDay }) ?? remaining.first {
                        let title = event.displayTitle.split(whereSeparator: \.isNewline).joined(separator: " ")
                            .trimmingCharacters(in: .whitespaces)
                        let timing: String
                        if event.isAllDay {
                            timing = DCText("종일")
                        } else if event.start < now {
                            timing = DCText("진행 중")
                        } else {
                            let style = Date.FormatStyle(locale: locale, calendar: calendar, timeZone: calendar.timeZone)
                            timing = event.start.formatted(style.hour().minute())
                        }
                        summary = .event(title: title.isEmpty ? DCText("제목 없는 일정") : title, timing: timing)
                    } else {
                        summary = snapshot.today.isEmpty ? .noEvents : .finished
                    }
                case .failed: summary = .failed
                default: summary = .checking
                }
            }
            content[.agenda] = .calendar(now: now, summary: summary, locale: locale, calendar: calendar)
        }
        if state.widgets.contains(.date) { content[.date] = .date(now: now, locale: locale, calendar: calendar) }
        if state.widgets.contains(.clock) { content[.clock] = .clock(now: now, locale: locale, calendar: calendar) }
        for widget in state.widgets {
            if let clock = widget.worldClock {
                content[widget] = .worldClock(clock, now: now, locale: locale, calendar: calendar)
            }
        }
        if state.widgets.contains(.reminders) {
            var title = DCText("미리 알림 보기")
            var subtitle: String?
            if agenda.access(for: .reminders) == .connected {
                switch agenda.reminders {
                case .loaded(let items):
                    title = items.first?.displayTitle ?? DCText("남은 미리 알림 없음")
                    if !items.isEmpty { subtitle = DCText("미완료 %d개", items.count) }
                case .failed: title = DCText("미리 알림을 불러올 수 없음")
                case .idle: break
                }
            }
            content[.reminders] = .init(title: title, subtitle: subtitle)
        }
        if state.widgets.contains(.weather) {
            content[.weather] = weather.dashboardContent(at: now)
        }
        let files = model.session?.files ?? []
        let fileCount = files.count == 1 ? DCText("보관 파일 1개") : DCText("보관 파일 %d개", files.count)
        if state.widgets.contains(.tray) {
            content[.tray] = .init(title: files.last?.name ?? DCText("파일 담기"), subtitle: fileCount)
        }
        if state.widgets.contains(.quickNote) {
            let note = UserDefaults.standard.string(forKey: "shelfQuickNote") ?? ""
            let firstLine = note.split(whereSeparator: \.isNewline).lazy.map { $0.trimmingCharacters(in: .whitespaces) }.first { !$0.isEmpty }
            content[.quickNote] = .init(title: firstLine.map { String($0.prefix(90)) } ?? DCText("메모 작성"))
        }
        if state.showsPackingList, state.widgets.contains(.packingList) {
            content[.packingList] = .init(title: fileCount, subtitle: DCText("목록 만들기"))
        }
        if state.widgets.contains(.aiUsage) { content[.aiUsage] = state.usageWidgetSummary }
        return content
    }

    private static func connectionStatus(connected: Bool, refreshing: Bool) -> String {
        if refreshing { return DCText("조회 중…") }
        return connected ? DCText("조회 대기") : DCText("연결 안 됨")
    }

    private func perform(_ action: NotchShelfAction) {
        switch action {
        case .openTray:
            let fileCount = model.session?.files.count ?? 0
            showTool(title: DCText("파일 보관함"), symbol: "tray",
                     size: ShelfFileBrowser.embeddedSize(fileCount: fileCount)) { session in
                ShelfFileBrowser(model: self.model, chooseFiles: { [weak self] in
                    self?.chooseFiles()
                }, share: { [weak self] selected in
                    self?.notch.dismissForSettings()
                    self?.model.share(from: nil, selectedFileIDs: selected)
                }, convertImage: { [weak self] selected, snapshot, format in
                    guard let self else { return }
                    let restoreSettings = beginSettingsReturn(fromShelf: true)
                    guard notch.beginNativeTool() else { return }
                    let activeNotch = notch
                    Task { @MainActor in
                        let (destination, closingPanel) = await ShelfImageConversion.chooseDestination(for: selected, format: format)
                        if notch === activeNotch { activeNotch.endNativeTool(closingWindow: closingPanel) }
                        restoreSettings?()
                        guard let destination else { return }
                        do {
                            let (vault, file) = try model.shelfFileSource(selected.id)
                            try await Task.detached(priority: .userInitiated) {
                                try ShelfImageConversion.export(snapshot, of: file, via: vault, to: destination, as: format)
                            }.value
                            notch.showFeedback(DCText("이미지 사본을 저장했습니다."), page: .tray)
                        } catch {
                            notch.showFeedback(shelfFileMessage(error), page: .tray)
                        }
                    }
                }, embedded: true, onEmbeddedSizeChange: session.resize(toPanelSize:))
            }
        case .setWidgets(let widgets):
            NotchShelfPreferences.saveWidgets(widgets)
            notch.refresh()
            refreshDisplayedWidgets()
        case .setTools(let tools):
            UserDefaults.standard.set(NotchShelfPreferences.encodeTools(tools), forKey: NotchShelfPreferences.toolsKey)
            notch.refresh()
        case .openPackingList:
            guard ShelfPackingListPreference.isEnabled() else { return }
            let count = model.session?.files.count ?? 0
            showTool(.packingList, height: 168 + CGFloat(min(count, 5)) * 30) { _ in
                ShelfPackingListView(model: self.model, embedded: true)
            }
        case .openShelfMap:
            showShelfMap()
        case .openTranslator:
            showTranslator()
        case .openAskAI:
            showAskAI()
        case .openSettings: showSettings()
        case .chooseFiles: chooseFiles()
        case .chooseWidgetPhoto(let photo): chooseWidgetPhoto(photo)
        case .openUsageDetails(let providers): showUsageDetails(providers: providers)
        case .openUsageSummary: break // Presented by NotchDropController.
        case .convertUnits:
            showTool(.unitConverter, width: 350, height: 124, focusesInput: true) { _ in ShelfUnitConverter() }
        case .openSystemCapture: openSystemCapture()
        case .sampleColor:
            let shelf = notch
            guard shelf.beginNativeTool() else { return }
            Task { @MainActor [weak self, weak shelf] in
                let color = await NSColorSampler().sample()
                guard let self else { return }
                if let shelf, notch === shelf { shelf.endNativeTool() }
                guard let color, let code = ShelfColorCode.hex(color) else { return }
                UserDefaults.standard.set(code, forKey: NotchShelfPreferences.lastColorKey)
                copySampledColor(code)
            }
        case .copyLastColor:
            if let code = UserDefaults.standard.string(forKey: NotchShelfPreferences.lastColorKey) { copySampledColor(code) }
        case .openClock: openClock()
        case .openQuickNote: showQuickNote()
        case .openPrompter: showPrompter()
        case .openChecklist:
            showTool(.checklist, height: 54 + ShelfChecklist.initialContentHeight(), focusesInput: true) { session in
                ShelfChecklist(resize: session.resize(toContentHeight:))
            }
        case .openCalendar: showAgenda(.calendar)
        case .openWeather: showWeather()
        case .openReminders: showAgenda(.reminders)
        case .openShortcuts: openCompanion("com.apple.shortcuts", name: DCText("단축어"))
        case .openMusic:
            let player = ShelfMusicPlayer.current()
            if let identifier = player.applicationIdentifier, NSWorkspace.shared.urlForApplication(withBundleIdentifier: identifier) != nil {
                openCompanion(identifier, name: player.title)
            } else if !NSWorkspace.shared.open(player.webPlayer) {
                notch.showFeedback(DCText("%@ 앱을 열 수 없습니다.", player.title))
            }
        case .setMusicPlayer(let player):
            UserDefaults.standard.set(player.rawValue, forKey: ShelfMusicPlayer.defaultsKey)
            notch.refresh()
        case .openMirror:
            let size = ShelfMirrorView.preferredPanelSize
            showTool(.mirror, width: size.width, height: size.height, focusesInput: true) { session in
                var restoreSettings: (() -> Void)?
                ShelfMirrorView(embedded: true, onPermissionPrompt: { [weak self] held in
                    session.holdForPermission(held)
                    if held { restoreSettings = self?.beginSettingsReturn(fromShelf: true) }
                    else {
                        restoreSettings?()
                        restoreSettings = nil
                    }
                }, onResize: session.resize(toPanelSize:))
            }
        case .openCodex: showUsageSettings(.codex)
        case .openClaude: showUsageSettings(.claude)
        case .openAntigravity: showUsageSettings(.antigravity)
        case .storeClipboardFiles: storeClipboardFiles()
        }
    }

    private func openSystemCapture() {
        let shelf = notch
        guard shelf.beginNativeTool() else { return }
        Task { @MainActor in
            do {
                try await ShelfScreenCapture.present()
                guard notch === shelf else { return }
                // A dismissed toolbar may have started recording. Avoid putting the shelf on-screen.
                shelf.endNativeTool(restoresShelf: false)
            } catch {
                guard notch === shelf else { return }
                shelf.endNativeTool()
                shelf.showFeedback(DCText("화면 캡처 도구를 열 수 없습니다."), page: .tools)
            }
        }
    }

    private func copySampledColor(_ code: String) {
        let board = NSPasteboard.general
        board.clearContents()
        guard board.setString(code, forType: .string) else { return }
        let message = DCText("%@ 복사됨", code)
        notch.showFeedback(message, page: .tools)
        NSAccessibility.post(element: NSApp as Any, notification: .announcementRequested,
                             userInfo: [.announcement: message, .priority: NSAccessibilityPriorityLevel.medium.rawValue])
    }

    @objc private func showUsage() {
        if makeShelfState().pages.contains(.codex) {
            notch.showShelf(page: .codex)
        } else {
            notch.showUsageSummary()
        }
    }

    private func showUsageSettings(_ provider: ShelfUsageProvider) {
        notch.dismissForSettings()
        settingsSelection.usageProvider = provider
        settingsSelection.pane = .usage
        showSettings()
    }

    private func showUsageDetails(providers: [ShelfProvider]) {
        guard !providers.isEmpty else { showUsageSettings(.all); return }
        let filter = Set(providers.map(\.usageDetailsProvider))
        let size = NSSize(width: 448, height: 366)
        showTool(title: DCText("AI 사용량"), symbol: "gauge.with.dots.needle.67percent", size: size,
                 pushes: notch.visibleInlineUsageProviders != nil) { _ in
            ShelfUsageDetailsView(usage: self.usage, claude: self.claude, antigravity: self.antigravity,
                                  allowedProviders: filter) { [weak self] provider in self?.showUsageSettings(provider) }
        }
    }

    @objc private func openShelf() { notch.showShelf() }

    private var dashboardWidgets: [NotchShelfWidget] {
        NotchShelfPreferences.decodeWidgets(UserDefaults.standard.string(forKey: NotchShelfPreferences.widgetsKey))
    }

    private func refreshDisplayedWidgets() {
        if usage.isLiveEnabled { usage.updateHelperAvailability() }
        let dashboard = notch.isDashboardVisible
        let widgets = dashboard ? dashboardWidgets : []
        if dashboard {
            if widgets.contains(.weather) { weather.refreshIfNeeded() }
            // An open detail popover owns its date selection and its EventKit queries.
            if !notch.isInlineDetailVisible {
                dashboardRefresh?.cancel()
                dashboardRefresh = Task { [weak self] in
                    guard let self, notch.isDashboardVisible else { return }
                    agenda.updateAccess()
                    if widgets.contains(.agenda) { await agenda.refresh(.calendar) }
                    if widgets.contains(.reminders), !Task.isCancelled, notch.isDashboardVisible {
                        await agenda.refresh(.reminders)
                    }
                    if !Task.isCancelled, notch.isDashboardVisible { notch.refresh() }
                }
            }
        }
        let showingWidget = widgets.contains(.aiUsage)
        let inline = notch.visibleInlineUsageProviders
        guard notch.isUsagePageVisible || showingWidget || inline != nil else { return }
        if usage.isConnected && (showingWidget || (inline?.contains(.codex) ?? HostSettingsView.showsCodex(sourceConfigured: true))) {
            usage.refreshIfNeeded()
        }
        if claude.isEnabled && (showingWidget || (inline?.contains(.claude) ?? HostSettingsView.showsClaude(sourceConfigured: true))) {
            claude.refreshIfNeeded()
        }
        if antigravity.isEnabled && (showingWidget || (inline?.contains(.antigravity) ?? HostSettingsView.showsAntigravity(sourceConfigured: true))) {
            antigravity.refreshIfNeeded()
        }
    }

    private static let weatherDetailID = NSUserInterfaceItemIdentifier("weatherDetail")

    private func showWeather() {
        guard weather.hasSource else { showWeatherSettings(); return }
        showTool(title: DCText("날씨"), symbol: NotchShelfWidget.weather.symbol, size: NSSize(width: 380, height: 220),
                 keepsSourceHeight: false, detailID: Self.weatherDetailID) { _ in
            ShelfWeatherDetail(weather: self.weather, chooseSource: { [weak self] in self?.showWeatherSettings() })
        }
    }

    private func showWeatherSettings() {
        notch.dismissForSettings()
        settingsSelection.pane = .dashboard
        showSettings()
    }

    @objc private func openClock() {
        openCompanion("com.apple.clock", name: DCText("시계"))
    }

    private func openCompanion(_ identifier: String, name: String) {
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: identifier) else {
            notch.showFeedback(DCText("%@ 앱을 찾을 수 없습니다.", name))
            return
        }
        NSWorkspace.shared.openApplication(at: url, configuration: .init()) { [weak self] _, error in
            if error != nil { Task { @MainActor in self?.notch.showFeedback(DCText("%@ 앱을 열 수 없습니다.", name)) } }
        }
    }

    @objc private func storeClipboardFiles() {
        let board = NSPasteboard.general
        guard let items = board.pasteboardItems, !items.isEmpty,
              items.allSatisfy({ $0.types.contains(.fileURL) }),
              let urls = board.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL],
              urls.count == items.count else {
            notch.showFeedback(DCText("Finder에서 파일을 복사한 뒤 다시 시도하세요."), page: .tray)
            return
        }
        let before = model.session?.files.count ?? 0
        let rejection = model.add(urls)
        let added = (model.session?.files.count ?? before) - before
        notch.showFeedback(rejection ?? model.feedback ?? DCText("파일 %d개를 담았습니다.", added), page: .tray)
    }

    @objc private func revealFile(_ item: NSMenuItem) {
        guard let id = item.representedObject as? UUID else { return }
        do { try model.revealOriginal(id) }
        catch { notch.showFeedback(DCShelfError(error), page: .tray) }
    }

    @objc private func copyFileName(_ item: NSMenuItem) {
        if let name = item.representedObject as? String { copyNames([name]) }
    }

    @objc private func copyAllNames() {
        copyNames(model.session?.files.map(\.name) ?? [])
    }

    private func copyNames(_ names: [String]) {
        guard !names.isEmpty else { return }
        let board = NSPasteboard.general
        board.clearContents()
        let copied = board.setString(names.joined(separator: "\n"), forType: .string)
        notch.showFeedback(copied ? DCText("파일 이름을 복사했습니다.") : DCText("파일 이름을 복사하지 못했습니다."), page: .tray)
    }

    @objc private func showQuickNote() {
        showTool(.quickNote, height: 190, focusesInput: true) { session in
            ShelfQuickNote(openPrompter: { [weak self] in
                guard session.isCurrent else { return }
                self?.showPrompter(pushes: true)
            })
        }
    }

    private func showPrompter(pushes: Bool = false) {
        showTool(.prompter, height: 260, focusesInput: true, pushes: pushes) { session in
            ShelfPrompter(readingChanged: session.setReading)
        }
    }

    private func showAgenda(_ kind: AgendaKind) {
        let tool: NotchShelfTool = kind == .calendar ? .calendar : .reminders
        let height = 54 + ShelfAgendaView.embeddedContentHeight(for: kind, store: agenda)
        showTool(tool, width: kind == .calendar ? 512 : 436, height: height) { session in
            ShelfAgendaView(store: self.agenda, kind: kind, embedded: true, openConnections: { [weak self] in
                guard let self else { return }
                notch.dismissForSettings()
                settingsSelection.pane = .connections
                showSettings()
            }, onContentHeightChange: session.resize(toContentHeight:))
        }
    }

    @discardableResult
    private func showShelfMap() -> Bool {
        guard ShelfMapExperiment.isEnabled() else { return false }
        return showTool(.map, width: 514, height: 398, focusesInput: true) { _ in
            ShelfMap()
        }
    }

    private func showTranslator() {
        showTool(.translator, width: 490, height: 320, focusesInput: true) { _ in
            ShelfTranslatorView(openConnections: { [weak self] in self?.showLanguageConnections() })
        }
    }

    @discardableResult
    private func showAskAI() -> Bool {
        guard UserDefaults.standard.bool(forKey: ShelfLanguageLabs.askAIKey) else { return false }
        let tool = NotchShelfTool.askAI
        let size = NSSize(width: 460, height: ShelfAskAIContent.compactHeight + 54)
        return showTool(title: tool.title, symbol: tool.symbol, size: size,
                        focusesInput: true, keepsSourceHeight: false, keepsSourceWidth: false) { session in
            ShelfAskAIView(openConnections: { [weak self] in self?.showLanguageConnections() },
                           resize: session.resize(toContentHeight:), keepVisible: session.keepWorkVisible)
        }
    }

    private func showLanguageConnections() {
        notch.dismissForSettings()
        settingsSelection.pane = .connections
        showSettings()
    }

    @discardableResult
    private func showTool<Content: View>(_ tool: NotchShelfTool, width: CGFloat = 436, height: CGFloat,
                                         focusesInput: Bool = false, pushes: Bool = false,
                                         @ViewBuilder content: (ShelfToolSession) -> Content) -> Bool {
        let fitsContent = tool == .calendar || tool == .mirror
        return showTool(title: tool.title, symbol: tool.symbol, size: NSSize(width: width, height: height),
                 focusesInput: focusesInput, pushes: pushes, keepsSourceHeight: !fitsContent && tool != .unitConverter, keepsSourceWidth: !fitsContent,
                 content: content)
    }

    @discardableResult
    private func showTool<Content: View>(title: String, symbol: String, size: NSSize,
                                         focusesInput: Bool = false, pushes: Bool = false, keepsSourceHeight: Bool = true,
                                         keepsSourceWidth: Bool = true, detailID: NSUserInterfaceItemIdentifier? = nil,
                                         @ViewBuilder content: (ShelfToolSession) -> Content) -> Bool {
        let active = NSWorkspace.shared.frontmostApplication
        let previous = active?.processIdentifier == NSRunningApplication.current.processIdentifier
            ? notch.applicationBeforeKeyboardShelf : active
        dashboardRefresh?.cancel()
        if !notch.isShelfVisible { notch.showShelf(usingOpeningPreference: false) }
        let session = ShelfToolSession(shelf: notch, previousApplication: previous, panelWidth: size.width)
        let host = NSHostingView(rootView: content(session).environment(\.locale, DCLanguage.current.locale))
        host.identifier = detailID
        return session.present(host, title: title, symbol: symbol, size: size, focusesInput: focusesInput,
                               pushes: pushes, keepsSourceHeight: keepsSourceHeight, keepsSourceWidth: keepsSourceWidth)
    }

    private func openShelfFromSettings() {
        notch.showShelf()
        if notch.isShelfVisible { settingsWindow?.orderOut(nil) }
    }

    @objc private func showSettings() {
        if settingsWindow == nil {
            let view = HostSettingsView(model: model, usage: usage, agenda: agenda, weather: weather, claude: claude, antigravity: antigravity, selection: settingsSelection,
                                        refreshDrop: { [weak self] in
                                            guard let self else { return }
                                            notch.refresh()
                                            if notch.isDashboardVisible { refreshDisplayedWidgets() }
                                        },
                                        openShelf: { [weak self] in self?.openShelfFromSettings() },
                                        openShelfMap: { [weak self] in
                                            guard let self, showShelfMap() else { return }
                                            settingsWindow?.orderOut(nil)
                                        },
                                        openAskAI: { [weak self] in
                                            guard let self, showAskAI() else { return }
                                            settingsWindow?.orderOut(nil)
                                        },
                                        chooseWidgetPhoto: { [weak self] photo in self?.chooseWidgetPhoto(photo, fromSettings: true) },
                                        beginSettingsReturn: { [weak self] in self?.beginSettingsReturn() },
                                        beginSettingsHandoff: { [weak self] in self?.beginSettingsHandoff() })
            let controller = NSHostingController(rootView: view)
            let window = NSWindow(contentViewController: controller)
            window.title = DCText("Dynamic Continent 설정")
            window.styleMask = [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView]
            window.toolbarStyle = .unified
            window.contentMinSize = HostSettingsView.minimumSize
            window.setContentSize(HostSettingsView.idealSize)
            window.isReleasedWhenClosed = false
            window.delegate = self
            window.hidesOnDeactivate = false
            window.tabbingMode = .disallowed
            window.center()
            window.setFrameAutosaveName("DynamicContinentSettings")
            settingsWindow = window
        }
        NSApp.activate()
        settingsWindow?.makeKeyAndOrderFront(nil)
    }

    private var timerEnd: Date? { UserDefaults.standard.object(forKey: timerKey) as? Date }

    @objc private func cancelLegacyTimer() {
        clearTimer()
        notch.showFeedback(DCText("이전 타이머를 취소했습니다."))
    }

    @objc private func restoreTimer() {
        focusTimer?.invalidate()
        focusTimer = nil
        guard let end = timerEnd else { return }
        guard end > Date.now else {
            clearTimer()
            notch.showFeedback(DCText("5분 타이머가 끝났습니다."))
            return
        }
        let timer = Timer(fireAt: end, interval: 0, target: self, selector: #selector(restoreTimer), userInfo: nil, repeats: false)
        RunLoop.main.add(timer, forMode: .common)
        focusTimer = timer
    }

    private func clearTimer() {
        focusTimer?.invalidate()
        focusTimer = nil
        UserDefaults.standard.removeObject(forKey: timerKey)
    }
}
