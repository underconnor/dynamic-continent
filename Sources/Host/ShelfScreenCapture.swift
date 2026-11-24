import AppKit
import UniformTypeIdentifiers

enum ShelfScreenCapture {
    case screenshot
    case recording

    var fileExtension: String { self == .screenshot ? "png" : "mp4" }

    @MainActor func destinationPanel() -> NSSavePanel {
        let panel = NSSavePanel()
        panel.title = self == .screenshot ? DCText("스크린샷 저장") : DCText("화면 녹화 저장")
        panel.message = self == .screenshot
            ? DCText("저장 위치를 정한 뒤 영역을 드래그하거나 스페이스 키로 윈도우를 선택하세요.")
            : DCText("저장 위치를 정한 뒤 윈도우나 화면을 공유하면 녹화가 시작됩니다.")
        panel.prompt = DCText("계속")
        panel.allowedContentTypes = [self == .screenshot ? .png : .mpeg4Movie]
        panel.isExtensionHidden = false
        panel.canCreateDirectories = true
        let title = self == .screenshot ? DCText("스크린샷") : DCText("화면 녹화")
        let timestamp = Date.now.formatted(.iso8601).replacingOccurrences(of: ":", with: "-")
        panel.nameFieldStringValue = "\(title) \(timestamp).\(fileExtension)"
        return panel
    }

    static func screenshotProcess(output: URL) -> Process {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
        // The selection tool allows window selection with Space and cancellation with Esc.
        // The toolbar remembers its last mode, which can be video.
        process.arguments = ["-i", "-J", "selection", "-t", "png", output.path]
        return process
    }

    static func temporaryOutput(for mode: Self) throws -> URL {
        let files = FileManager.default
        let directory = files.temporaryDirectory.appendingPathComponent("DynamicContinentCapture-" + UUID().uuidString,
                                                                        isDirectory: true)
        try files.createDirectory(at: directory, withIntermediateDirectories: false)
        return directory.appendingPathComponent("capture.\(mode.fileExtension)", isDirectory: false)
    }

    static func publish(_ output: URL, to destination: URL, allowsReplacement: Bool) throws {
        let files = FileManager.default
        let directory = try files.url(for: .itemReplacementDirectory, in: .userDomainMask,
                                      appropriateFor: destination, create: true)
        defer { try? files.removeItem(at: directory) }
        let staging = directory.appendingPathComponent(output.lastPathComponent)
        try files.copyItem(at: output, to: staging)
        if allowsReplacement && files.fileExists(atPath: destination.path) {
            _ = try files.replaceItemAt(destination, withItemAt: staging)
        } else if renamex_np(staging.path, destination.path, UInt32(RENAME_EXCL)) != 0 {
            throw POSIXError(POSIXError.Code(rawValue: errno) ?? .EIO)
        }
    }
}
