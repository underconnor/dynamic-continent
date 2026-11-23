import AppKit
import CoreGraphics

@MainActor
private final class BackdropPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }
}

@MainActor
private final class FocusFixture {
    let window: NSWindow

    init(screen: NSScreen) {
        let bounds = screen.visibleFrame
        let frame = NSRect(x: bounds.maxX - 414, y: bounds.midY - 100, width: 374, height: 200)
        window = NSWindow(contentRect: frame, styleMask: [.titled, .closable, .miniaturizable, .resizable],
                          backing: .buffered, defer: false)
        window.title = "Notch QA focus fixture"
        window.collectionBehavior = [.fullScreenPrimary]
        window.isReleasedWhenClosed = false
        let view = NSView()
        let heading = NSTextField(labelWithString: "합성 발표 창")
        heading.font = .systemFont(ofSize: 22, weight: .semibold)
        let status = NSTextField(labelWithString: "합성 전면 확인")
        status.setAccessibilityLabel("합성 전면 확인")
        let switchSpace = NSButton(title: "합성 전체 화면 전환", target: self, action: #selector(toggleFullScreen))
        let stack = NSStackView(views: [heading, status, switchSpace])
        stack.orientation = .vertical
        stack.alignment = .centerX
        stack.spacing = 16
        stack.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            stack.centerYAnchor.constraint(equalTo: view.centerYAnchor)
        ])
        window.contentView = view
    }

    @objc private func toggleFullScreen() { window.toggleFullScreen(nil) }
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

        var arguments = Array(CommandLine.arguments.dropFirst())
        let focusFixture = arguments.last == "--focus-fixture" ? FocusFixture(screen: screen) : nil
        if focusFixture != nil { arguments.removeLast() }
        let motion = arguments.first == "--motion"
        var width: CGFloat = 416
        var height: CGFloat = 168
        if motion {
            guard arguments.count == 3, let requestedWidth = Int(arguments[1]),
                  (340...720).contains(requestedWidth), let requestedHeight = Int(arguments[2]),
                  (140...760).contains(requestedHeight) else { exit(2) }
            width = CGFloat(requestedWidth)
            height = CGFloat(requestedHeight)
        }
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
        panel.backgroundColor = motion
            ? NSColor(srgbRed: 0.52, green: 0.54, blue: 0.56, alpha: 1)
            : .windowBackgroundColor
        panel.title = "Notch QA neutral backdrop"
        DispatchQueue.main.async {
            panel.orderFrontRegardless()
            focusFixture?.window.orderFrontRegardless()
            print("notch_backdrop_ready pid=\(ProcessInfo.processInfo.processIdentifier)")
            fflush(stdout)
        }
        withExtendedLifetime((panel, focusFixture)) { app.run() }
    }
}
