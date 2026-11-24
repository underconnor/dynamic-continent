import AppKit
import IslandCore
import Observation
import SwiftUI

@MainActor
@Observable
final class HostSessionModel {
    let store: SessionStore
    var session: ShareSession?
    var storageError: String? { nil }

    init(store: SessionStore) {
        self.store = store
        session = store.session
    }

    func shelfFileSource(_ id: UUID) throws -> (vault: FileVault, file: SessionFile) {
        guard let file = session?.files.first(where: { $0.id == id }) else { throw FileVaultError.unavailable }
        return (store.vault, file)
    }

    func remove(_ id: UUID) throws {
        try store.remove([id])
        session = store.session
    }
}

@MainActor
private final class OffscreenWindow: NSWindow {
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }
}

@main
@MainActor
private enum ShelfPackingListChecks {
    static func main() {
        guard Bundle.main.bundleIdentifier?.hasPrefix("kr.flyjung.DynamicContinent.QA.PackingList.") == true else {
            fatalError("Run QA/check-packing-list.sh.")
        }
        let app = NSApplication.shared
        app.setActivationPolicy(.prohibited)
        Task { @MainActor in
            do {
                try await run()
                exit(EXIT_SUCCESS)
            } catch {
                fatalError("Packing list fixture failed: \(error)")
            }
        }
        app.run()
    }

    private static func run() async throws {
        let args = CommandLine.arguments
        let output = args.count > 2 ? URL(fileURLWithPath: args[2], isDirectory: true) : nil
        let locale: DCLanguage = args[1] == "ko" ? .korean : .english
        UserDefaults.standard.setVolatileDomain([DCLanguage.defaultsKey: locale.rawValue], forName: UserDefaults.argumentDomain)
        let domain = Bundle.main.bundleIdentifier!
        let defaults = UserDefaults.standard
        defaults.removePersistentDomain(forName: domain)
        defer { defaults.removePersistentDomain(forName: domain) }
        precondition(!ShelfPackingListExperiment.isEnabled(in: defaults))
        defaults.set(true, forKey: ShelfPackingListExperiment.preferenceKey)
        precondition(ShelfPackingListExperiment.isEnabled(in: defaults))

        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: root) }
        let reportURL = root.appendingPathComponent("Project `notes`.pdf")
        let emptyURL = root.appendingPathComponent("Unlabeled")
        let missingURL = root.appendingPathComponent("File\n- [x] line.txt")
        let replacedURL = root.appendingPathComponent("Replaced.md")
        let payload = Data(repeating: 0x5a, count: 1427)
        try payload.write(to: reportURL)
        try Data().write(to: emptyURL)
        try Data([1]).write(to: missingURL)
        try Data([2]).write(to: replacedURL)
        let store = try SessionStore(directory: root.appendingPathComponent("store"))
        let result = try store.add([reportURL, emptyURL, missingURL, replacedURL])
        precondition(result.rejected.isEmpty && store.session.files.count == 4)
        try FileManager.default.removeItem(at: missingURL)
        try Data([3, 4, 5]).write(to: replacedURL, options: .atomic)

        let sources = store.session.files.map { ShelfPackingList.Source(file: $0, vault: store.vault) }
        let report = try ShelfPackingList.generate(from: sources)
        precondition(report.entries.map(\.bytes) == [1427, 0, nil, nil])
        precondition(report.entries.map(\.size) == [.known(1427), .known(0), .unavailable, .originalReplaced])
        precondition(report.entries.map(\.fileExtension) == ["PDF", "", "TXT", "MD"])
        precondition(report.verifiedBytes == 1427 && report.unavailableCount == 2)
        precondition(report.markdown.contains("Project `notes`.pdf") && report.markdown.contains("File⏎- [x] line.txt"))
        precondition(report.markdown.contains(DCText("원본이 바뀜")))
        precondition(ShelfPackingList.Entry.Size.downloadRequired.label == (locale == .korean ? "다운로드 필요" : "Download required"))
        precondition(report.markdown.components(separatedBy: "\n").filter { $0.hasPrefix("- [ ] ") }.count == 4)
        precondition(!report.markdown.contains(root.path))
        let originalBytes = try Data(contentsOf: reportURL)
        let replacementBytes = try Data(contentsOf: replacedURL)
        let empty = try ShelfPackingList.generate(from: [])
        let verified = try ShelfPackingList.generate(from: Array(sources.prefix(2)))
        precondition(verified.verifiedBytes == 1427 && verified.unavailableCount == 0)
        precondition(verified.summary.contains(DCText("총 크기 %@", ShelfPackingList.formatSize(1427))))
        precondition(originalBytes == payload && replacementBytes == Data([3, 4, 5]))
        precondition(empty.entries.isEmpty)
        let cancelled = Task { try ShelfPackingList.generate(from: sources) }
        cancelled.cancel()
        guard case .failure(let error) = await cancelled.result, error is CancellationError else {
            fatalError("Cancelled metadata operation should not create a report")
        }
        print("PASS opt-in default, verified file sizes, zero-byte handling, inaccessible/replaced originals, Markdown newline and backtick safety, no paths, source contents and cancellation")

        let fixtureBoard = NSPasteboard.withUniqueName()
        defer { fixtureBoard.releaseGlobally() }
        let model = HostSessionModel(store: store)
        model.session = nil
        let host = NSHostingView(rootView: ShelfPackingListView(model: model, pasteboard: fixtureBoard)
            .environment(\.accessibilityEnabled, true)
            .background(Color(nsColor: .windowBackgroundColor)))
        let window = OffscreenWindow(contentRect: CGRect(x: 50_000, y: 0, width: 396, height: 309),
                                     styleMask: [.borderless], backing: .buffered, defer: false)
        window.contentView = host
        window.appearance = NSAppearance(named: .aqua)
        window.backgroundColor = .windowBackgroundColor
        window.orderBack(nil)
        defer { window.orderOut(nil) }
        precondition(NSScreen.screens.allSatisfy { !$0.frame.intersects(window.frame) })
        let buildName = DCText("체크리스트 만들기")
        let copyName = DCText("Markdown 복사")
        let changed = DCText("보관함이 바뀌었습니다. 체크리스트를 다시 만드세요.")
        await eventually("Empty checklist state appeared") { names(in: host).contains(DCText("보관함이 비어 있습니다")) }
        precondition(!buttonEnabled(buildName, in: host))
        try capture(host, output: output, name: "\(locale.languageCode)-checklist-empty")
        model.session = store.session
        await eventually("Build button became enabled") { buttonEnabled(buildName, in: host) }
        precondition(fixtureBoard.string(forType: .string) == nil)
        press(buildName, in: host)
        await eventually("Generated checklist appeared") {
            names(in: host).contains(report.summary) && buttonEnabled(copyName, in: host)
        }
        try await Task.sleep(for: .milliseconds(120))
        try capture(host, output: output, name: "\(locale.languageCode)-checklist")
        press(copyName, in: host)
        await eventually("Exact Markdown copied to fixture-owned board") { fixtureBoard.string(forType: .string) == report.markdown }
        try model.remove(sources[0].file.id)
        await eventually("Tray change offers a rebuild") { names(in: host).contains(changed) }
        precondition(!buttonEnabled(copyName, in: host))
        precondition(fixtureBoard.string(forType: .string) == report.markdown)
        try capture(host, output: output, name: "\(locale.languageCode)-checklist-stale")
        press(DCText("다시 만들기"), in: host)
        let rebuilt = try ShelfPackingList.generate(from: Array(sources.dropFirst()))
        await eventually("Rebuild includes current tray files") {
            names(in: host).contains(rebuilt.summary) && buttonEnabled(copyName, in: host)
        }
        press(copyName, in: host)
        await eventually("Updated Markdown copied") { fixtureBoard.string(forType: .string) == rebuilt.markdown }
        print("PASS \(locale.languageCode): actual empty state, generation, replacement status, Markdown copy, stale notice, and rebuild")
    }

    private static func capture(_ view: NSView, output: URL?, name: String) throws {
        guard let output else { return }
        view.layoutSubtreeIfNeeded()
        view.displayIfNeeded()
        CATransaction.flush()
        let image = view.bitmapImageRepForCachingDisplay(in: view.bounds)!
        view.cacheDisplay(in: view.bounds, to: image)
        try image.representation(using: .png, properties: [:])!.write(to: output.appendingPathComponent("\(name).png"))
    }

    private static func elements(_ element: NSObject, depth: Int = 0) -> [NSObject] {
        guard depth < 15 else { return [] }
        var children = attribute(#selector(NSAccessibilityProtocol.accessibilityChildren), of: element) as? [NSObject] ?? []
        if children.isEmpty {
            children = attribute(#selector(NSAccessibilityProtocol.accessibilityChildrenInNavigationOrder), of: element) as? [NSObject] ?? []
        }
        if children.isEmpty, let scroll = element as? NSScrollView, let view = scroll.documentView {
            children = [view]
        }
        return [element] + children.flatMap { elements($0, depth: depth + 1) }
    }

    private static func labels(_ element: NSObject) -> [String] {
        [#selector(NSAccessibilityProtocol.accessibilityLabel), #selector(NSAccessibilityProtocol.accessibilityTitle),
         #selector(NSAccessibilityProtocol.accessibilityValue)]
            .compactMap { attribute($0, of: element) as? String }
    }

    private static func names(in view: NSView) -> [String] { elements(view).flatMap(labels) }

    private static func attribute(_ selector: Selector, of element: NSObject) -> Any? {
        element.responds(to: selector) ? element.perform(selector)?.takeUnretainedValue() : nil
    }

    private static func button(named name: String, in root: NSView) -> NSObject? {
        elements(root).first { element in
            attribute(#selector(NSAccessibilityProtocol.accessibilityRole), of: element) as? String == NSAccessibility.Role.button.rawValue
                && labels(element).contains(name)
        }
    }

    private static func buttonEnabled(_ name: String, in view: NSView) -> Bool {
        let target: AnyObject? = button(named: name, in: view)
        return target?.isAccessibilityEnabled?() == true
    }

    private static func press(_ name: String, in view: NSView) {
        guard let node = button(named: name, in: view) else { fatalError("No fixture button \(name)") }
        let action: AnyObject = node
        precondition(action.accessibilityPerformPress?() == true, "Could not press fixture button \(name)")
    }

    private static func eventually(_ description: String, _ condition: () -> Bool) async {
        for _ in 0..<100 {
            if condition() { return }
            try? await Task.sleep(for: .milliseconds(24))
        }
        fatalError(description)
    }
}
