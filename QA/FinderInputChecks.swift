import AppKit

/// Run with FinderInputBridge.swift against an isolated pasteboard.
@main
private enum FinderInputChecks {
    @MainActor
    static func main() {
        FinderInputBridge.activate()
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        let first = URL(fileURLWithPath: "/tmp/Dynamic Continent QA 1.txt")
        let second = URL(fileURLWithPath: "/tmp/Dynamic Continent QA 2.txt")
        var received: [[URL]] = []
        var report: String?
        FinderInputBridge.install { urls in
            received.append(urls)
            return report
        }
        guard let provider = NSApplication.shared.servicesProvider as? FinderInputBridge else {
            fatalError("Service provider missing after launch and handler registration")
        }
        var error: NSString?
        precondition(board.writeObjects([first as NSURL, second as NSURL]))
        provider.addFilesToSession(board, userData: nil, error: &error)
        precondition(error == nil && received == [[first, second]])

        report = "선택한 파일에 접근할 수 없습니다."
        provider.addFilesToSession(board, userData: nil, error: &error)
        precondition(error as String? == report && received.count == 2)

        board.clearContents()
        precondition(board.writeObjects([first as NSURL, "text" as NSString]))
        error = nil
        provider.addFilesToSession(board, userData: nil, error: &error)
        precondition(error != nil && received.count == 2)
        print("Finder input checks passed")
    }
}
