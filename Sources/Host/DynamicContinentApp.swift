import AppKit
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
final class HostAppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private let model = HostSessionModel()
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
        onTray: { [weak self] in self?.showTray() },
        onTimer: { [weak self] in self?.toggleTimer() },
        onSettings: { [weak self] in self?.showSettings() }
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
        showSettings()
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
        let tray = NSMenuItem(title: "보관함 (\(model.session?.files.count ?? 0))", action: nil, keyEquivalent: "")
        tray.submenu = makeTrayMenu()
        menu.addItem(tray)
        add(timerEnd == nil ? "5분 타이머 시작" : "타이머 취소", #selector(toggleTimer), to: menu)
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
                add("보관함에서 제거", #selector(removeFile(_:)), to: actions).representedObject = file.id
                entry.submenu = actions
                menu.addItem(entry)
            }
        }
        menu.addItem(.separator())
        add("파일 선택해 담기…", #selector(chooseFiles), to: menu).isEnabled = model.session != nil
        add("보관함 파일 AirDrop…", #selector(shareTray), to: menu).isEnabled = model.canShare
        if !files.isEmpty {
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

    @objc private func showSettings() {
        if settingsWindow == nil {
            let view = HostSettingsView(model: model, refreshDrop: { [weak self] in self?.notch.refresh() })
            let controller = NSHostingController(rootView: view)
            let window = NSWindow(contentViewController: controller)
            window.title = "Dynamic Continent 설정"
            window.styleMask = [.titled, .closable, .miniaturizable]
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

    @objc private func toggleTimer() {
        if let end = timerEnd, end > Date.now {
            clearTimer()
            notch.showFeedback("타이머를 취소했습니다.")
        } else {
            UserDefaults.standard.set(Date.now.addingTimeInterval(300), forKey: timerKey)
            restoreTimer()
        }
    }

    @objc private func restoreTimer() {
        focusTimer?.invalidate()
        focusTimer = nil
        guard let end = timerEnd else { notch.setTimerEnd(nil); return }
        guard end > Date.now else {
            clearTimer()
            notch.showFeedback("5분 타이머가 끝났습니다.")
            return
        }
        notch.setTimerEnd(end)
        let timer = Timer(fireAt: end, interval: 0, target: self, selector: #selector(restoreTimer), userInfo: nil, repeats: false)
        RunLoop.main.add(timer, forMode: .common)
        focusTimer = timer
    }

    private func clearTimer() {
        focusTimer?.invalidate()
        focusTimer = nil
        UserDefaults.standard.removeObject(forKey: timerKey)
        notch.setTimerEnd(nil)
    }
}
