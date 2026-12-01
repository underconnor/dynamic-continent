import AppKit
import ApplicationServices

/// Run with SCREEN.lock held, while the unlocked display is idle.
@main
@MainActor
enum GlobalMouseMonitorProbe {
    static func main() {
        let app = NSApplication.shared
        app.setActivationPolicy(.prohibited)
        guard CommandLine.arguments.count == 3,
              let x = Float(CommandLine.arguments[1]), let y = Float(CommandLine.arguments[2]),
              let session = CGSessionCopyCurrentDictionary() as? [String: Any],
              session["kCGSSessionOnConsoleKey"] as? Bool == true,
              session["CGSSessionScreenIsLocked"] as? Bool != true,
              CGPreflightPostEventAccess(), AXIsProcessTrusted(),
              let primary = NSScreen.screens.first else {
            log("SKIP requires X Y in Quartz coordinates, an unlocked console, and existing event and AX consent")
            exit(77)
        }
        let center = CGDisplayBounds(CGMainDisplayID()).midX
        guard abs(CGFloat(x) - center) > 90 else { fatalError("Choose a spot away from the island") }
        let position = CGPoint(x: CGFloat(x), y: CGFloat(y))
        let cocoa = NSPoint(x: position.x, y: primary.frame.maxY - position.y)
        var observed: Set<NSEvent.EventType> = []
        guard NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .leftMouseUp], handler: { event in
            MainActor.assumeIsolated {
                guard event.cgEvent?.location == position else { return }
                let raw = event.locationInWindow
                let converted = event.window?.convertPoint(toScreen: raw) ?? raw
                log("GLOBAL type=\(event.type.rawValue) windowNumber=\(event.windowNumber) ownWindow=\(event.window != nil) " +
                    "locationInWindow=\(raw) converted=\(converted) Quartz=\(position) Cocoa=\(cocoa)")
                if converted == cocoa { observed.insert(event.type) }
            }
        }) != nil else { fatalError("Could not install global monitor") }

        DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(150)) {
            var hit: AXUIElement?
            var role: CFTypeRef?
            guard AXUIElementCopyElementAtPosition(AXUIElementCreateSystemWide(), x, y, &hit) == .success,
                  let hit, AXUIElementCopyAttributeValue(hit, kAXRoleAttribute as CFString, &role) == .success,
                  role as? String == kAXMenuBarRole else {
                log("SKIP the proposed spot does not hit an empty menu-bar background (role=\(role as? String ?? "none"))")
                exit(77)
            }
            guard let anyEvent = CGEventType(rawValue: UInt32.max),
                  CGEventSource.secondsSinceLastEventType(.hidSystemState, eventType: anyEvent) >= 90 else {
                log("SKIP recent user input")
                exit(77)
            }
            guard let down = CGEvent(mouseEventSource: nil, mouseType: .leftMouseDown, mouseCursorPosition: position, mouseButton: .left),
                  let up = CGEvent(mouseEventSource: nil, mouseType: .leftMouseUp, mouseCursorPosition: position, mouseButton: .left) else {
                fatalError("Could not create primary events")
            }
            down.post(tap: .cghidEventTap)
            up.post(tap: .cghidEventTap)
        }

        DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(900)) {
            guard observed == [.leftMouseDown, .leftMouseUp] else {
                log("FAIL global primary down and up did not both resolve to the posted screen coordinate")
                exit(EXIT_FAILURE)
            }
            log("PASS real global monitor resolved both primary events to the posted screen coordinate")
            exit(EXIT_SUCCESS)
        }
        app.run()
    }

    private static func log(_ message: String) {
        FileHandle.standardOutput.write(Data((message + "\n").utf8))
    }
}
