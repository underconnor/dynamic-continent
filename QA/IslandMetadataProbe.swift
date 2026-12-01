import AppKit
import ApplicationServices
import CoreGraphics

// Prints system chrome bounds only. Titles, captures, and other apps' windows are excluded.
@main
@MainActor
enum IslandMetadataProbe {
    static func main() {
        guard let screen = NSScreen.screens.first(where: {
            let display = ($0.deviceDescription[.init("NSScreenNumber")] as? NSNumber)?.uint32Value ?? 0
            return CGDisplayIsBuiltin(display) != 0
        }), let display = (screen.deviceDescription[.init("NSScreenNumber")] as? NSNumber)?.uint32Value else {
            fatalError("No built-in display")
        }
        let frame = CGDisplayBounds(display)
        let left = screen.auxiliaryTopLeftArea
        let right = screen.auxiliaryTopRightArea
        let center = left.map { left in right.map { (left.maxX + $0.minX) / 2 } ?? screen.frame.midX } ?? screen.frame.midX
        let systemX = frame.minX + center - screen.frame.minX
        if CommandLine.arguments.contains("--listen") {
            guard let left, let right else { fatalError("No physical notch") }
            let notch = NSRect(x: left.maxX, y: screen.frame.maxY - screen.safeAreaInsets.top,
                               width: right.minX - left.maxX, height: screen.safeAreaInsets.top)
            listenForNotchClicks(in: notch)
            return
        }
        if CommandLine.arguments.contains("--ax") {
            readMenuBarAgentAccessibility(centerX: systemX)
            return
        }
        print("screen=\(frame) safeTop=\(screen.safeAreaInsets.top) left=\(String(describing: left)) right=\(String(describing: right))")
        print("screenRecordingGranted=\(CGPreflightScreenCaptureAccess())")
        for (label, options) in [
            ("on-screen", CGWindowListOption.optionOnScreenOnly.union(.excludeDesktopElements)),
            ("all", CGWindowListOption.excludeDesktopElements)
        ] {
            let rows = CGWindowListCopyWindowInfo(options, kCGNullWindowID) as? [[String: Any]] ?? []
            print("\(label) top-band system windows")
            for row in rows {
                guard let raw = row[kCGWindowBounds as String] as? [String: CGFloat],
                      let x = raw["X"], let y = raw["Y"], let width = raw["Width"], let height = raw["Height"],
                      y >= frame.minY - 12, y <= frame.minY + 90,
                      x < systemX + 280, x + width > systemX - 280,
                      let pid = row[kCGWindowOwnerPID as String] as? pid_t,
                      let owner = NSRunningApplication(processIdentifier: pid),
                      owner.bundleURL?.path.hasPrefix("/System/Library/") == true,
                      owner.activationPolicy != .regular,
                      let id = owner.bundleIdentifier, id.hasPrefix("com.apple.") else { continue }
                print("\(id) window=\(row[kCGWindowNumber as String] ?? "?") layer=\(row[kCGWindowLayer as String] ?? "?") " +
                      "alpha=\(row[kCGWindowAlpha as String] ?? "?") bounds=\(CGRect(x: x, y: y, width: width, height: height))")
            }
        }
    }

    private static func readMenuBarAgentAccessibility(centerX: CGFloat) {
        guard AXIsProcessTrusted() else {
            print("Accessibility is unavailable to this probe. No permission was requested.")
            return
        }
        for agent in NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.MenuBarAgent") {
            let root = AXUIElementCreateApplication(agent.processIdentifier)
            AXUIElementSetMessagingTimeout(root, 1)
            for attribute in [kAXWindowsAttribute, kAXMenuBarAttribute, kAXChildrenAttribute] {
                var value: CFTypeRef?
                let status = AXUIElementCopyAttributeValue(root, attribute as CFString, &value)
                let elements = value as? [AXUIElement]
                let count = elements?.count ?? (value == nil ? 0 : 1)
                print("MenuBarAgent \(attribute) status=\(status.rawValue) elements=\(count)")
                for element in elements ?? [] {
                    printAXBounds(of: element, indent: "  ")
                    if attribute == kAXWindowsAttribute {
                        var children: CFTypeRef?
                        let result = AXUIElementCopyAttributeValue(element, kAXChildrenAttribute as CFString, &children)
                        let nodes = children as? [AXUIElement] ?? []
                        print("    AXChildren status=\(result.rawValue) elements=\(nodes.count)")
                        for node in nodes { printAXBounds(of: node, indent: "    ", centerX: centerX) }
                    }
                }
            }
        }
    }

    private static func printAXBounds(of element: AXUIElement, indent: String, centerX: CGFloat? = nil) {
        var role: CFTypeRef?
        AXUIElementCopyAttributeValue(element, kAXRoleAttribute as CFString, &role)
        var position = CGPoint.zero
        var size = CGSize.zero
        let hasPosition = readAXGeometry(element, kAXPositionAttribute, .cgPoint, &position)
        let hasSize = readAXGeometry(element, kAXSizeAttribute, .cgSize, &size)
        let bounds = hasPosition && hasSize ? CGRect(origin: position, size: size) : nil
        if let centerX {
            guard let bounds, bounds.minX <= centerX, bounds.maxX >= centerX else { return }
        }
        print("\(indent)role=\(role as? String ?? "?") bounds=\(bounds.map { String(describing: $0) } ?? "unavailable")")
    }

    private static func readAXGeometry(_ element: AXUIElement, _ attribute: String, _ type: AXValueType,
                                       _ output: UnsafeMutableRawPointer) -> Bool {
        var raw: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attribute as CFString, &raw) == .success,
              let raw, CFGetTypeID(raw) == AXValueGetTypeID() else { return false }
        return AXValueGetValue(raw as! AXValue, type, output)
    }

    private static func listenForNotchClicks(in notch: NSRect) {
        let app = NSApplication.shared
        app.setActivationPolicy(.prohibited)
        let monitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .leftMouseUp]) { event in
            let location = event.locationInWindow
            let point = event.window?.convertPoint(toScreen: location) ?? location
            guard point.x >= notch.minX, point.x < notch.maxX, point.y > notch.minY, point.y <= notch.maxY else { return }
            log("AppKit type=\(event.type.rawValue) subtype=\(event.subtype.rawValue) at notch; tablet pointingDeviceType not applicable")
        }
        guard monitor != nil else { fatalError("Could not register the mouse event monitor") }
        log("Tap the center of the notch within 12 seconds. Listening only for primary clicks within the notch.")
        Timer.scheduledTimer(withTimeInterval: 12, repeats: false) { _ in
            exit(EXIT_SUCCESS)
        }
        app.run()
    }

    nonisolated private static func log(_ message: String) {
        FileHandle.standardOutput.write(Data((message + "\n").utf8))
    }
}
