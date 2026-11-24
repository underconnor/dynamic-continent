import AppKit
import ApplicationServices
import Foundation

@main
@MainActor
private enum ShelfActions {
    private static let qaID = "kr.flyjung.DynamicContinent.QA.NotchMotion"
    private static let note = "합성 QA 메모 2026-11-24"
    private static let boardName = NSPasteboard.Name(qaID + ".FixturePasteboard")
    private static let buttons: Set<String> = [
        "AI 사용량", "AI 사용량 상세 보기", "파일", "도구", "설정", "Codex 사용량 새로 고침",
        "파일 선택", "모든 도구", "화면 색상 추출 열기", "단위 변환 열기",
        "보관함 열기", "복사한 파일 담기", "빠른 메모 열기", "메모 닫기", "시계 열기", "복사", "Codex 연결"
    ]

    private static func value(_ item: AXUIElement, _ name: String) -> CFTypeRef? {
        var result: CFTypeRef?
        return AXUIElementCopyAttributeValue(item, name as CFString, &result) == .success ? result : nil
    }

    private static func tree(_ item: AXUIElement, depth: Int = 0) -> [AXUIElement] {
        guard depth < 14 else { return [] }
        let children = value(item, kAXChildrenAttribute) as? [AXUIElement] ?? []
        return [item] + children.flatMap { tree($0, depth: depth + 1) }
    }

    private static func labels(_ item: AXUIElement) -> [String] {
        [kAXTitleAttribute, kAXDescriptionAttribute, "AXLabel", kAXValueAttribute].compactMap {
            value(item, $0) as? String
        }
    }

    private static func canPress(_ item: AXUIElement) -> Bool {
        guard value(item, kAXEnabledAttribute) as? Bool != false else { return false }
        var names: CFArray?
        return AXUIElementCopyActionNames(item, &names) == .success
            && (names as? [String] ?? []).contains(kAXPressAction)
    }

    private static func isMeasurement(_ label: String) -> Bool {
        label.range(of: #"^.+남은 한도 (?:59|27|79|33)%$|^보관 중인 파일 [0-9]+개$"#,
                    options: .regularExpression) != nil
            || ["59%", "27%", "사용량을 확인하려면 Codex를 연결하세요.", "Codex 사용량을 불러올 수 없습니다.",
                "Dynamic Continent 설정", "빠른 메모", "보관함", "02-payload.png", "01-anchor.txt",
                "Finder에서 파일을 복사한 뒤 다시 시도하세요.", note].contains(label)
    }

    static func main() {
        let args = Array(CommandLine.arguments.dropFirst())
        guard args.count >= 2, AXIsProcessTrusted(),
              NSRunningApplication.runningApplications(withBundleIdentifier: "kr.flyjung.DynamicContinent").isEmpty
        else { exit(2) }
        let path = URL(fileURLWithPath: args[0]).resolvingSymlinksInPath()
        let running = NSRunningApplication.runningApplications(withBundleIdentifier: qaID)
        guard running.count == 1, let app = running.first,
              app.bundleURL?.resolvingSymlinksInPath() == path else { exit(3) }

        let ax = AXUIElementCreateApplication(app.processIdentifier)
        let windows = value(ax, kAXWindowsAttribute) as? [AXUIElement] ?? []
        let nodes = windows.flatMap { tree($0) }
        if args[1] == "inspect" {
            print("qa_windows=\(windows.count)")
            for label in Set(nodes.flatMap(labels)).sorted() where buttons.contains(label) || isMeasurement(label) {
                print(label)
            }
            for node in nodes where value(node, kAXRoleAttribute) as? String == "AXProgressIndicator" {
                if let period = labels(node).first(where: { $0.hasSuffix("남은 한도") }),
                   let amount = value(node, kAXValueAttribute) as? NSNumber,
                   [59, 27, 79, 33].contains(amount.intValue) {
                    print("\(period) \(amount.intValue)%")
                }
            }
        } else if args[1] == "press", args.count == 3, buttons.contains(args[2]) {
            let candidates = nodes.filter {
                labels($0).contains(args[2]) && canPress($0)
            }
            guard candidates.count == 1, let control = candidates.first else {
                print("qa_action_matches=\(candidates.count)")
                exit(4)
            }
            let result = AXUIElementPerformAction(control, kAXPressAction as CFString)
            print("qa_action_result=\(result.rawValue)")
            if result != .success { exit(5) }
        } else if args[1] == "select-sessions", args.count == 3 {
            let fixture = URL(fileURLWithPath: args[2]).resolvingSymlinksInPath()
            let parent = fixture.deletingLastPathComponent()
            guard fixture.lastPathComponent == "sessions", parent.lastPathComponent == "sessions-fixture",
                  parent.deletingLastPathComponent().lastPathComponent.hasPrefix("dynamic-continent-motion."),
                  (try? fixture.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true else { exit(12) }
            let panels = windows.filter { labels($0).contains("Codex 세션 폴더 연결") }
            guard panels.count == 1, let panel = panels.first else { exit(12) }
            let controls = tree(panel)
            guard controls.contains(where: { labels($0).contains(parent.lastPathComponent) }) else { exit(12) }
            let tables = controls.filter {
                ["AXOutline", "AXTable"].contains(value($0, kAXRoleAttribute) as? String ?? "")
            }
            let matches = tables.compactMap { table -> (AXUIElement, AXUIElement)? in
                let rows = value(table, kAXRowsAttribute) as? [AXUIElement] ?? []
                let matches = rows.filter { tree($0).contains(where: { labels($0).contains("sessions") }) }
                guard matches.count == 1, let row = matches.first else { return nil }
                return (table, row)
            }
            guard matches.count == 1, let (table, row) = matches.first,
                  AXUIElementSetAttributeValue(table, kAXSelectedRowsAttribute as CFString, [row] as CFArray) == .success,
                  let selected = value(table, kAXSelectedRowsAttribute) as? [AXUIElement],
                  selected.count == 1, let first = selected.first, CFEqual(first, row) else { exit(13) }
            let buttons = controls.filter { labels($0).contains("연결") && canPress($0) }
            guard buttons.count == 1, let connect = buttons.first else { exit(14) }
            let pressed = AXUIElementPerformAction(connect, kAXPressAction as CFString)
            print("qa_synthetic_sessions_selected=true qa_connect_result=\(pressed.rawValue)")
            if pressed != .success { exit(15) }
        } else if args[1] == "note", args.count == 2 {
            let candidates = nodes.filter { labels($0).contains("메모 내용") }
            guard candidates.count == 1, let editor = candidates.first else { exit(6) }
            let result = AXUIElementSetAttributeValue(editor, kAXValueAttribute as CFString, note as CFString)
            print("qa_note_result=\(result.rawValue)")
            if result != .success { exit(7) }
        } else if args[1] == "clipboard-file", args.count == 3 {
            let file = URL(fileURLWithPath: args[2]).resolvingSymlinksInPath()
            guard file.lastPathComponent == "02-payload.png",
                  file.deletingLastPathComponent().lastPathComponent == "motion-qa-fixture",
                  (try? file.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true else { exit(8) }
            let board = NSPasteboard(name: boardName)
            board.clearContents()
            guard board.writeObjects([file as NSURL]) else { exit(9) }
        } else if args[1] == "clipboard-text", args.count == 2 {
            let board = NSPasteboard(name: boardName)
            board.clearContents()
            guard board.setString(note, forType: .string) else { exit(10) }
        } else if args[1] == "clipboard-clear", args.count == 2 {
            NSPasteboard(name: boardName).releaseGlobally()
        } else {
            exit(11)
        }
    }
}
