import AppKit
import ApplicationServices

@main @MainActor
enum Operate {
    static func main() async {
        let a = Array(CommandLine.arguments.dropFirst())
        guard a.count >= 2, ["ko", "en"].contains(a[0]), AXIsProcessTrusted() else { exit(2) }
        let namespace = ProcessInfo.processInfo.environment["DC_PRESS_NAMESPACE"] ?? "kr.flyjung.DynamicContinent.QA.Press039"
        guard namespace == "kr.flyjung.DynamicContinent.QA.Press039" || namespace.hasPrefix("kr.flyjung.DynamicContinent.QA.Press039.") else { exit(2) }
        let id = namespace + "." + a[0]
        let apps = NSRunningApplication.runningApplications(withBundleIdentifier: id).filter {
            $0.bundleURL?.lastPathComponent == "Dynamic Continent Press.app"
        }
        guard apps.count == 1, let app = apps.first else { exit(3) }
        if a[1] == "quit" { _ = app.terminate(); return }
        if a[1] == "pointer" {
            guard let captureLock = ProcessInfo.processInfo.environment["DC_PRESS_SCREEN_LOCK"],
                  FileManager.default.fileExists(atPath: captureLock),
                  let screen = NSScreen.screens.first(where: {
                      guard let number = $0.deviceDescription[.init("NSScreenNumber")] as? NSNumber else { return false }
                      return CGDisplayIsBuiltin(number.uint32Value) != 0
                  }),
                  let screenNumber = screen.deviceDescription[.init("NSScreenNumber")] as? NSNumber
            else { exit(8) }
            let bounds = CGDisplayBounds(screenNumber.uint32Value)
            guard CGWarpMouseCursorPosition(.init(x: bounds.midX + 154, y: bounds.minY + 65)) == .success else { exit(8) }
            return
        }
        let root = AXUIElementCreateApplication(app.processIdentifier)
        for _ in 0..<35 {
            let tree = elements(root)
            if a[1] == "list" {
                for n in tree {
                    let role = attr(n, kAXRoleAttribute) as? String ?? ""
                    if role != "AXGroup" && role != "AXScrollArea" && role != "AXWindow" {
                        print(role, labels(n).filter { !$0.isEmpty }.joined(separator: " | "))
                    }
                }
                return
            }
            if a.count >= 3, let n = tree.first(where: {
                labels($0).contains(a[2]) && (a[1] != "type" || ["AXTextField", "AXTextArea", "AXComboBox"].contains(attr($0,kAXRoleAttribute) as? String ?? ""))
            }) {
                if a[1] == "press", AXUIElementPerformAction(n,kAXPressAction as CFString) == .success { return }
                if a[1] == "type", a.count == 4, CGPreflightPostEventAccess() {
                    guard AXUIElementSetAttributeValue(n, kAXFocusedAttribute as CFString, kCFBooleanTrue) == .success else { exit(6) }
                    await pause(130)
                    for down in [true, false] {
                        let e = CGEvent(keyboardEventSource: nil, virtualKey: 0, keyDown: down)!
                        e.flags = [.maskCommand]
                        e.postToPid(app.processIdentifier)
                    }
                    for c in a[3] {
                        let chars = Array(String(c).utf16)
                        for down in [true, false] {
                            let e = CGEvent(keyboardEventSource: nil, virtualKey: 0, keyDown: down)!
                            chars.withUnsafeBufferPointer { e.keyboardSetUnicodeString(stringLength: $0.count, unicodeString: $0.baseAddress) }
                            e.postToPid(app.processIdentifier)
                        }
                        await pause(130)
                    }
                    if (attr(n,kAXValueAttribute) as? String) == a[3] { return }
                    FileHandle.standardError.write(Data("Focused field did not receive expected input.\n".utf8))
                    exit(7)
                }
            }
            await pause(60)
        }
        FileHandle.standardError.write(Data("Missing press-copy control: \(a.dropFirst().joined(separator: " "))\n".utf8))
        exit(5)
    }

    static func pause(_ ms: Int) async { try? await Task.sleep(for: .milliseconds(ms)) }

    static func attr(_ n: AXUIElement, _ key: String) -> CFTypeRef? {
        var value: CFTypeRef?
        return AXUIElementCopyAttributeValue(n, key as CFString, &value) == .success ? value : nil
    }
    static func labels(_ n: AXUIElement) -> [String] {
        [kAXIdentifierAttribute, kAXTitleAttribute, kAXDescriptionAttribute, kAXHelpAttribute, kAXValueAttribute]
            .compactMap { attr(n, $0) as? String }.filter { !$0.isEmpty }
    }
    static func elements(_ root: AXUIElement) -> [AXUIElement] {
        var stack = (attr(root, kAXWindowsAttribute) as? [AXUIElement]) ?? []
        var items = [AXUIElement]()
        while let n = stack.popLast(), items.count < 550 {
            items.append(n)
            stack.append(contentsOf: (attr(n, kAXChildrenAttribute) as? [AXUIElement]) ?? [])
        }
        return items
    }
}
