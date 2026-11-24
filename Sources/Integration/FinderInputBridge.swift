import AppKit

/// AppKit may launch the application to service a Finder selection.
/// Register only when the host can commit the selection and report its result.
@MainActor
final class FinderInputBridge: NSObject {
    private static let provider = FinderInputBridge()
    private var handler: (([URL]) -> String?)?
    private var launched = false

    static func install(handler: @escaping ([URL]) -> String?) {
        provider.handler = handler
        if provider.launched { NSApplication.shared.servicesProvider = provider }
    }

    static func activate() {
        provider.launched = true
        if provider.handler != nil { NSApplication.shared.servicesProvider = provider }
    }

    @objc(addFilesToSession:userData:error:)
    func addFilesToSession(
        _ pasteboard: NSPasteboard,
        userData: String?,
        error: AutoreleasingUnsafeMutablePointer<NSString?>
    ) {
        guard let urls = pasteboard.readObjects(
            forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]
        ) as? [URL], !urls.isEmpty,
        urls.count == pasteboard.pasteboardItems?.count,
        urls.allSatisfy({ url in
            let host = url.host ?? ""
            return url.isFileURL && (host.isEmpty || host.caseInsensitiveCompare("localhost") == .orderedSame)
        }) else {
            error.pointee = DCText("Finder에서 로컬 파일을 선택한 뒤 다시 시도하세요.") as NSString
            return
        }
        guard let handler else {
            error.pointee = DCText("공유 세션이 준비되지 않았습니다. 다시 시도하세요.") as NSString
            return
        }
        error.pointee = handler(urls) as NSString?
    }
}
