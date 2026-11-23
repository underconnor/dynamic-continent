import AppKit
import IslandCore
import SwiftUI

@main
@MainActor
enum DynamicContinentApp {
    static func main() {
        let app = NSApplication.shared
        let delegate = HostAppDelegate()
        app.delegate = delegate
        app.run()
        withExtendedLifetime(delegate) {}
    }
}

@MainActor
final class HostAppDelegate: NSObject, NSApplicationDelegate, NSMenuItemValidation {
    private let model = HostSessionModel()
    private var sessionWindow: NSWindow?
    private var lastOpen: (link: SessionLink, time: ContinuousClock.Instant)?

    override init() {
        super.init()
        FinderInputBridge.install { [weak self] urls in
            guard let self else { return "공유 세션을 열 수 없습니다." }
            return model.add(urls)
        }
    }

    func applicationWillFinishLaunching(_ notification: Notification) {
        installMenu()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        FinderInputBridge.activate()
        #if NATIVE_ACTIVITY
        NativeSessionActionDispatcher.shared.register { [weak self] url in
            guard let self else { throw NativeSessionActionError.hostUnavailable }
            try performNativeSessionAction(url)
        }
        #endif
    }

    func applicationOpenUntitledFile(_ sender: NSApplication) -> Bool {
        showSession()
        return true
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !flag { showSession() }
        return false
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        for url in urls {
            guard let link = HostSessionActionRouting.externalOpen(url, session: model.session) else { continue }
            let now = ContinuousClock.now
            if let lastOpen, lastOpen.link == link, lastOpen.time.duration(to: now) < .seconds(1) { continue }
            lastOpen = (link, now)
            showSession()
        }
    }

    #if NATIVE_ACTIVITY
    private func performNativeSessionAction(_ url: URL) throws {
        let link = try HostSessionActionRouting.nativeAction(url, session: model.session)
        switch link.action {
        case .open:
            throw NativeSessionActionError.invalidRequest
        case .share:
            showSession()
            try HostSessionActionRouting.requireCurrent(link, session: model.session)
            model.share(from: sessionWindow)
            guard model.session?.attempt != nil else { throw NativeSessionActionError.operationFailed }
        case .close:
            model.setActivityHidden(true)
            guard model.session?.activityHidden == true else { throw NativeSessionActionError.operationFailed }
        }
    }
    #endif

    @objc private func showSession() {
        let window: NSWindow
        if let sessionWindow {
            window = sessionWindow
        } else {
            let view = HostSessionView(model: model, add: { [weak self] in self?.chooseFiles() },
                                       share: { [weak self] in self?.shareFromWindow() })
            let hosting = NSHostingController(rootView: view)
            window = NSWindow(contentViewController: hosting)
            window.title = "Dynamic Continent"
            window.setContentSize(NSSize(width: 620, height: 460))
            window.contentMinSize = NSSize(width: 420, height: 330)
            window.isReleasedWhenClosed = false
            window.center()
            window.setFrameAutosaveName("ShareSession")
            sessionWindow = window
        }
        window.makeKeyAndOrderFront(nil)
        NSApplication.shared.activate()
    }

    @objc private func chooseFiles() {
        guard model.session != nil else { return }
        showSession()
        guard let sessionWindow, sessionWindow.attachedSheet == nil else { return }
        let panel = NSOpenPanel()
        panel.title = "공유할 파일 선택"
        panel.prompt = "추가"
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = true
        panel.resolvesAliases = false
        panel.beginSheetModal(for: sessionWindow) { [weak self] response in
            if response == .OK { self?.model.add(panel.urls) }
        }
    }

    @objc private func shareFromWindow() {
        guard model.canShare else { return }
        showSession()
        model.share(from: sessionWindow)
    }

    @objc private func purgePreviousStages() {
        guard model.canPurgePreviousStages else { return }
        showSession()
        guard let sessionWindow, sessionWindow.attachedSheet == nil else { return }
        let alert = NSAlert()
        alert.messageText = "이전 AirDrop 임시 사본을 정리할까요?"
        alert.informativeText = "이전 실행의 결과 미확인 임시 사본을 지웁니다. 해당 전송이 끝났는지 확인한 뒤 정리하세요."
        alert.addButton(withTitle: "정리")
        alert.addButton(withTitle: "취소")
        alert.beginSheetModal(for: sessionWindow) { [weak self] response in
            if response == .alertFirstButtonReturn { self?.model.purgePreviousStages() }
        }
    }

    func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
        switch menuItem.action {
        case #selector(chooseFiles): model.session != nil
        case #selector(shareFromWindow): model.canShare
        case #selector(purgePreviousStages): model.canPurgePreviousStages
        default: true
        }
    }

    private func installMenu() {
        let menu = NSMenu()
        let app = NSMenu(title: "Dynamic Continent")
        app.addItem(withTitle: "Dynamic Continent 정보", action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)), keyEquivalent: "")
        app.addItem(.separator())
        let services = NSMenu(title: "서비스")
        let servicesItem = NSMenuItem(title: "서비스", action: nil, keyEquivalent: "")
        app.addItem(servicesItem)
        servicesItem.submenu = services
        NSApp.servicesMenu = services
        app.addItem(.separator())
        app.addItem(withTitle: "Dynamic Continent 가리기", action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
        app.addItem(withTitle: "Dynamic Continent 종료", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        menu.addSubmenu(app)

        let file = NSMenu(title: "파일")
        file.addItem(withTitle: "공유 목록 열기", action: #selector(showSession), keyEquivalent: "0").target = self
        file.addItem(withTitle: "파일 추가…", action: #selector(chooseFiles), keyEquivalent: "o").target = self
        file.addItem(withTitle: "AirDrop…", action: #selector(shareFromWindow), keyEquivalent: "").target = self
        file.addItem(withTitle: "이전 AirDrop 임시 사본 정리…",
                     action: #selector(purgePreviousStages), keyEquivalent: "").target = self
        file.addItem(.separator())
        file.addItem(withTitle: "윈도우 닫기", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        menu.addSubmenu(file)

        let window = NSMenu(title: "윈도우")
        window.addItem(withTitle: "최소화", action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")
        window.addItem(withTitle: "모두 앞으로 가져오기", action: #selector(NSApplication.arrangeInFront(_:)), keyEquivalent: "")
        menu.addSubmenu(window)
        NSApp.windowsMenu = window
        NSApp.mainMenu = menu
    }
}

@MainActor
private extension NSMenu {
    func addSubmenu(_ submenu: NSMenu) {
        let item = NSMenuItem(title: submenu.title, action: nil, keyEquivalent: "")
        addItem(item)
        item.submenu = submenu
    }
}
