import AppKit
import CoreGraphics

@MainActor
private final class BackdropPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }
}

@main
private enum NotchBackdrop {
    @MainActor
    static func main() {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        let displayKey = NSDeviceDescriptionKey("NSScreenNumber")
        guard let screen = NSScreen.screens.first(where: {
            guard let id = ($0.deviceDescription[displayKey] as? NSNumber)?.uint32Value else { return false }
            return CGDisplayIsBuiltin(id) != 0
        }) else { exit(2) }

        let width: CGFloat = 416
        let height: CGFloat = 168
        let frame = NSRect(x: screen.frame.midX - width / 2, y: screen.frame.maxY - height,
                           width: width, height: height)
        let panel = BackdropPanel(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel],
                                  backing: .buffered, defer: false)
        // Above ordinary app windows and below the tested floating shelf.
        panel.level = NSWindow.Level(rawValue: CommandLine.arguments.contains("--drop")
            ? Int(CGWindowLevelForKey(.mainMenuWindow)) - 1
            : NSWindow.Level.normal.rawValue + 2)
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        panel.isOpaque = true
        panel.hasShadow = false
        panel.ignoresMouseEvents = true
        panel.hidesOnDeactivate = false
        panel.backgroundColor = .windowBackgroundColor
        panel.title = "Notch QA neutral backdrop"
        DispatchQueue.main.async {
            panel.orderFrontRegardless()
            print("notch_backdrop_ready pid=\(ProcessInfo.processInfo.processIdentifier)")
            fflush(stdout)
        }
        withExtendedLifetime(panel) { app.run() }
    }
}
