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
    @State private var selectedFileIDs: Set<UUID> = []
    @State private var previewFile: SessionFile?
    @State private var snapshot: ShelfFileSnapshot?
    @State private var canConvertImage = false
    @State private var previewTask: Task<Void, Never>?
    @State private var message: String?
    @State private var copyingForFinder = false

    init(model: HostSessionModel, chooseFiles: @escaping () -> Void, share: @escaping (Set<UUID>?) -> Void,
         convertImage: @escaping (SessionFile, ShelfFileSnapshot, ShelfImageFormat) -> Void) {
        self.model = model
        self.chooseFiles = chooseFiles
        self.share = share
        self.convertImage = convertImage
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let previewFile {
                preview(previewFile)
            } else {
                browser
            }
        }
        .padding(14)
        .frame(width: 410)
        .onChange(of: model.session?.files.map(\.id) ?? []) { _, ids in
            // A removed row invalidates the entire selection rather than shrinking the batch.
            guard !selectedFileIDs.isSubset(of: ids) else { return }
            selectedFileIDs.removeAll()
            message = HostSessionModel.staleSelectionMessage
        }
        .onDisappear { closeBrowser() }
        .background {
            ShelfPopoverDismissal(onClose: closeBrowser)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
    }

    private var browser: some View {
        let files = model.session?.files ?? []
        let filesByName = Dictionary(grouping: files, by: \.name)
        let korean = DCLanguage.current.languageCode == "ko"
        return Group {
            HStack {
                Label(DCText("파일 보관함"), systemImage: "tray").font(.headline)
                Spacer()
                Text(selectedFileIDs.isEmpty ? DCText("파일 %d개", files.count)
                     : korean ? "선택 \(selectedFileIDs.count)개" : "Selected: \(selectedFileIDs.count)")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
                if !selectedFileIDs.isEmpty {
                    Button(korean ? "선택 해제" : "Clear Selection") { selectedFileIDs.removeAll() }
                        .controlSize(.small)
                }
            }

            if files.isEmpty {
                Text(DCText("보관함이 비어 있습니다"))
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, minHeight: 48)
            } else {
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(files) { file in
                            row(file, showsFolder: filesByName[file.name, default: []].count > 1)
                            if file.id != files.last?.id { Divider() }
                        }
                    }
                }
                .frame(height: min(CGFloat(files.count) * 39, 234))
            }

            if let feedback = message ?? model.storageError ?? model.feedback {
                Text(feedback)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Divider()
            HStack(spacing: 8) {
                Button(action: chooseFiles) { Label(DCText("파일 담기…"), systemImage: "plus") }
                    .disabled(model.session == nil)
                Spacer(minLength: 0)
                Button(korean ? "전체 AirDrop…" : "AirDrop All…") { share(nil) }
                    .disabled(!model.canShare)
                Button(korean ? "선택 AirDrop…" : "AirDrop Selected…") { shareSelectedFiles() }
                    .disabled(!model.canShare || selectedFileIDs.isEmpty)
            }
        }
    }

    private func row(_ file: SessionFile, showsFolder: Bool) -> some View {
        HStack(spacing: 8) {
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
            .frame(maxWidth: .infinity, minHeight: 38, alignment: .leading)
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
                Button(action: closePreview) { Label(DCText("파일 목록"), systemImage: "chevron.left") }
                    .keyboardShortcut(.cancelAction)
                Text(snapshot?.url.lastPathComponent ?? file.name)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .font(.headline)
                Spacer(minLength: 0)
                if let snapshot, canConvertImage {
                    Menu {
                        Button("PNG…") { convertImage(file, snapshot, .png) }
                        Button(DCText("JPEG (흰색 배경)…")) { convertImage(file, snapshot, .jpeg) }
                    } label: {
                        Label(DCText("이미지 변환"), systemImage: "arrow.triangle.2.circlepath")
                    }
                    .controlSize(.small)
                }
            }
            Group {
                if let snapshot {
                    ShelfQuickLook(snapshot: snapshot)
                        .id(ObjectIdentifier(snapshot))
                } else {
                    ProgressView(DCText("미리보기 준비 중…"))
                        .controlSize(.small)
                }
            }
            .frame(maxWidth: .infinity)
            .frame(height: 258)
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
            snapshot = result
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
        snapshot = nil
        canConvertImage = false
    }

    private func closeBrowser() {
        closePreview()
        selectedFileIDs.removeAll()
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

private struct ShelfPopoverDismissal: NSViewRepresentable {
    let onClose: () -> Void

    func makeNSView(context: Context) -> Observer {
        let view = Observer()
        NotificationCenter.default.addObserver(
            view, selector: #selector(Observer.popoverClosed(_:)),
            name: NSPopover.didCloseNotification, object: nil
        )
        return view
    }

    func updateNSView(_ view: Observer, context: Context) { view.onClose = onClose }

    static func dismantleNSView(_ view: Observer, coordinator: ()) {
        NotificationCenter.default.removeObserver(view)
        view.onClose = nil
    }

    final class Observer: NSView {
        var onClose: (() -> Void)?

        @objc func popoverClosed(_ note: Notification) {
            // A retained hosting controller can outlive its onscreen popover.
            guard let popover = note.object as? NSPopover,
                  let content = popover.contentViewController?.viewIfLoaded,
                  isDescendant(of: content) else { return }
            onClose?()
        }
    }
}

private struct ShelfQuickLook: NSViewRepresentable {
    let snapshot: ShelfFileSnapshot

    func makeNSView(context: Context) -> QLPreviewView {
        let view = QLPreviewView(frame: .zero, style: .compact)!
        view.shouldCloseWithWindow = false
        view.autostarts = false
        view.previewItem = Item(snapshot: snapshot)
        return view
    }

    func updateNSView(_ view: QLPreviewView, context: Context) {}

    static func dismantleNSView(_ view: QLPreviewView, coordinator: ()) {
        view.close()
    }

    private final class Item: NSObject, QLPreviewItem {
        let snapshot: ShelfFileSnapshot
        var previewItemURL: URL? { snapshot.url }

        init(snapshot: ShelfFileSnapshot) { self.snapshot = snapshot }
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

private final class ShelfFilePromise: NSObject, NSFilePromiseProviderDelegate {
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
