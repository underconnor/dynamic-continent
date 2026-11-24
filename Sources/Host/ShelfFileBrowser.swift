import AppKit
import IslandCore
import QuickLookUI
import SwiftUI
import UniformTypeIdentifiers

struct ShelfFileBrowser: View {
    let model: HostSessionModel
    let chooseFiles: () -> Void
    let share: (Set<UUID>?) -> Void
    let convertImage: (SessionFile, ShelfFileSnapshot, ShelfImageFormat) -> Void
    private let embedded: Bool
    private let isPresented: Bool
    private let onEmbeddedSizeChange: (CGSize) -> Void
    @Environment(\.controlSize) private var controlSize
    @State private var selectedFileIDs: Set<UUID> = []
    @State private var previewFile: SessionFile?
    @State private var previewLease: ShelfPreviewLease?
    @State private var canConvertImage = false
    @State private var previewTask: Task<Void, Never>?
    @State private var message: String?
    @State private var copyingForFinder = false

    init(model: HostSessionModel, chooseFiles: @escaping () -> Void, share: @escaping (Set<UUID>?) -> Void,
         convertImage: @escaping (SessionFile, ShelfFileSnapshot, ShelfImageFormat) -> Void,
         embedded: Bool = false, isPresented: Bool = true,
         onEmbeddedSizeChange: @escaping (CGSize) -> Void = { _ in }) {
        self.model = model
        self.chooseFiles = chooseFiles
        self.share = share
        self.convertImage = convertImage
        self.embedded = embedded
        self.isPresented = isPresented
        self.onEmbeddedSizeChange = onEmbeddedSizeChange
    }

    /// Initial full island size, including the common header and both vertical insets.
    static func embeddedSize(fileCount: Int, isPreviewing: Bool = false) -> CGSize {
        let bodyHeight: CGFloat
        if isPreviewing {
            bodyHeight = EmbeddedLayout.previewHeight + EmbeddedLayout.controlHeight + EmbeddedLayout.spacing
        } else if fileCount <= 0 {
            bodyHeight = EmbeddedLayout.emptyHeight + EmbeddedLayout.controlHeight + EmbeddedLayout.spacing
        } else {
            bodyHeight = EmbeddedLayout.statusHeight + EmbeddedLayout.listHeight(fileCount)
                + EmbeddedLayout.controlHeight + 2 * EmbeddedLayout.spacing
        }
        return EmbeddedLayout.fullSize(bodyHeight: bodyHeight)
    }

    var body: some View {
        Group {
            if isPresented {
                if embedded {
                    content
                        .padding(.horizontal, 6)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .fixedSize(horizontal: false, vertical: true)
                        .onGeometryChange(for: CGFloat.self) { ceil($0.size.height) } action: { height in
                            guard height > 0 else { return }
                            onEmbeddedSizeChange(EmbeddedLayout.fullSize(bodyHeight: height))
                        }
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                        .background { dismissalObserver }
                } else {
                    content
                        .padding(14)
                        .frame(width: 410)
                        .background { dismissalObserver }
                }
            }
        }
        .onChange(of: isPresented) { _, presented in
            if !presented { closeBrowser() }
        }
        .onDisappear { closeBrowser() }
        .onChange(of: model.session?.files.map(\.id) ?? []) { _, ids in
            // Invalidate the entire selection when a selected row disappears.
            guard !selectedFileIDs.isSubset(of: ids) else { return }
            selectedFileIDs.removeAll()
            message = HostSessionModel.staleSelectionMessage
        }
    }

    private var content: some View {
        VStack(alignment: .leading, spacing: embedded ? EmbeddedLayout.spacing : 12) {
            if let previewFile {
                preview(previewFile)
            } else {
                browser
            }
        }
    }

    private var dismissalObserver: some View {
        ShelfBrowserDismissal(embedded: embedded, onClose: closeBrowser)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }

    private var browser: some View {
        let files = model.session?.files ?? []
        let filesByName = Dictionary(grouping: files, by: \.name)
        let korean = DCLanguage.current.languageCode == "ko"
        let selectedCount = selectedFileIDs.count
        let selectionLabel = korean ? "선택 \(selectedCount)개" : "Selected: \(selectedCount)"
        return Group {
            if !embedded || !files.isEmpty {
                HStack {
                    if !embedded {
                        Label(DCText("파일 보관함"), systemImage: "tray").font(.headline)
                        Spacer()
                    }
                    Text(selectedCount == 0 ? DCText("파일 %d개", files.count) : selectionLabel)
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                    if embedded { Spacer() }
                    if !selectedFileIDs.isEmpty {
                        Button(korean ? "선택 해제" : "Clear Selection") { selectedFileIDs.removeAll() }
                            .controlSize(.small)
                    }
                }
                .frame(height: embedded ? EmbeddedLayout.statusHeight : nil)
            }

            if files.isEmpty {
                Text(DCText("보관함이 비어 있습니다"))
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, minHeight: embedded ? EmbeddedLayout.emptyHeight : 48,
                           alignment: embedded ? .leading : .center)
            } else {
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(files) { file in
                            row(file, showsFolder: filesByName[file.name, default: []].count > 1)
                            if file.id != files.last?.id {
                                Divider().frame(height: embedded ? EmbeddedLayout.dividerHeight : nil)
                            }
                        }
                    }
                }
                .frame(height: embedded ? EmbeddedLayout.listHeight(files.count) : min(CGFloat(files.count) * 39, 234))
            }

            if let feedback = message ?? model.storageError ?? model.feedback {
                Text(feedback)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            if !embedded { Divider() }
            HStack(spacing: 8) {
                Button(action: chooseFiles) { Label(DCText("파일 담기…"), systemImage: "plus") }
                    .disabled(model.session == nil)
                Spacer(minLength: 0)
                if !embedded || !files.isEmpty {
                    Button(korean ? "전체 AirDrop…" : "AirDrop All…") { share(nil) }
                        .disabled(!model.canShare)
                    Button(korean ? "선택 AirDrop…" : "AirDrop Selected…") { shareSelectedFiles() }
                        .disabled(!model.canShare || selectedFileIDs.isEmpty)
                }
            }
            .controlSize(embedded ? .small : controlSize)
            .frame(height: embedded ? EmbeddedLayout.controlHeight : nil)
        }
    }

    private func row(_ file: SessionFile, showsFolder: Bool) -> some View {
        HStack(spacing: embedded ? 5 : 8) {
            Toggle(isOn: Binding(
                get: { selectedFileIDs.contains(file.id) },
                set: { selected in
                    message = nil
                    if selected { selectedFileIDs.insert(file.id) }
                    else { selectedFileIDs.remove(file.id) }
                }
            )) {
                Text(showsFolder ? "\(file.name), \(file.selectedFolder)" : file.name)
            }
            .toggleStyle(.checkbox)
            .labelsHidden()
            .overlay {
                if embedded && !selectedFileIDs.contains(file.id) {
                    RoundedRectangle(cornerRadius: 4, style: .continuous)
                        .strokeBorder(.secondary.opacity(0.75), lineWidth: 1)
                        .frame(width: 16, height: 16)
                        .accessibilityHidden(true)
                        .allowsHitTesting(false)
                }
            }
            HStack(spacing: 7) {
                Image(systemName: "line.3.horizontal")
                    .foregroundStyle(.tertiary)
                    .accessibilityHidden(true)
                Image(systemName: "doc")
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 1) {
                    Text(file.name)
                    if showsFolder {
                        Text(file.selectedFolder)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                }
                .lineLimit(1)
                .truncationMode(.middle)
                Spacer(minLength: 0)
            }
            .frame(maxWidth: .infinity, minHeight: embedded ? EmbeddedLayout.rowHeight : 38, alignment: .leading)
            .overlay {
                ShelfFileDragGrip {
                    try model.shelfFileSource(file.id)
                } onError: {
                    message = shelfFileMessage($0)
                }
                .accessibilityHidden(true)
            }
            .help([file.name, file.selectedFolder, DCText("Finder로 드래그해 복사")].joined(separator: "\n"))
            .layoutPriority(1)

            rowButton("eye", DCText("미리보기"), file: file) {
                message = nil
                previewFile = file
                previewTask = Task { await loadPreview(file) }
            }
            rowButton("folder", DCText("Finder에서 보기"), file: file) {
                message = nil
                do { try model.revealOriginal(file.id) }
                catch { message = shelfFileMessage(error) }
            }
            rowButton("document.on.document", DCText("파일 사본 복사"), file: file) {
                copyForFinder(file.id)
            }
            .disabled(copyingForFinder)
            rowButton("minus.circle", DCText("보관함에서 제거"), file: file) {
                message = nil
                model.remove([file.id])
            }
        }
        .frame(height: embedded ? EmbeddedLayout.rowHeight : nil)
        .padding(.trailing, 3)
    }

    private func rowButton(_ icon: String, _ title: String, file: SessionFile,
                           action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .frame(width: 27, height: 28)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(.secondary)
        .accessibilityLabel("\(file.name) \(title)")
        .help(title)
    }

    private func preview(_ file: SessionFile) -> some View {
        Group {
            HStack {
                Button(action: closePreview) {
                    if embedded { Text(DCText("파일 목록")) }
                    else { Label(DCText("파일 목록"), systemImage: "chevron.left") }
                }
                .controlSize(embedded ? .small : controlSize)
                .keyboardShortcut(.cancelAction)
                Text(previewLease?.snapshot?.url.lastPathComponent ?? file.name)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .font(embedded ? .subheadline.weight(.medium) : .headline)
                Spacer(minLength: 0)
                if previewLease != nil, canConvertImage {
                    Menu {
                        Button("PNG…") { convertPreview(file, as: .png) }
                        Button(DCText("JPEG (흰색 배경)…")) { convertPreview(file, as: .jpeg) }
                    } label: {
                        Label(DCText("이미지 변환"), systemImage: "arrow.triangle.2.circlepath")
                    }
                    .controlSize(.small)
                }
            }
            .frame(height: embedded ? EmbeddedLayout.controlHeight : nil)
            Group {
                if let previewLease {
                    ShelfQuickLook(lease: previewLease)
                        .id(ObjectIdentifier(previewLease))
                } else {
                    ProgressView(DCText("미리보기 준비 중…"))
                        .controlSize(.small)
                }
            }
            .frame(maxWidth: .infinity)
            .frame(height: embedded ? EmbeddedLayout.previewHeight : 258)
        }
    }

    private func loadPreview(_ file: SessionFile) async {
        guard !Task.isCancelled else { return }
        do {
            let (vault, source) = try model.shelfFileSource(file.id)
            let task = Task.detached(priority: .userInitiated) {
                let snapshot = try vault.shelfSnapshot(of: source)
                return (snapshot, ShelfImageConversion.canConvert(snapshot))
            }
            let (result, convertible) = try await withTaskCancellationHandler {
                try await task.value
            } onCancel: {
                task.cancel()
            }
            try Task.checkCancellation()
            guard previewFile?.id == file.id else { return }
            previewLease = ShelfPreviewLease(snapshot: result)
            canConvertImage = convertible
        } catch {
            guard !Task.isCancelled, previewFile?.id == file.id else { return }
            message = shelfFileMessage(error)
            closePreview()
        }
    }

    private func closePreview() {
        previewTask?.cancel()
        previewTask = nil
        previewFile = nil
        previewLease?.close()
        previewLease = nil
        canConvertImage = false
    }

    private func convertPreview(_ file: SessionFile, as format: ShelfImageFormat) {
        guard let snapshot = previewLease?.snapshot else { return }
        convertImage(file, snapshot, format)
    }

    private func closeBrowser() {
        closePreview()
        selectedFileIDs.removeAll()
        if embedded { message = nil }
    }

    private func shareSelectedFiles() {
        guard model.canShare, !selectedFileIDs.isEmpty else { return }
        share(selectedFileIDs)
    }

    private func copyForFinder(_ id: UUID) {
        let board = NSPasteboard.general
        let changeCount = board.changeCount
        do {
            let (vault, file) = try model.shelfFileSource(id)
            copyingForFinder = true
            message = nil
            Task {
                defer { copyingForFinder = false }
                do {
                    let snapshot = try await Task.detached(priority: .userInitiated) {
                        try vault.shelfClipboardCopy(of: file)
                    }.value
                    guard board.changeCount == changeCount else {
                        message = DCText("클립보드가 바뀌었습니다. 다시 복사하세요.")
                        return
                    }
                    message = ShelfFileClipboard.write(snapshot, to: board)
                        ? DCText("Finder에서 ⌘V로 사본을 붙여넣으세요.")
                        : DCText("파일 사본을 복사할 수 없습니다.")
                } catch {
                    message = shelfFileMessage(error)
                }
            }
        } catch {
            message = shelfFileMessage(error)
        }
    }
}

private enum EmbeddedLayout {
    static let spacing: CGFloat = 8
    static let rowHeight: CGFloat = 32
    static let dividerHeight: CGFloat = 1
    static let statusHeight: CGFloat = 20
    static let controlHeight: CGFloat = 24
    static let emptyHeight: CGFloat = 22
    static let previewHeight: CGFloat = 192

    static func listHeight(_ fileCount: Int) -> CGFloat {
        let rows = max(0, min(fileCount, 5))
        return CGFloat(rows) * rowHeight + CGFloat(max(0, rows - 1)) * dividerHeight
    }

    static func fullSize(bodyHeight: CGFloat) -> CGSize {
        CGSize(width: 400, height: bodyHeight + 54)
    }
}

@MainActor
private enum ShelfFileClipboard {
    static func write(_ snapshot: ShelfFileSnapshot, to board: NSPasteboard) -> Bool {
        board.clearContents()
        // NSURL's pasteboard writer supplies the normal file-access handoff.
        guard board.writeObjects([snapshot.url as NSURL]) else { return false }
        let ownership = board.changeCount
        Task {
            while board.changeCount == ownership {
                try? await Task.sleep(for: .seconds(1))
            }
            withExtendedLifetime(snapshot) {}
        }
        return true
    }
}

private struct ShelfBrowserDismissal: NSViewRepresentable {
    let embedded: Bool
    let onClose: () -> Void

    func makeNSView(context: Context) -> Observer {
        let view = Observer()
        view.watchesDetachment = embedded
        if !embedded {
            NotificationCenter.default.addObserver(
                view, selector: #selector(Observer.popoverClosed(_:)),
                name: NSPopover.didCloseNotification, object: nil
            )
        }
        return view
    }

    func updateNSView(_ view: Observer, context: Context) { view.onClose = onClose }

    static func dismantleNSView(_ view: Observer, coordinator: ()) {
        NotificationCenter.default.removeObserver(view)
        view.onClose = nil
    }

    final class Observer: NSView {
        var onClose: (() -> Void)?
        var watchesDetachment = false
        private var wasAttached = false

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            guard watchesDetachment else { return }
            if window != nil {
                wasAttached = true
            } else if wasAttached, let onClose {
                wasAttached = false
                // AppKit can remove a retained hosting view without changing its SwiftUI tree.
                Task { @MainActor [weak self] in
                    if self?.window == nil { onClose() }
                }
            }
        }

        @objc func popoverClosed(_ note: Notification) {
            // A retained hosting controller can outlive its onscreen popover.
            guard let popover = note.object as? NSPopover,
                  let content = popover.contentViewController?.viewIfLoaded,
                  isDescendant(of: content) else { return }
            onClose?()
        }
    }
}

@MainActor
private final class ShelfPreviewLease {
    private(set) var snapshot: ShelfFileSnapshot?
    private weak var preview: QLPreviewView?

    init(snapshot: ShelfFileSnapshot) { self.snapshot = snapshot }

    func attach(_ view: QLPreviewView) {
        preview?.close()
        preview = view
        if let snapshot { view.previewItem = Item(url: snapshot.url) }
    }

    func detach(_ view: QLPreviewView) {
        guard preview === view else { return }
        preview = nil
        view.close()
    }

    func close() {
        preview?.close()
        preview = nil
        // SwiftUI may retain the old view after the browser has returned to its list.
        snapshot = nil
    }

    private final class Item: NSObject, QLPreviewItem {
        let previewItemURL: URL?

        init(url: URL) { previewItemURL = url }
    }
}

private struct ShelfQuickLook: NSViewRepresentable {
    let lease: ShelfPreviewLease

    func makeCoordinator() -> ShelfPreviewLease { lease }

    func makeNSView(context: Context) -> QLPreviewView {
        let view = QLPreviewView(frame: .zero, style: .compact)!
        view.shouldCloseWithWindow = false
        view.autostarts = false
        context.coordinator.attach(view)
        return view
    }

    func updateNSView(_ view: QLPreviewView, context: Context) {}

    static func dismantleNSView(_ view: QLPreviewView, coordinator: ShelfPreviewLease) {
        coordinator.detach(view)
    }
}

private struct ShelfFileDragGrip: NSViewRepresentable {
    let source: () throws -> (vault: FileVault, file: SessionFile)
    let onError: (Error) -> Void

    func makeNSView(context: Context) -> DragView { DragView() }

    func updateNSView(_ view: DragView, context: Context) {
        view.source = source
        view.onError = onError
    }

    final class DragView: NSView, NSDraggingSource {
        var source: (() throws -> (vault: FileVault, file: SessionFile))?
        var onError: ((Error) -> Void)?
        private var mouseDownPoint: NSPoint?

        override func mouseDown(with event: NSEvent) { mouseDownPoint = event.locationInWindow }

        override func mouseUp(with event: NSEvent) { mouseDownPoint = nil }

        override func mouseDragged(with event: NSEvent) {
            guard let start = mouseDownPoint, let source else { return }
            let point = event.locationInWindow
            guard hypot(point.x - start.x, point.y - start.y) >= 4 else { return }
            mouseDownPoint = nil
            do {
                let (vault, file) = try source()
                let name = try vault.withOriginalURL(of: file) { $0.lastPathComponent }
                let promise = ShelfFilePromise(vault: vault, file: file, name: name)
                let item = NSDraggingItem(pasteboardWriter: promise.provider())
                let image = NSWorkspace.shared.icon(for: promise.type)
                let center = convert(point, from: nil)
                item.setDraggingFrame(NSRect(x: center.x - 20, y: center.y - 20, width: 40, height: 40),
                                      contents: image)
                beginDraggingSession(with: [item], event: event, source: self)
            } catch {
                onError?(error)
            }
        }

        func draggingSession(_ session: NSDraggingSession,
                             sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
            context == .outsideApplication ? .copy : []
        }
    }
}

final class ShelfFilePromise: NSObject, NSFilePromiseProviderDelegate {
    private static let queue: OperationQueue = {
        let queue = OperationQueue()
        queue.qualityOfService = .userInitiated
        queue.maxConcurrentOperationCount = 1
        return queue
    }()

    private let vault: FileVault
    private let file: SessionFile
    private let name: String
    let type: UTType

    init(vault: FileVault, file: SessionFile, name: String) {
        self.vault = vault
        self.file = file
        self.name = name
        let type = UTType(filenameExtension: (name as NSString).pathExtension)
        self.type = type.flatMap { $0.conforms(to: .data) ? $0 : nil } ?? .data
    }

    func provider() -> NSFilePromiseProvider {
        let provider = NSFilePromiseProvider(fileType: type.identifier, delegate: self)
        // AppKit can fulfill the drag after the popover and its source view disappear.
        provider.userInfo = self
        return provider
    }

    func filePromiseProvider(_ provider: NSFilePromiseProvider, fileNameForType fileType: String) -> String { name }

    func operationQueue(for provider: NSFilePromiseProvider) -> OperationQueue { Self.queue }

    func filePromiseProvider(_ provider: NSFilePromiseProvider, writePromiseTo url: URL,
                             completionHandler: @escaping (Error?) -> Void) {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        do {
            let snapshot = try vault.shelfSnapshot(of: file)
            // AppKit coordinates the promised destination for Finder. A second
            // coordinator can wait for the write already held by the receiver.
            try snapshot.export(to: url)
            completionHandler(nil)
        } catch {
            completionHandler(error)
        }
    }
}

func shelfFileMessage(_ error: Error) -> String {
    switch error as? FileVaultError {
    case .stagingFull: DCText("파일 사본을 준비할 임시 공간이 부족합니다.")
    case .stagingUnavailable: DCText("파일 사본을 준비할 수 없습니다.")
    default: DCShelfError(error)
    }
}
