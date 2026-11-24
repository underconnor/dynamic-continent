import AppKit
import ApplicationServices
import CoreGraphics

@main
@MainActor
private enum NotchAirDropQuiet {
    private static let personalID = "kr.flyjung.DynamicContinent"
    private static let qaID = personalID + ".QA.NotchMotion"
    private static let resultFragments = [
        "AirDrop이 닫혔습니다", "AirDrop이 취소되었습니다", "수신 결과는 확인할 수 없습니다",
        "AirDrop 결과를 확인할 수 없습니다", "수신 결과를 확인할 수 없습니다",
        "AirDrop을 완료할 수 없습니다", "AirDrop이 공유를 완료했습니다"
    ]

    private static func attr(_ item: AXUIElement, _ name: String) -> CFTypeRef? {
        var value: CFTypeRef?
        return AXUIElementCopyAttributeValue(item, name as CFString, &value) == .success ? value : nil
    }

    private static func bounds(_ item: AXUIElement) -> CGRect? {
        guard let position = attr(item, kAXPositionAttribute), CFGetTypeID(position) == AXValueGetTypeID(),
              let size = attr(item, kAXSizeAttribute), CFGetTypeID(size) == AXValueGetTypeID() else { return nil }
        var point = CGPoint.zero
        var extent = CGSize.zero
        guard AXValueGetValue(unsafeDowncast(position, to: AXValue.self), .cgPoint, &point),
              AXValueGetValue(unsafeDowncast(size, to: AXValue.self), .cgSize, &extent) else { return nil }
        return CGRect(origin: point, size: extent)
    }

    private static func hasResultText(_ item: AXUIElement, depth: Int = 0) -> Bool {
        guard depth < 14 else { return false }
        let found = [kAXTitleAttribute, kAXDescriptionAttribute, "AXLabel", kAXValueAttribute].contains { name in
            guard let value = attr(item, name) as? String else { return false }
            return resultFragments.contains { value.contains($0) }
        }
        if found { return true }
        let children = attr(item, kAXChildrenAttribute) as? [AXUIElement] ?? []
        return children.contains { hasResultText($0, depth: depth + 1) }
    }

    static func main() {
        let args = Array(CommandLine.arguments.dropFirst())
        let apps = NSRunningApplication.runningApplications(withBundleIdentifier: qaID)
        guard args.count == 2, AXIsProcessTrusted(), apps.count == 1, let app = apps.first,
              let url = app.bundleURL?.resolvingSymlinksInPath(),
              url == URL(fileURLWithPath: args[0]).resolvingSymlinksInPath(),
              Bundle(url: url)?.bundleIdentifier == qaID else {
            print("cancel_observer_gate=isolated_app")
            exit(2)
        }
        let marker = URL(fileURLWithPath: args[1]).resolvingSymlinksInPath()
        guard marker.deletingLastPathComponent().resolvingSymlinksInPath().path == url.deletingLastPathComponent().path,
              marker.lastPathComponent == "qa-cancel-mark", !FileManager.default.fileExists(atPath: marker.path) else {
            print("cancel_observer_gate=marker")
            exit(2)
        }
        guard let screen = NSScreen.screens.first(where: {
            let id = ($0.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value
            return id.map { CGDisplayIsBuiltin($0) != 0 } == true
        }), let id = (screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value,
              let left = screen.auxiliaryTopLeftArea, let right = screen.auxiliaryTopRightArea else {
            print("cancel_observer_gate=built_in_display")
            exit(2)
        }
        let display = CGDisplayBounds(id)
        let notchX = display.minX + (left.maxX + right.minX) / 2 - screen.frame.minX
        let root = AXUIElementCreateApplication(app.processIdentifier)
        AXUIElementSetMessagingTimeout(root, 0.25)
        func axWindows() -> [AXUIElement] {
            attr(root, kAXWindowsAttribute) as? [AXUIElement] ?? []
        }
        func title(_ window: AXUIElement) -> String? { attr(window, kAXTitleAttribute) as? String }
        func nearNotch(_ frame: CGRect) -> Bool {
            frame.minY >= display.minY && frame.minY <= display.minY + 110
                && abs(frame.midX - notchX) <= 200
                && (105...410).contains(frame.width) && (30...290).contains(frame.height)
        }
        func onScreen() -> [(id: CGWindowID, frame: CGRect, layer: Int)] {
            let rows = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
                as? [[String: Any]] ?? []
            return rows.compactMap { row in
                guard row[kCGWindowOwnerPID as String] as? pid_t == app.processIdentifier,
                      let id = row[kCGWindowNumber as String] as? CGWindowID,
                      let layer = row[kCGWindowLayer as String] as? Int,
                      let bounds = row[kCGWindowBounds as String] as? [String: CGFloat],
                      let x = bounds["X"], let y = bounds["Y"], let w = bounds["Width"], let h = bounds["Height"] else {
                    return nil
                }
                return (id, CGRect(x: x, y: y, width: w, height: h), layer)
            }
        }
        func sameFrame(_ a: CGRect, _ b: CGRect) -> Bool {
            abs(a.minX - b.minX) < 4 && abs(a.minY - b.minY) < 4
                && abs(a.width - b.width) < 4 && abs(a.height - b.height) < 4
        }
        func screenReady() -> Bool {
            let state = CGSessionCopyCurrentDictionary() as? [String: Any]
            return (state?["CGSSessionScreenIsLocked"] as? Bool) != true
                && NSRunningApplication.runningApplications(withBundleIdentifier: personalID).isEmpty
        }
        let pickers = axWindows().filter { title($0) == "AirDrop" }
        guard screenReady(), let cursor = CGEvent(source: nil)?.location,
              cursor.y > display.minY + 320 else {
            print("cancel_observer_gate=pointer_or_session")
            exit(3)
        }
        guard pickers.count == 1, let native = pickers.first,
              let pickerFrame = bounds(native) else {
            print("cancel_observer_gate=picker_bounds picker_count=\(pickers.count)")
            exit(3)
        }
        let pickerIDs = Set(onScreen().filter { sameFrame($0.frame, pickerFrame) }.map(\.id))
        let shelfLayer = NSWindow.Level.floating.rawValue
        if nearNotch(pickerFrame), pickerIDs.count != 1,
           onScreen().contains(where: { $0.layer == shelfLayer && nearNotch($0.frame) }) {
            print("cancel_observer_gate=picker_window_id")
            exit(3)
        }

        print("observer_pointer_x_pt=\(cursor.x) observer_pointer_y_pt=\(cursor.y)")
        print("elapsed_ms,visible_near_notch_windows,result_text,picker_count,front")
        print("cancel_observer_ready=true")
        fflush(stdout)
        let started = ProcessInfo.processInfo.systemUptime
        var cancelledAt: Double?
        var nextAX = started
        var pickerCount = 1
        var feedback = false
        var front = "other"
        var samples = 0
        var shelfSamples = 0
        var feedbackSamples = 0
        while screenReady(), !app.isTerminated {
            let now = ProcessInfo.processInfo.systemUptime
            if cancelledAt == nil, FileManager.default.fileExists(atPath: marker.path) { cancelledAt = now }
            if cancelledAt == nil, now - started > 6 { exit(3) }
            if now >= nextAX {
                let windows = axWindows()
                pickerCount = windows.filter { title($0) == "AirDrop" }.count
                feedback = windows.contains { window in
                    guard title(window) != "AirDrop", let frame = bounds(window), nearNotch(frame) else { return false }
                    return hasResultText(window)
                }
                switch NSWorkspace.shared.frontmostApplication?.bundleIdentifier {
                case "com.apple.finder": front = "finder"
                case qaID: front = "qa_host"
                default: front = "other"
                }
                nextAX = now + 0.08
            }
            if let cancelledAt {
                let nearby = onScreen().filter {
                    $0.layer == shelfLayer && nearNotch($0.frame) && !pickerIDs.contains($0.id)
                }.count
                let visibleResult = nearby > 0 && feedback
                samples += 1
                if nearby > 0 { shelfSamples += 1 }
                if visibleResult { feedbackSamples += 1 }
                print(String(format: "%.1f,%d,%d,%d,%@", (now - cancelledAt) * 1_000,
                             nearby, visibleResult ? 1 : 0, pickerCount, front))
                if now - cancelledAt >= 6.5 {
                    print("post_cancel_samples=\(samples) near_notch_visible_samples=\(shelfSamples) result_feedback_samples=\(feedbackSamples) final_picker_count=\(pickerCount) final_front=\(front)")
                    exit(samples > 100 && shelfSamples == 0 && feedbackSamples == 0 && pickerCount == 0 && front == "finder" ? 0 : 5)
                }
            }
            RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.016))
        }
        exit(4)
    }
}
