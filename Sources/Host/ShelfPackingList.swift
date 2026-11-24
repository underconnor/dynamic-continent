import AppKit
import IslandCore
import SwiftUI

enum ShelfPackingListExperiment {
    static let preferenceKey = "shelfPackingListEnabled"

    static func isEnabled(in defaults: UserDefaults = .standard) -> Bool {
        defaults.bool(forKey: preferenceKey)
    }
}

struct ShelfPackingList: Sendable {
    struct Source: Sendable {
        let file: SessionFile
        let vault: FileVault?
    }

    struct Entry: Identifiable, Sendable {
        enum Size: Equatable, Sendable {
            case known(Int64), unavailable, originalReplaced, downloadRequired

            var label: String {
                switch self {
                case .known(let bytes): ShelfPackingList.formatSize(bytes)
                case .unavailable: DCText("크기 미확인")
                case .originalReplaced: DCText("원본이 바뀜")
                case .downloadRequired: DCText("다운로드 필요")
                }
            }
        }

        let id: UUID
        let name: String
        let fileExtension: String
        let size: Size

        var bytes: Int64? {
            guard case .known(let bytes) = size else { return nil }
            return bytes
        }

        var typeName: String {
            fileExtension.isEmpty ? DCText("확장자 없음") : fileExtension
        }
    }

    let entries: [Entry]

    var unavailableCount: Int { entries.count { $0.bytes == nil } }

    var verifiedBytes: Int64? {
        let sizes = entries.compactMap(\.bytes)
        guard !sizes.isEmpty else { return nil }
        var total: Int64 = 0
        for bytes in sizes {
            let (sum, overflow) = total.addingReportingOverflow(bytes)
            guard !overflow else { return nil }
            total = sum
        }
        return total
    }

    var summary: String {
        var parts = [DCText("파일 %d개", entries.count)]
        if let verifiedBytes {
            let title = unavailableCount == 0 ? "총 크기 %@" : "확인된 크기 %@"
            parts.append(DCText(title, Self.formatSize(verifiedBytes)))
        }
        if unavailableCount > 0 {
            parts.append(DCText("크기 미확인 %d개", unavailableCount))
        }
        return parts.joined(separator: " · ")
    }

    static func generate(from sources: [Source]) throws -> Self {
        let entries = try sources.map { source in
            try Task.checkCancellation()
            let file = source.file
            let extensionName = (file.name as NSString).pathExtension.uppercased()
            return Entry(id: file.id, name: singleLine(file.name), fileExtension: singleLine(extensionName),
                         size: originalSize(from: source))
        }
        return Self(entries: entries)
    }

    var markdown: String {
        let items = entries.map { entry in
            "- [ ] \(Self.codeSpan(entry.name)) (\(Self.codeSpan(entry.typeName)), \(entry.size.label))"
        }
        return (["# \(DCText("보관함 체크리스트"))", "", summary, ""] + items).joined(separator: "\n") + "\n"
    }

    static func formatSize(_ bytes: Int64) -> String {
        bytes.formatted(.byteCount(style: .file, spellsOutZero: false).locale(DCLanguage.current.locale))
    }

    private static func singleLine(_ string: String) -> String {
        String(string.unicodeScalars.map {
            if CharacterSet.newlines.contains($0) { return "⏎" }
            return CharacterSet.controlCharacters.contains($0) ? "�" : Character($0)
        })
    }

    private static func originalSize(from source: Source) -> Entry.Size {
        guard let vault = source.vault else { return .unavailable }
        do {
            let size = try vault.originalFileSize(of: source.file)
            return size >= 0 ? .known(size) : .unavailable
        } catch FileVaultError.replacedFile {
            return .originalReplaced
        } catch FileVaultError.cloudFileNotDownloaded {
            return .downloadRequired
        } catch {
            return .unavailable
        }
    }

    private static func codeSpan(_ string: String) -> String {
        let fences = string.split(omittingEmptySubsequences: true, whereSeparator: { $0 != "`" })
        let fence = String(repeating: "`", count: (fences.map(\.count).max() ?? 0) + 1)
        return "\(fence) \(string) \(fence)"
    }
}

struct ShelfPackingListView: View {
    let model: HostSessionModel
    private let pasteboard: NSPasteboard
    @State private var report: ShelfPackingList?
    @State private var generation: Task<Void, Never>?
    @State private var status: String?

    private let embedded: Bool

    init(model: HostSessionModel, pasteboard: NSPasteboard = .general, embedded: Bool = false) {
        self.embedded = embedded
        self.model = model
        self.pasteboard = pasteboard
    }

    private var files: [SessionFile] { model.session?.files ?? [] }

    private var isOutdated: Bool {
        report.map { $0.entries.map(\.id) != files.map(\.id) } ?? false
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if !embedded {
                Label(DCText("보관함 체크리스트"), systemImage: "list.bullet.clipboard")
                    .font(.headline)
                    .accessibilityAddTraits(.isHeader)
            }

            if let report {
                Text(report.summary)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        ForEach(report.entries) { entry in
                            entryRow(entry)
                            if entry.id != report.entries.last?.id { Divider() }
                        }
                    }
                }
                .frame(maxHeight: .infinity)
                if isOutdated {
                    Label(DCText("보관함이 바뀌었습니다. 체크리스트를 다시 만드세요."), systemImage: "arrow.clockwise")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            } else {
                VStack(alignment: .leading, spacing: 6) {
                    if let error = model.storageError {
                        Text(error)
                    } else if files.isEmpty {
                        Text(DCText("보관함이 비어 있습니다"))
                            .font(.body.weight(.medium))
                        Text(DCText("선반의 파일 탭에서 ‘파일 선택…’으로 보관함에 담으세요."))
                            .font(.callout)
                    } else {
                        Text(DCText("현재 보관함의 파일 이름, 종류와 크기를 체크리스트로 만듭니다."))
                    }
                }
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            }

            Divider()
            HStack {
                Button(report == nil ? DCText("체크리스트 만들기") : DCText("다시 만들기"), action: generate)
                    .disabled(files.isEmpty || generation != nil)
                if generation != nil {
                    ProgressView().controlSize(.small)
                        .accessibilityLabel(DCText("파일 크기 확인 중"))
                }
                Spacer()
                Button(DCText("Markdown 복사"), action: copy)
                    .disabled(report == nil || isOutdated || generation != nil)
            }
            if let status {
                Text(status).font(.caption).foregroundStyle(.secondary)
            }
        }
        .padding(embedded ? 0 : 16)
        .frame(width: embedded ? nil : 396, height: embedded ? nil : 304)
        .onChange(of: files.map(\.id)) { status = nil }
        .onDisappear {
            generation?.cancel()
            generation = nil
        }
    }

    private func entryRow(_ entry: ShelfPackingList.Entry) -> some View {
        HStack(spacing: 9) {
            Image(systemName: "doc")
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(entry.name).lineLimit(1).truncationMode(.middle)
                Text(entry.typeName).font(.caption).foregroundStyle(.secondary)
            }
            Spacer(minLength: 8)
            HStack(spacing: 5) {
                if entry.bytes == nil {
                    Image(systemName: "exclamationmark.triangle")
                        .accessibilityHidden(true)
                }
                Text(entry.size.label)
                    .monospacedDigit()
            }
            .font(.callout)
            .foregroundStyle(.secondary)
        }
        .frame(minHeight: 38)
        .help(entry.name)
    }

    private func generate() {
        guard generation == nil, !files.isEmpty else { return }
        let sources = files.map { file in
            ShelfPackingList.Source(file: file, vault: try? model.shelfFileSource(file.id).vault)
        }
        status = nil
        generation = Task {
            let worker = Task.detached(priority: .userInitiated) {
                try ShelfPackingList.generate(from: sources)
            }
            let result = await withTaskCancellationHandler {
                await worker.result
            } onCancel: {
                worker.cancel()
            }
            guard !Task.isCancelled else { return }
            generation = nil
            switch result {
            case .success(let next): report = next
            case .failure: status = DCText("체크리스트를 만들 수 없습니다.")
            }
        }
    }

    private func copy() {
        guard let report, !isOutdated, generation == nil else { return }
        pasteboard.clearContents()
        if pasteboard.setString(report.markdown, forType: .string) {
            status = DCText("Markdown을 복사했습니다.")
        } else {
            status = DCText("Markdown을 복사할 수 없습니다.")
        }
    }
}
