import AppKit
import Combine
import IslandCore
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
    private let antigravity = AntigravityUsageStore()
    private let settingsSelection = HostSettingsSelection()
    private var usageObservation: AnyCancellable?
    private var usageTick: Timer?
    private var toolPopover: NSPopover?
    private var returnToApplication: NSRunningApplication?
    private var readingAppObservation: AnyCancellable?
    private var settingsWindow: NSWindow?
    private var statusItem: NSStatusItem?
    private let statusMenu = NSMenu()
    private let timerKey = "focusTimerEnd"
    private var focusTimer: Timer?

    private lazy var notch = NotchDropController(
        onDrop: { [weak self] urls, window in
            guard let self else { return "AirDrop을 준비할 수 없습니다." }
            return model.shareDroppedFiles(urls, from: window)
        },
        onStore: { [weak self] urls in
            guard let self else { return "보관함을 열 수 없습니다." }
            return model.add(urls)
        },
        shelfState: { [weak self] in self?.makeShelfState() ?? NotchShelfState() },
        onShelfAction: { [weak self] action in self?.perform(action) },
        onShelfPresented: { [weak self] in self?.refreshVisibleUsage() },
        shareInProgress: { [weak self] in self?.model.isSharing == true }
    )

    override init() {
        super.init()
        FinderInputBridge.install { [weak self] urls in
            guard let self else { return "보관함을 열 수 없습니다." }
            let rejection = model.add(urls)
            if rejection == nil { notch.showFeedback(model.feedback ?? "보관함에 담았습니다.") }
            return rejection
        }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        FinderInputBridge.activate()
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        if let icon = NSImage(systemSymbolName: "tray.and.arrow.up", accessibilityDescription: "Dynamic Continent") {
            icon.isTemplate = true
            item.button?.image = icon
        } else {
            item.button?.title = "DC"
        }
        item.button?.toolTip = "Dynamic Continent"
        item.button?.setAccessibilityLabel("Dynamic Continent")
        statusMenu.delegate = self
        item.menu = statusMenu
        statusItem = item
        installApplicationMenu()
        notch.start()
        model.onDropFeedback = { [weak self] message in self?.notch.showFeedback(message) }
        usageObservation = usage.$state.sink { [weak self] _ in
            Task { @MainActor in self?.notch.refresh() }
        }
        let tick = Timer(timeInterval: 60, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, self.notch.isShelfVisible else { return }
                self.refreshVisibleUsage()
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

    func applicationShouldOpenUntitledFile(_ sender: NSApplication) -> Bool { false }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if let settingsWindow, settingsWindow.isVisible {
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
        add("선반 열기", #selector(openShelf), to: menu)
        let tray = NSMenuItem(title: "보관함 (\(model.session?.files.count ?? 0))", action: nil, keyEquivalent: "")
        tray.submenu = makeTrayMenu()
        menu.addItem(tray)
        if HostSettingsView.showsCodex(sourceConfigured: usage.isConnected) { add("Codex 사용량 보기", #selector(showCodex), to: menu) }
        add("빠른 메모", #selector(showQuickNote), to: menu)
        add("시계 열기", #selector(openClock), to: menu)
        if timerEnd != nil { add("이전 타이머 취소", #selector(cancelLegacyTimer), to: menu) }
        menu.addItem(.separator())
        add("설정…", #selector(showSettings), to: menu, key: ",")
        add("종료", #selector(NSApplication.terminate(_:)), to: menu, target: NSApp, key: "q")
    }

    private func makeTrayMenu() -> NSMenu {
        let menu = NSMenu(title: "파일 보관함")
        menu.autoenablesItems = false
        let files = model.session?.files ?? []
        if let status = model.storageError ?? model.feedback ?? trayShareStatus {
            menu.addItem(withTitle: status, action: nil, keyEquivalent: "").isEnabled = false
        }
        if files.isEmpty {
            menu.addItem(withTitle: "보관함이 비어 있습니다", action: nil, keyEquivalent: "").isEnabled = false
        } else {
            let names = Dictionary(grouping: files, by: \.name)
            for file in files {
                let label = names[file.name, default: []].count > 1 ? "\(file.name) — \(file.selectedFolder)" : file.name
                let entry = NSMenuItem(title: label, action: nil, keyEquivalent: "")
                let actions = NSMenu()
                add("Finder에서 보기", #selector(revealFile(_:)), to: actions).representedObject = file.id
                add("파일 이름 복사", #selector(copyFileName(_:)), to: actions).representedObject = file.name
                actions.addItem(.separator())
                add("보관함에서 제거", #selector(removeFile(_:)), to: actions).representedObject = file.id
                entry.submenu = actions
                menu.addItem(entry)
            }
        }
        menu.addItem(.separator())
        add("파일 선택해 담기…", #selector(chooseFiles), to: menu).isEnabled = model.session != nil
        add("복사한 파일 담기", #selector(storeClipboardFiles), to: menu).isEnabled = model.session != nil
        add("보관함 파일 AirDrop…", #selector(shareTray), to: menu).isEnabled = model.canShare
        if !files.isEmpty {
            add("파일 이름 목록 복사", #selector(copyAllNames), to: menu)
            add("보관함 비우기", #selector(clearTray), to: menu)
        }
        if model.session?.activityHidden == true && UserDefaults.standard.bool(forKey: "nativeActivityEnabled") {
            add("보관함 활동 다시 표시", #selector(restoreActivity), to: menu)
        }
        return menu
    }

    private var trayShareStatus: String? {
        guard let session = model.session else { return nil }
        switch session.phase {
        case .preparing: return "공유할 파일을 준비하고 있습니다."
        case .presentingShareUI, .serviceWillShare: return "시스템 AirDrop에서 공유 중입니다."
        case .collecting, .ready, .serviceCompleted, .cancelled, .failed, .outcomeUnknown:
            switch session.lastOutcome {
            case .completed: return "AirDrop이 공유를 완료했습니다."
            case .cancelled: return "이전 AirDrop이 취소되었습니다."
            case .failed: return "이전 AirDrop을 완료할 수 없습니다."
            case .serviceEnded, .unknown: return "이전 AirDrop의 수신 결과를 확인할 수 없습니다."
            case nil: return nil
            }
        }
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
        add("설정…", #selector(showSettings), to: app, key: ",")
        let services = NSMenu(title: "서비스")
        app.addItem(withTitle: "서비스", action: nil, keyEquivalent: "").submenu = services
        NSApp.servicesMenu = services
        add("종료", #selector(NSApplication.terminate(_:)), to: app, target: NSApp, key: "q")
        root.addItem(withTitle: app.title, action: nil, keyEquivalent: "").submenu = app
        let window = NSMenu(title: "윈도우")
        window.addItem(withTitle: "윈도우 닫기", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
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
        let panel = NSOpenPanel()
        panel.title = "보관함에 담을 파일"
        panel.prompt = "담기"
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = true
        panel.resolvesAliases = false
        NSApp.activate()
        panel.begin { [weak self] response in
            guard response == .OK, let self else { return }
            let rejection = model.add(panel.urls)
            notch.showFeedback(rejection ?? model.feedback ?? "보관함에 담았습니다.")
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
                observedAt: snapshot.observedAt, isStale: snapshot.isStale
            )
        }
        state.usageSource = usage.sourceDescription
        state.trayCount = model.session?.files.count ?? 0
        state.canStoreClipboardFiles = model.session != nil
        state.note = UserDefaults.standard.string(forKey: "shelfQuickNote") ?? ""
        return state
    }

    private func perform(_ action: NotchShelfAction) {
        switch action {
        case .openTray:
            presentTool(ShelfFileBrowser(model: model, chooseFiles: { [weak self] in
                self?.toolPopover?.close()
                self?.chooseFiles()
            }, share: { [weak self] in
                self?.toolPopover?.close()
                self?.shareTray()
            }))
        case .openSettings: showSettings()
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
        case .openShortcuts: openCompanion("com.apple.shortcuts", name: "단축어")
        case .openMusic: openCompanion("com.apple.Music", name: "음악")
        case .openMirror:
            presentTool(closeToCamera: true) { popover in
                ShelfMirrorView { [weak popover] requesting in
                    popover?.behavior = requesting ? .applicationDefined : .transient
                }
            }
        case .openClaude: launchAgent(.claude)
        case .openAntigravity: presentTool(AntigravityUsagePane(store: antigravity))
        case .storeClipboardFiles: storeClipboardFiles()
        }
    }

    @objc private func showCodex() { notch.showShelf(page: .codex) }
    @objc private func openShelf() { notch.showShelf() }

    private func refreshVisibleUsage() {
        if notch.isUsagePageVisible, HostSettingsView.showsCodex(sourceConfigured: usage.isConnected) { usage.refreshIfNeeded() }
    }

    private func launchAgent(_ companion: HostCompanionApplication) {
        companion.open { [weak self] in self?.notch.showFeedback("연동된 앱을 열 수 없습니다.") }
    }

    @objc private func openClock() {
        openCompanion("com.apple.clock", name: "시계")
    }

    private func openCompanion(_ identifier: String, name: String) {
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: identifier) else {
            notch.showFeedback("\(name) 앱을 찾을 수 없습니다.")
            return
        }
        NSWorkspace.shared.openApplication(at: url, configuration: .init()) { [weak self] _, error in
            if error != nil { Task { @MainActor in self?.notch.showFeedback("\(name) 앱을 열 수 없습니다.") } }
        }
    }

    @objc private func storeClipboardFiles() {
        let board = NSPasteboard.general
        guard let items = board.pasteboardItems, !items.isEmpty,
              items.allSatisfy({ $0.types.contains(.fileURL) }),
              let urls = board.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL],
              urls.count == items.count else {
            notch.showFeedback("Finder에서 파일을 복사한 뒤 다시 시도하세요.", page: .tray)
            return
        }
        let before = model.session?.files.count ?? 0
        let rejection = model.add(urls)
        let added = (model.session?.files.count ?? before) - before
        notch.showFeedback(rejection ?? model.feedback ?? "파일 \(added)개를 담았습니다.", page: .tray)
    }

    @objc private func revealFile(_ item: NSMenuItem) {
        guard let id = item.representedObject as? UUID else { return }
        do { try model.revealOriginal(id) }
        catch { notch.showFeedback(error.localizedDescription, page: .tray) }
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
        notch.showFeedback(copied ? "파일 이름을 복사했습니다." : "파일 이름을 복사하지 못했습니다.", page: .tray)
    }

    @objc private func showQuickNote() {
        presentTool(ShelfQuickNote { [weak self] in self?.toolPopover?.performClose(nil) })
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
        let controller = NSHostingController(rootView: content(popover))
        popover.contentViewController = controller
        controller.view.layoutSubtreeIfNeeded()
        // Compute the size before AppKit anchors its first frame to the shelf.
        // A zero initial size leaves the arrow behind when SwiftUI lays out.
        let size = controller.view.fittingSize
        if size.width > 0, size.height > 0 { popover.contentSize = size }
        toolPopover = popover
        returnToApplication = priorApp
        NSApp.activate()
        if !notch.showPopover(popover, closeToCamera: closeToCamera), let button = statusItem?.button {
            popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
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
        guard let priorApp, !priorApp.isTerminated else { return }
        DispatchQueue.main.async { [weak self] in
            guard let self, self.toolPopover == nil, NSApp.isActive, !self.notch.isKeyboardSession,
                  NSApp.keyWindow == nil || NSApp.keyWindow is NotchPanel else { return }
            priorApp.activate()
        }
    }

    @objc private func showSettings() {
        if settingsWindow == nil {
            let view = HostSettingsView(model: model, usage: usage, agenda: agenda, antigravity: antigravity, selection: settingsSelection,
                                        refreshDrop: { [weak self] in self?.notch.refresh() })
            let controller = NSHostingController(rootView: view)
            let window = NSWindow(contentViewController: controller)
            window.title = "Dynamic Continent 설정"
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
        notch.showFeedback("이전 타이머를 취소했습니다.")
    }

    @objc private func restoreTimer() {
        focusTimer?.invalidate()
        focusTimer = nil
        guard let end = timerEnd else { return }
        guard end > Date.now else {
            clearTimer()
            notch.showFeedback("5분 타이머가 끝났습니다.")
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
