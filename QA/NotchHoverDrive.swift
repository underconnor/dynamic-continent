import AppKit
import CoreGraphics
import Darwin

@main
@MainActor
private enum NotchHoverDrive {
    private struct Step {
        let name: String
        let dx: CGFloat
        let y: CGFloat
        let hold: Int

        init(_ name: String, _ dx: CGFloat, _ y: CGFloat, _ hold: Int) {
            self.name = name
            self.dx = dx
            self.y = y
            self.hold = hold
        }
    }

    private static func sessionUnlocked() -> Bool {
        let session = CGSessionCopyCurrentDictionary() as? [String: Any]
        return session?["CGSSessionScreenIsLocked"] as? Bool != true
    }

    static func main() {
        let args = Array(CommandLine.arguments.dropFirst())
        let personalID = "kr.flyjung.DynamicContinent"
        let testID = personalID + ".QA.NotchMotion"
        guard args.count == 2, sessionUnlocked(), CGPreflightPostEventAccess(),
              NSRunningApplication.runningApplications(withBundleIdentifier: personalID).isEmpty,
              Bundle(path: args[0])?.bundleIdentifier == testID,
              let product = NSRunningApplication.runningApplications(withBundleIdentifier: testID).first,
              product.bundleURL?.resolvingSymlinksInPath() == URL(fileURLWithPath: args[0]).resolvingSymlinksInPath(),
              !CGEventSource.buttonState(.combinedSessionState, button: .left),
              let screen = NSScreen.screens.first(where: {
                  let id = ($0.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value
                  return id.map { CGDisplayIsBuiltin($0) != 0 } ?? false
              }),
              let id = (screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value,
              let left = screen.auxiliaryTopLeftArea, let right = screen.auxiliaryTopRightArea else {
            fputs("Notch hover drive requires an isolated QA host on the built-in display.\n", stderr)
            exit(2)
        }

        let band = max(screen.safeAreaInsets.top, NSStatusBar.system.thickness)
        let bounds = CGDisplayBounds(id)
        let x = bounds.minX + (left.maxX + right.minX) / 2 - screen.frame.minX
        let trigger = band + 9
        let steps: [Step]
        switch args[1] {
        case "timing":
            steps = [
                Step("away", 0, 410, 250),
                Step("system_band", 0, band - 10, 350),
                Step("away_after_band", 0, 410, 150),
                Step("under_band", 0, trigger, 690),
                Step("short_side_exit", 205, 94, 145),
                Step("return_from_side", 0, trigger, 450),
                Step("long_side_exit", 205, 94, 740),
                Step("reopen_after_side", 0, trigger, 680),
                Step("short_lower_exit", 0, band + 181, 145),
                Step("return_from_lower", 0, trigger, 410),
                Step("long_lower_exit", 0, band + 181, 740),
                Step("reopen_after_lower", 0, trigger, 680),
                Step("far_exit", 0, 410, 740)
            ]
        case "upper-boundary":
            steps = [
                Step("away", 0, 410, 200),
                Step("above_trigger", 0, band - 1, 330),
                Step("below_trigger", 0, band + 19, 330),
                Step("lower_edge_inside", 0, band + 16, 600),
                Step("far_exit", 0, 410, 700)
            ]
        case "island-regions":
            guard right.minX > left.maxX, screen.safeAreaInsets.top > 0 else { exit(2) }
            let depth = min(12, screen.safeAreaInsets.top / 2)
            let sideOffset = floor((right.minX - left.maxX) / 2 + 13)
            steps = [
                Step("settle_away", 0, 410, 750),
                Step("island_center", 0, depth, 820),
                Step("after_island_exit", 0, 410, 750),
                Step("left_menu_bar", -sideOffset, depth, 700),
                Step("right_near_menu_bar", sideOffset, depth, 700),
                Step("right_far_menu_bar", sideOffset + 90, depth, 700),
                Step("before_below", 0, 410, 620),
                Step("below_island", 0, trigger, 840),
                Step("after_below_exit", 0, 410, 760)
            ]
        case "away":
            steps = [Step("away", 0, 410, 0)]
        case "near-side":
            steps = [Step("near_side", 205, 94, 0)]
        case "enter":
            steps = [Step("under_band", 0, trigger, 0)]
        default:
            fputs("Usage: notch-hover-drive QA_HOST timing|upper-boundary|island-regions|away|near-side|enter\n", stderr)
            exit(2)
        }

        print("mach_time,step,x_pt,y_pt")
        for step in steps {
            guard !product.isTerminated,
                  sessionUnlocked(),
                  NSRunningApplication.runningApplications(withBundleIdentifier: personalID).isEmpty,
                  !CGEventSource.buttonState(.combinedSessionState, button: .left) else { exit(3) }
            let point = CGPoint(x: x + step.dx, y: bounds.minY + step.y)
            guard bounds.contains(point),
                  let event = CGEvent(mouseEventSource: nil, mouseType: .mouseMoved,
                                     mouseCursorPosition: point, mouseButton: .left) else { exit(4) }
            let time = mach_absolute_time()
            guard CGWarpMouseCursorPosition(point) == .success else { exit(4) }
            event.post(tap: .cghidEventTap)
            print("\(time),\(step.name),\(point.x),\(point.y)")
            fflush(stdout)
            if step.hold > 0 { Thread.sleep(forTimeInterval: Double(step.hold) / 1_000) }
        }
    }
}
