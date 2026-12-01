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
        let root = AXUIElementCreateApplication(app.processIdentifier)
        if a[1] == "pointer" || a[1] == "verify-pointer" {
            guard let captureLock = ProcessInfo.processInfo.environment["DC_PRESS_SCREEN_LOCK"],
                  FileManager.default.fileExists(atPath: captureLock),
                  let screen = NSScreen.screens.first(where: {
                      guard let number = $0.deviceDescription[.init("NSScreenNumber")] as? NSNumber else { return false }
                      return CGDisplayIsBuiltin(number.uint32Value) != 0
                  }),
                  let screenNumber = screen.deviceDescription[.init("NSScreenNumber")] as? NSNumber
            else { exit(8) }
            let bounds = CGDisplayBounds(screenNumber.uint32Value)
            // The dark top margin is common to the tab boards and their detail panels.
            let parking = CGPoint(x: bounds.midX, y: bounds.minY + 52)
            if a[1] == "pointer" {
                guard CGWarpMouseCursorPosition(.init(x: bounds.midX, y: bounds.minY + 20)) == .success else { exit(8) }
                await pause(350)
                guard CGWarpMouseCursorPosition(parking) == .success else { exit(8) }
            } else {
                guard let position = CGEvent(source: nil)?.location, abs(position.x - parking.x) < 1,
                      abs(position.y - parking.y) < 1 else { exit(8) }
                let controls = elements(root).filter { element in
                    guard let role = attr(element, kAXRoleAttribute) as? String else { return false }
                    return ["AXButton", "AXCheckBox", "AXRadioButton", "AXMenuButton", "AXPopUpButton",
                            "AXTextField", "AXTextArea", "AXComboBox", "AXLink", "AXSlider"].contains(role)
                }
                let frames = controls.compactMap(frame)
                guard !frames.isEmpty, !frames.contains(where: { $0.insetBy(dx: -1, dy: -1).contains(position) }) else {
                    FileHandle.standardError.write(Data("The cursor is not clear of all shelf controls.\n".utf8))
                    exit(9)
                }
                print("Pointer clear of \(frames.count) shelf controls")
            }
            return
        }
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
                    guard let keyboard = CGEventSource(stateID: .privateState),
                          AXUIElementSetAttributeValue(n, kAXFocusedAttribute as CFString, kCFBooleanTrue) == .success else { exit(6) }
                    keyboard.userData = Int64(ProcessInfo.processInfo.environment["DC_PRESS_EVENT_TAG"] ?? "") ?? 0
                    await pause(130)
                    for down in [true, false] {
                        let e = CGEvent(keyboardEventSource: keyboard, virtualKey: 0, keyDown: down)!
                        e.flags = [.maskCommand]
                        e.postToPid(app.processIdentifier)
                    }
                    for c in a[3] {
                        let chars = Array(String(c).utf16)
                        for down in [true, false] {
                            let e = CGEvent(keyboardEventSource: keyboard, virtualKey: 0, keyDown: down)!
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
    static func frame(_ element: AXUIElement) -> CGRect? {
        guard let position = attr(element, kAXPositionAttribute), CFGetTypeID(position) == AXValueGetTypeID(),
              let size = attr(element, kAXSizeAttribute), CFGetTypeID(size) == AXValueGetTypeID() else { return nil }
        var origin = CGPoint.zero
        var extent = CGSize.zero
        guard AXValueGetValue(position as! AXValue, .cgPoint, &origin),
              AXValueGetValue(size as! AXValue, .cgSize, &extent) else { return nil }
        return CGRect(origin: origin, size: extent)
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
