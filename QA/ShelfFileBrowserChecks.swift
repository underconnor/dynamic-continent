import AppKit
import Darwin
import IslandCore
import Observation
import QuickLookUI
import SwiftUI

@MainActor
@Observable
final class HostSessionModel {
    private let store: SessionStore
    private(set) var session: ShareSession?
    var feedback: String?
    var storageError: String? { nil }
    var canShare: Bool { session?.files.isEmpty == false }
    static var staleSelectionMessage: String { "Fixture selection changed" }

    init(store: SessionStore) {
        self.store = store
        session = store.session
    }

    func add(_ urls: [URL]) throws {
        try store.add(urls)
        session = store.session
    }

    func remove(_ ids: Set<UUID>) {
        try! store.remove(ids)
        session = store.session
    }

    func shelfFileSource(_ id: UUID) throws -> (vault: FileVault, file: SessionFile) {
        guard let file = session?.files.first(where: { $0.id == id }) else { throw FileVaultError.unavailable }
        return (store.vault, file)
    }

    func revealOriginal(_ id: UUID) throws {
        let (vault, file) = try shelfFileSource(id)
        try vault.withOriginalURL(of: file) { _ in }
    }
}

@MainActor
@Observable
private final class FixturePresentation {
    var mounted = true
    var isPresented = true
    @ObservationIgnored weak var window: NSWindow?
    @ObservationIgnored var sizes: [CGSize] = []
    @ObservationIgnored var shares: [Set<UUID>?] = []

    func resize(_ size: CGSize) {
        sizes.append(size)
        Task { @MainActor [weak self] in
            guard let self, let window, let height = sizes.last?.height else { return }
            guard let current = window.contentView?.bounds.size else { return }
            if current.height != height { window.setContentSize(CGSize(width: current.width, height: height)) }
        }
    }
}

private struct FixtureRoot: View {
    let model: HostSessionModel
    let presentation: FixturePresentation

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Button("Island Back") {}
                Text(DCText("파일 보관함"))
                Spacer()
            }
            .frame(height: 38)
            if presentation.mounted {
                ShelfFileBrowser(model: model, chooseFiles: {}, share: { presentation.shares.append($0) },
                                 convertImage: { _, _, _ in }, embedded: true, isPresented: presentation.isPresented,
                                 onEmbeddedSizeChange: presentation.resize)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .environment(\.accessibilityEnabled, true)
    }
}

private final class OffscreenFileBrowserWindow: NSWindow {
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }
}

@main @MainActor
private enum ShelfFileBrowserChecks {
    static func main() {
        precondition(Bundle.main.bundleIdentifier == "kr.flyjung.DynamicContinent.QA.EmbeddedFileBrowser")
        let app = NSApplication.shared
        app.setActivationPolicy(.prohibited)
        Task { @MainActor in
            do {
                try await run()
                exit(EXIT_SUCCESS)
            } catch {
                FileHandle.standardError.write(Data("Embedded file browser fixture: \(error)\n".utf8))
                exit(EXIT_FAILURE)
            }
        }
        app.run()
    }

    private static func run() async throws {
        let language: DCLanguage = CommandLine.arguments[1] == "ko" ? .korean : .english
        UserDefaults.standard.setVolatileDomain([DCLanguage.defaultsKey: language.rawValue],
                                                forName: UserDefaults.argumentDomain)
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        let storage = root.appendingPathComponent("store", isDirectory: true)
        let staging = storage.appendingPathComponent("Staging", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: root) }
        let sources = try (1...7).map { index in
            let file = root.appendingPathComponent("file-\(index).txt")
            try Data("Embedded Quick Look fixture \(index)\n".utf8).write(to: file)
            return file
        }
        let store = try SessionStore(directory: storage)
        let model = HostSessionModel(store: store)
        await checkTopAlignment(of: model)
        let presentation = FixturePresentation()
        let host = NSHostingView(rootView: FixtureRoot(model: model, presentation: presentation))
        let width: CGFloat = 344
        let window = OffscreenFileBrowserWindow(contentRect: CGRect(x: 50_000, y: 0, width: width, height: 350),
                                                styleMask: [.borderless], backing: .buffered, defer: false)
        presentation.window = window
        let canvas = NSView(frame: CGRect(x: 0, y: 0, width: width, height: 350))
        window.contentView = canvas
        canvas.addSubview(host)
        host.frame = canvas.bounds
        host.autoresizingMask = [.width, .height]
        window.orderBack(nil)
        defer { window.orderOut(nil) }
        precondition(NSScreen.screens.allSatisfy { !$0.frame.intersects(window.frame) })
        let title = DCText("파일 보관함")
        let filesButton = DCText("파일 목록")
        let selectedButton = language == .korean ? "선택 AirDrop…" : "AirDrop Selected…"
        let allButton = language == .korean ? "전체 AirDrop…" : "AirDrop All…"

        await expectSize(fileCount: 0, presentation: presentation)
        precondition(nodes(labeled: title, in: host).count == 1 && nodes(labeled: "Island Back", in: host).count == 1)
        precondition(nodes(labeled: selectedButton, in: host).isEmpty && nodes(labeled: allButton, in: host).isEmpty)
        precondition(ShelfFileBrowser.embeddedSize(fileCount: 0) == CGSize(width: 400, height: 108))
        try model.add(Array(sources.prefix(3)))
        await expectSize(fileCount: 3, presentation: presentation)
        precondition(enabled(allButton, in: host) && !enabled(selectedButton, in: host))
        guard let list = views(in: host).compactMap({ $0 as? NSScrollView }).first else {
            fatalError("Embedded list has no native scroll view")
        }
        precondition(abs(list.frame.width - (width - 40)) <= 1)
        precondition(abs(list.frame.height - 98) <= 1)
        precondition(nodes(labeled: title, in: host).count == 1)
        print("PASS \(language.languageCode): 108pt empty, 212pt with 3 files, and width supplied by the same host.")

        clickRow(0, control: .selection, in: host)
        let countOne = language == .korean ? "선택 1개" : "Selected: 1"
        await eventually("selected first row") { !nodes(labeled: countOne, in: host).isEmpty }
        clickRow(2, control: .selection, in: host)
        let countTwo = language == .korean ? "선택 2개" : "Selected: 2"
        await eventually("selected third row") { !nodes(labeled: countTwo, in: host).isEmpty }
        let ids = Set([store.session.files[0].id, store.session.files[2].id])
        clickRow(0, control: .preview, in: host)
        await expectPreview(in: host, staging: staging)
        await expectSize(fileCount: 3, preview: true, presentation: presentation)
        precondition(nodes(labeled: title, in: host).count == 1 && nodes(labeled: "Island Back", in: host).count == 1)
        precondition(nodes(labeled: filesButton, in: host).count == 1)
        press(filesButton, in: host)
        await expectSize(fileCount: 3, presentation: presentation)
        await eventually("return from preview released its file") { stagedFiles(in: staging).isEmpty }
        press(selectedButton, in: host)
        press(allButton, in: host)
        precondition(presentation.shares == [ids, nil])

        clickRow(0, control: .preview, in: host)
        await expectPreview(in: host, staging: staging)
        presentation.isPresented = false
        await eventually("hidden retained detail released preview") { stagedFiles(in: staging).isEmpty }
        presentation.isPresented = true
        await expectSize(fileCount: 3, presentation: presentation)
        precondition(!enabled(selectedButton, in: host))
        clickRow(0, control: .preview, in: host)
        await expectPreview(in: host, staging: staging)
        presentation.mounted = false
        await eventually("removing the detail released preview") { stagedFiles(in: staging).isEmpty }
        presentation.mounted = true
        await eventually("remount showed list") { enabled(allButton, in: host) }
        clickRow(0, control: .preview, in: host)
        await expectPreview(in: host, staging: staging)
        host.removeFromSuperview()
        await eventually("detaching a retained hosting view released preview") { stagedFiles(in: staging).isEmpty }
        canvas.addSubview(host)
        host.frame = canvas.bounds
        await eventually("reattaching the host showed list") { enabled(allButton, in: host) }

        let lock = open(staging.appendingPathComponent(".copy.lock").path, O_RDWR | O_CLOEXEC)
        precondition(lock >= 0)
        defer { close(lock) }
        precondition(flock(lock, LOCK_EX) == 0)
        clickRow(0, control: .preview, in: host)
        await eventually("waiting preview showed progress") {
            !nodes(labeled: DCText("미리보기 준비 중…"), in: host).isEmpty
        }
        presentation.isPresented = false
        await eventually("waiting preview disappeared before unlock") { nodes(labeled: filesButton, in: host).isEmpty }
        precondition(flock(lock, LOCK_UN) == 0)
        presentation.isPresented = true
        await eventually("reopened without a pending preview") { enabled(allButton, in: host) }
        precondition(stagedFiles(in: staging).isEmpty)

        try model.add(Array(sources.dropFirst(3)))
        await expectSize(fileCount: 7, presentation: presentation)
        precondition(ShelfFileBrowser.embeddedSize(fileCount: 7) == CGSize(width: 400, height: 278))
        precondition(ShelfFileBrowser.embeddedSize(fileCount: 100) == ShelfFileBrowser.embeddedSize(fileCount: 7))
        model.feedback = "A temporary feedback message"
        await eventually("feedback requested additional height") { presentation.sizes.last?.height ?? 0 > 278 }
        model.feedback = nil
        await expectSize(fileCount: 7, presentation: presentation)
        try await checkFilePromise(store: store, source: sources[0], root: root, staging: staging)
        print("PASS \(language.languageCode): preview return/close, exact share callbacks, five-row cap, measured feedback, and file promise.")
    }

    private static func checkFilePromise(store: SessionStore, source: URL, root: URL, staging: URL) async throws {
        let file = store.session.files[0]
        // A cancelled drag never requests the promise, so creating a provider alone stages nothing.
        do {
            let unused = ShelfFilePromise(vault: store.vault, file: file, name: file.name).provider()
            precondition(unused.delegate != nil && stagedFiles(in: staging).isEmpty)
        }
        let provider = ShelfFilePromise(vault: store.vault, file: file, name: file.name).provider()
        let output = root.appendingPathComponent("exported.txt")
        try await fulfill(provider, to: output)
        let actual = try Data(contentsOf: output)
        let expected = try Data(contentsOf: source)
        precondition(actual == expected && stagedFiles(in: staging).isEmpty)
        do {
            try await fulfill(provider, to: output)
            fatalError("A promised export replaced an existing target")
        } catch let error as POSIXError {
            precondition(error.code == .EEXIST)
        }
        let moved = root.appendingPathComponent("fixture-original.txt")
        try FileManager.default.moveItem(at: source, to: moved)
        try Data("A different file\n".utf8).write(to: source)
        do {
            try await fulfill(provider, to: root.appendingPathComponent("wrong.txt"))
            fatalError("A file promise exported a replacement")
        } catch let error as FileVaultError {
            precondition(error == .replacedFile)
        }
        precondition(stagedFiles(in: staging).isEmpty)
    }

    private static func fulfill(_ provider: NSFilePromiseProvider, to destination: URL) async throws {
        guard let delegate = provider.delegate else { fatalError("File promise delegate was released") }
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            delegate.filePromiseProvider(provider, writePromiseTo: destination) { error in
                if let error { continuation.resume(throwing: error) }
                else { continuation.resume() }
            }
        }
    }

    private static func expectSize(fileCount: Int, preview: Bool = false, presentation: FixturePresentation) async {
        let size = ShelfFileBrowser.embeddedSize(fileCount: fileCount, isPreviewing: preview)
        await eventually("expected \(size); reported \(presentation.sizes.last as Any), window \(presentation.window?.frame as Any)") {
            let appliedHeight = presentation.window?.contentView?.bounds.height
            return presentation.sizes.last == size && appliedHeight == size.height
        }
        // AppKit commits the embedded scroll view's hit regions after the frame resize.
        // Mouse input normally arrives on a later event turn, after that update.
        presentation.window?.displayIfNeeded()
        try? await Task.sleep(for: .milliseconds(45))
    }

    private static func checkTopAlignment(of model: HostSessionModel) async {
        let browser = ShelfFileBrowser(model: model, chooseFiles: {}, share: { _ in },
                                       convertImage: { _, _, _ in }, embedded: true)
        let host = NSHostingView(rootView: browser.environment(\.accessibilityEnabled, true))
        let window = OffscreenFileBrowserWindow(contentRect: CGRect(x: 50_000, y: 0, width: 376, height: 100),
                                                styleMask: [.borderless], backing: .buffered, defer: false)
        window.contentView = host
        window.orderBack(nil)
        defer { window.orderOut(nil) }
        for height: CGFloat in [100, 220] {
            window.setContentSize(CGSize(width: 376, height: height))
            await eventually("file actions start at the top of both short and tall detail viewports") {
                host.layoutSubtreeIfNeeded()
                let add: AnyObject? = nodes(labeled: DCText("파일 담기…"), in: host, role: .button).first
                guard let rect = add?.accessibilityFrame?(), !rect.isEmpty else { return false }
                return (26...38).contains(window.frame.maxY - rect.maxY)
            }
        }
        print("PASS empty tray starts at the top at both heights")
    }

    private static func expectPreview(in host: NSView, staging: URL) async {
        await eventually("Quick Look opened a single private staged copy") {
            let staged = stagedFiles(in: staging)
            guard staged.count == 1, let preview = views(in: host).compactMap({ $0 as? QLPreviewView }).first
            else { return false }
            return preview.previewItem?.previewItemURL?.resolvingSymlinksInPath() == staged[0].resolvingSymlinksInPath()
        }
    }

    private static func stagedFiles(in root: URL) -> [URL] {
        guard let items = FileManager.default.enumerator(at: root, includingPropertiesForKeys: [.isRegularFileKey])
        else { return [] }
        return items.compactMap { $0 as? URL }.filter { url in
            url.lastPathComponent != ".copy.lock"
                && (try? url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true
        }
    }

    private static func views(in root: NSView) -> [NSView] {
        [root] + root.subviews.flatMap { views(in: $0) }
    }

    private static func elements(in root: NSObject, depth: Int = 0) -> [NSObject] {
        guard depth < 18 else { return [] }
        var children = attribute(#selector(NSAccessibilityProtocol.accessibilityChildren), root) as? [NSObject] ?? []
        if children.isEmpty {
            children = attribute(#selector(NSAccessibilityProtocol.accessibilityChildrenInNavigationOrder), root)
                as? [NSObject] ?? []
        }
        if let scroll = root as? NSScrollView, let document = scroll.documentView,
           !children.contains(where: { $0 === document }) {
            children.append(document)
        }
        return [root] + children.flatMap { elements(in: $0, depth: depth + 1) }
    }

    private static func nodes(labeled label: String, in root: NSView,
                              role: NSAccessibility.Role? = nil) -> [NSObject] {
        elements(in: root).filter { item in
            let names = [#selector(NSAccessibilityProtocol.accessibilityLabel),
                         #selector(NSAccessibilityProtocol.accessibilityTitle),
                         #selector(NSAccessibilityProtocol.accessibilityValue)]
                .compactMap { attribute($0, item) as? String }
            return names.contains(label) && (role.map {
                attribute(#selector(NSAccessibilityProtocol.accessibilityRole), item) as? String == $0.rawValue
            } ?? true)
        }
    }

    private static func attribute(_ key: Selector, _ item: NSObject) -> Any? {
        item.responds(to: key) ? item.perform(key)?.takeUnretainedValue() : nil
    }

    private static func enabled(_ label: String, in root: NSView) -> Bool {
        let action: AnyObject? = nodes(labeled: label, in: root, role: .button).first
        return action?.isAccessibilityEnabled?() == true
    }

    private static func press(_ label: String, role: NSAccessibility.Role = .button, in root: NSView) {
        let matches = nodes(labeled: label, in: root, role: role)
        guard matches.count == 1, let item = matches.first else {
            fatalError("Expected one fixture control \(label), got \(matches.count)")
        }
        let action: AnyObject = item
        precondition(action.accessibilityPerformPress?() == true, "Could not press fixture control \(label)")
    }

    private enum RowControl { case selection, preview }

    private static func clickRow(_ index: Int, control: RowControl, in host: NSView) {
        guard let window = host.window,
              let list = views(in: host).compactMap({ $0 as? NSScrollView }).first else {
            fatalError("Cannot click a row outside the fixture's list")
        }
        precondition(NSScreen.screens.allSatisfy { !$0.frame.intersects(window.frame) })
        let clip = list.contentView
        let offset = CGFloat(index) * 33 + 16
        let x = control == .selection ? clip.bounds.minX + 8 : clip.bounds.maxX - 112.5
        let y = clip.isFlipped ? clip.bounds.minY + offset : clip.bounds.maxY - offset
        let point = clip.convert(NSPoint(x: x, y: y), to: nil)
        for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
            let event = NSEvent.mouseEvent(with: type, location: point, modifierFlags: [],
                                           timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                                           context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!
            NSApp.postEvent(event, atStart: false)
        }
    }

    private static func eventually(_ description: @autoclosure () -> String, _ condition: () -> Bool) async {
        for _ in 0..<100 {
            if condition() { return }
            try? await Task.sleep(for: .milliseconds(24))
        }
        fatalError(description())
    }
}
