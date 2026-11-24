import AppKit
import Combine
import IslandCore
import Observation
import SwiftUI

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
final class HostAppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate, NSPopoverDelegate {
    private let model = HostSessionModel()
    private let usage = CodexUsageStore()
    private let agenda = ShelfAgendaStore()
    private let claude = ClaudeUsageStore()
    private let antigravity = AntigravityUsageStore()
    private let settingsSelection = HostSettingsSelection()
    private var usageObservation: AnyCancellable?
    private var usageTick: Timer?
    private var dashboardRefresh: Task<Void, Never>?
    private var toolPopover: NSPopover?
    private var returnToApplication: NSRunningApplication?
    private var readingAppObservation: AnyCancellable?
    private var settingsWindow: NSWindow?
    private var statusItem: NSStatusItem?
    private let statusMenu = NSMenu()
    private let lastColorKey = "shelfLastSampledColor"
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
        FinderInputBridge.install { [weak self] urls in
            guard let self else { return DCText("보관함을 열 수 없습니다.") }
            let rejection = model.add(urls)
            if rejection == nil { notch.showFeedback(model.feedback ?? DCText("보관함에 담았습니다.")) }
            return rejection
        }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        FinderInputBridge.activate()
        statusMenu.delegate = self
        updateStatusItem()
        NotificationCenter.default.addObserver(self, selector: #selector(updateStatusItem), name: .dcMenuBarVisibilityDidChange, object: nil)
        installApplicationMenu()
        NotificationCenter.default.addObserver(self, selector: #selector(applyLanguage), name: .dcLanguageDidChange, object: nil)
        notch.start()
        observeTrayChanges()
        model.onDropFeedback = { [weak self] message in self?.notch.showFeedback(message) }
        usageObservation = Publishers.Merge4(usage.objectWillChange, claude.objectWillChange, antigravity.objectWillChange,
                                           agenda.objectWillChange)
            .receive(on: RunLoop.main)
            .sink { [weak self] in
                guard let self, notch.isShelfVisible else { return }
                notch.refresh()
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

    @objc private func updateStatusItem() {
        guard UserDefaults.standard.bool(forKey: HostSettingsView.menuBarIconVisibilityKey) else {
            if let statusItem { NSStatusBar.system.removeStatusItem(statusItem) }
            statusItem = nil
            return
        }
        guard statusItem == nil else { return }
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        if let icon = NSImage(systemSymbolName: "tray.and.arrow.up", accessibilityDescription: "Dynamic Continent") {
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
        toolPopover?.close()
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
        if !NSScreen.screens.isEmpty && ShelfHoverPlacement.current() == .manual {
            openShelfFromSettings()
        } else if let settingsWindow, settingsWindow.isVisible {
            showSettings()
        } else if NSScreen.screens.isEmpty {
            showSettings()
        } else {
            notch.showShelf()
        }
        return false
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
        guard shelf.beginNativeTool(previousApplication: returnToApplication) else { return }
        toolPopover?.close()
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
                guard let urls else { return }
                let rejection = model.add(urls)
                notch.showFeedback(rejection ?? model.feedback ?? DCText("보관함에 담았습니다."))
            }
        }
    }

    private func makeShelfState() -> NotchShelfState {
        var state = NotchShelfState()
        state.showsCodexUsage = HostSettingsView.showsCodex(sourceConfigured: usage.isConnected)
        state.showsClaude = HostSettingsView.showsClaude()
        state.showsAntigravity = HostSettingsView.showsAntigravity()
        switch usage.state {
        case .disconnected: state.codex = .disconnected
        case .loading: state.codex = .loading
        case .unavailable: state.codex = .unavailable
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
        state.lastSampledColor = defaults.string(forKey: lastColorKey)
        state.accent = defaults.string(forKey: NotchShelfPreferences.accentKey).flatMap(NotchShelfAccent.init(rawValue:)) ?? .system
        state.density = defaults.string(forKey: NotchShelfPreferences.densityKey).flatMap(NotchShelfDensity.init(rawValue:)) ?? .comfortable
        state.favorites = NotchShelfPreferences.decodeFavorites(defaults.string(forKey: NotchShelfPreferences.favoritesKey))
        if let quota = claude.lastQuota {
            state.claude = .ready(limits: quota.windows.map {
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
        state.showsPackingList = ShelfPackingListExperiment.isEnabled()
        state.hasEnabledAIWidgetSource = (state.showsCodexUsage && usage.isConnected)
            || (state.showsClaude && claude.isEnabled) || (state.showsAntigravity && antigravity.isEnabled)
        state.widgetContent = dashboardContent(for: state)
        return state
    }

    private func dashboardContent(for state: NotchShelfState) -> [NotchShelfWidget: NotchShelfWidgetContent] {
        let now = Date()
        let day = now.formatted(.dateTime.locale(DCLanguage.current.locale).weekday().month(.abbreviated).day())
        var content: [NotchShelfWidget: NotchShelfWidgetContent] = [:]
        if state.widgets.contains(.agenda) {
            var title = day
            var subtitle = DCText("달력 보기")
            if agenda.access(for: .calendar) == .connected {
                switch agenda.calendarAgenda {
                case .loaded(let snapshot) where snapshot.day.start <= now && now < snapshot.day.end:
                    if let event = snapshot.today.first(where: { $0.end > now || $0.start >= now }) {
                        title = event.displayTitle
                        let time = event.isAllDay ? DCText("종일") :
                            event.start.formatted(.dateTime.locale(DCLanguage.current.locale).hour().minute())
                        subtitle = day + " · " + time
                    } else { subtitle = DCText("오늘 남은 일정 없음") }
                case .failed: subtitle = DCText("일정을 불러올 수 없음")
                default: break
                }
            }
            content[.agenda] = .init(title: title, subtitle: subtitle)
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
        if state.widgets.contains(.aiUsage), state.hasEnabledAIWidgetSource {
            var providers: [String] = []
            if state.showsCodexUsage && usage.isConnected { providers.append("Codex") }
            if state.showsClaude && claude.isEnabled { providers.append("Claude") }
            if state.showsAntigravity && antigravity.isEnabled { providers.append("Antigravity") }
            if !providers.isEmpty {
                if state.showsCodexUsage, case .available(let snapshot) = usage.state,
                   !snapshot.isStale(at: now), snapshot.warning == nil,
                   let window = snapshot.fiveHour ?? snapshot.weekly {
                    let period = snapshot.fiveHour == nil ? DCText("주간") : DCText("5시간")
                    let value = (window.remainingPercent / 100).formatted(.percent.locale(DCLanguage.current.locale).precision(.fractionLength(0)))
                    content[.aiUsage] = .init(title: DCText("%@ 남음", value), subtitle: "Codex · " + period)
                } else {
                    content[.aiUsage] = .init(title: DCText("남은 한도 보기"), subtitle: providers.joined(separator: " · "))
                }
            }
        }
        return content
    }

    private static func connectionStatus(connected: Bool, refreshing: Bool) -> String {
        if refreshing { return DCText("조회 중…") }
        return connected ? DCText("조회 대기") : DCText("연결 안 됨")
    }

    private func perform(_ action: NotchShelfAction) {
        switch action {
        case .openTray:
            presentTool(ShelfFileBrowser(model: model, chooseFiles: { [weak self] in
                self?.chooseFiles()
            }, share: { [weak self] selected in
                self?.toolPopover?.close()
                self?.model.share(from: nil, selectedFileIDs: selected)
            }, convertImage: { [weak self] selected, snapshot, format in
                guard let self, notch.beginNativeTool(previousApplication: returnToApplication) else { return }
                let activeNotch = notch
                toolPopover?.close()
                Task { @MainActor in
                    let (destination, closingPanel) = await ShelfImageConversion.chooseDestination(for: selected, format: format)
                    if notch === activeNotch { activeNotch.endNativeTool(closingWindow: closingPanel) }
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
            }))
        case .setWidgets(let widgets):
            UserDefaults.standard.set(NotchShelfPreferences.encodeWidgets(widgets), forKey: NotchShelfPreferences.widgetsKey)
            notch.refresh()
            refreshDisplayedWidgets()
        case .openPackingList:
            guard ShelfPackingListExperiment.isEnabled() else { return }
            presentTool(ShelfPackingListView(model: model))
        case .openSettings: showSettings()
        case .chooseFiles: chooseFiles()
        case .openUsageDetails: showUsageDetails()
        case .convertUnits: presentTool(ShelfUnitConverter())
        case .sampleColor:
            let shelf = notch
            guard shelf.beginNativeTool(previousApplication: returnToApplication) else { return }
            toolPopover?.close()
            Task { @MainActor [weak self, weak shelf] in
                let color = await NSColorSampler().sample()
                guard let self else { return }
                if let shelf, notch === shelf { shelf.endNativeTool() }
                guard let color, let code = ShelfColorCode.hex(color) else { return }
                UserDefaults.standard.set(code, forKey: lastColorKey)
                copySampledColor(code)
            }
        case .copyLastColor:
            if let code = UserDefaults.standard.string(forKey: lastColorKey) { copySampledColor(code) }
        case .openClock: openClock()
        case .openQuickNote: showQuickNote()
        case .openPrompter:
            presentTool(closeToCamera: true) { popover in
                ShelfPrompter(readingChanged: { [weak self, weak popover] reading in
                    guard let self, let popover, self.toolPopover === popover else { return }
                    self.notch.setPrompterReading(reading, for: popover)
                    popover.behavior = reading ? .applicationDefined : .transient
                    if reading {
                        self.observeReadingApplication(for: popover)
                        if let app = self.returnToApplication, !app.isTerminated { app.activate() }
                    } else {
                        self.rememberReadingApplication(NSWorkspace.shared.frontmostApplication)
                        self.readingAppObservation = nil
                        NSApp.activate()
                        popover.contentViewController?.view.window?.makeKey()
                    }
                }, close: { [weak popover] in popover?.performClose(nil) })
            }
        case .openChecklist: presentTool(ShelfChecklist())
        case .openCalendar: presentTool(ShelfAgendaView(store: agenda, kind: .calendar))
        case .openReminders: presentTool(ShelfAgendaView(store: agenda, kind: .reminders))
        case .openShortcuts: openCompanion("com.apple.shortcuts", name: DCText("단축어"))
        case .openMusic: openCompanion("com.apple.Music", name: DCText("음악"))
        case .openMirror:
            presentTool(closeToCamera: true) { popover in
                ShelfMirrorView { [weak popover] requesting in
                    popover?.behavior = requesting ? .applicationDefined : .transient
                }
            }
        case .openCodex: showUsageSettings(.codex)
        case .openClaude: showUsageSettings(.claude)
        case .openAntigravity: showUsageSettings(.antigravity)
        case .storeClipboardFiles: storeClipboardFiles()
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
            showUsageSettings(.all)
        }
    }

    private func showUsageSettings(_ provider: ShelfUsageProvider) {
        toolPopover?.close()
        notch.dismissForSettings()
        settingsSelection.usageProvider = provider
        settingsSelection.pane = .usage
        showSettings()
    }

    private func showUsageDetails() {
        let state = makeShelfState()
        var allowed: Set<ShelfUsageProvider> = []
        if state.showsCodexUsage { allowed.insert(.codex) }
        if state.showsClaude { allowed.insert(.claude) }
        if state.showsAntigravity { allowed.insert(.antigravity) }
        guard !allowed.isEmpty else { showUsageSettings(.all); return }
        presentTool(ShelfUsageDetailsView(usage: usage, claude: claude, antigravity: antigravity,
                                         allowedProviders: allowed) { [weak self] provider in
            self?.showUsageSettings(provider)
        }
        .frame(width: 398, height: 352))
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
            // An open detail popover owns its date selection and its EventKit queries.
            if toolPopover == nil {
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
        guard notch.isUsagePageVisible || widgets.contains(.aiUsage) else { return }
        if HostSettingsView.showsCodex(sourceConfigured: usage.isConnected) { usage.refreshIfNeeded() }
        if HostSettingsView.showsClaude() && claude.isEnabled { claude.refreshIfNeeded() }
        if HostSettingsView.showsAntigravity() && antigravity.isEnabled { antigravity.refreshIfNeeded() }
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
        presentTool(closeToCamera: false) { popover in
            ShelfQuickNote(openPrompter: { [weak self, weak popover] in
                guard let self, let popover, toolPopover === popover else { return }
                perform(.openPrompter)
            }, close: { [weak popover] in popover?.performClose(nil) })
        }
    }

    private func presentTool<Content: View>(_ content: Content, closeToCamera: Bool = false) {
        presentTool(closeToCamera: closeToCamera) { _ in content }
    }

    private func rememberReadingApplication(_ app: NSRunningApplication?) {
        guard let app, app.processIdentifier != NSRunningApplication.current.processIdentifier,
              !app.isTerminated else { return }
        returnToApplication = app
    }

    private func observeReadingApplication(for popover: NSPopover) {
        readingAppObservation = NSWorkspace.shared.notificationCenter
            .publisher(for: NSWorkspace.didActivateApplicationNotification)
            .receive(on: RunLoop.main)
            .sink { [weak self, weak popover] event in
                guard let self, let popover, self.toolPopover === popover else { return }
                self.rememberReadingApplication(event.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication)
            }
    }

    private func presentTool<Content: View>(closeToCamera: Bool, content: (NSPopover) -> Content) {
        let activeApp = NSWorkspace.shared.frontmostApplication
        let priorApp = activeApp?.processIdentifier == ProcessInfo.processInfo.processIdentifier
            ? (returnToApplication ?? notch.applicationBeforeKeyboardShelf) : activeApp
        readingAppObservation = nil
        returnToApplication = nil
        toolPopover?.close()
        let popover = NSPopover()
        popover.behavior = .transient
        popover.delegate = self
        let controller = NSHostingController(rootView: content(popover).environment(\.locale, DCLanguage.current.locale))
        popover.contentViewController = controller
        controller.view.layoutSubtreeIfNeeded()
        // Compute the size before AppKit anchors its first frame to the shelf.
        // A zero initial size leaves the arrow behind when SwiftUI lays out.
        let size = controller.view.fittingSize
        if size.width > 0, size.height > 0 { popover.contentSize = size }
        toolPopover = popover
        returnToApplication = priorApp
        NSApp.activate()
        if !notch.showPopover(popover, closeToCamera: closeToCamera) {
            if closeToCamera && notch.showPopover(popover, closeToCamera: false) {
                popover.contentViewController?.view.window?.makeKey()
                return
            }
            if let button = statusItem?.button {
                popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
            } else {
                toolPopover = nil
                returnToApplication = nil
                if let priorApp, !priorApp.isTerminated, NSApp.isActive { priorApp.activate() }
                return
            }
        }
        popover.contentViewController?.view.window?.makeKey()
    }

    func popoverDidClose(_ notification: Notification) {
        guard let popover = notification.object as? NSPopover, popover === toolPopover else { return }
        let priorApp = returnToApplication
        readingAppObservation = nil
        returnToApplication = nil
        toolPopover = nil
        popover.contentViewController = nil
        if notch.isDashboardVisible { refreshDisplayedWidgets() }
        guard !notch.isNativeToolActive, let priorApp, !priorApp.isTerminated else { return }
        DispatchQueue.main.async { [weak self] in
            guard let self, self.toolPopover == nil, NSApp.isActive, !self.notch.isKeyboardSession, !self.notch.isNativeToolActive,
                  NSWorkspace.shared.frontmostApplication?.processIdentifier == NSRunningApplication.current.processIdentifier,
                  NSApp.keyWindow == nil || NSApp.keyWindow is NotchPanel else { return }
            priorApp.activate()
        }
    }

    private func openShelfFromSettings() {
        notch.showShelf()
        if notch.isShelfVisible { settingsWindow?.orderOut(nil) }
    }

    @objc private func showSettings() {
        if settingsWindow == nil {
            let view = HostSettingsView(model: model, usage: usage, agenda: agenda, claude: claude, antigravity: antigravity, selection: settingsSelection,
                                        refreshDrop: { [weak self] in
                                            guard let self else { return }
                                            notch.refresh()
                                            if notch.isDashboardVisible { refreshDisplayedWidgets() }
                                        },
                                        openShelf: { [weak self] in self?.openShelfFromSettings() })
            let controller = NSHostingController(rootView: view)
            let window = NSWindow(contentViewController: controller)
            window.title = DCText("Dynamic Continent 설정")
            window.styleMask = [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView]
            window.toolbarStyle = .unified
            window.contentMinSize = HostSettingsView.minimumSize
            window.setContentSize(HostSettingsView.idealSize)
            window.isReleasedWhenClosed = false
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
