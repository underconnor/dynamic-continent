import AppKit
import CoreGraphics

/// A deliberately empty studio background. Only the product supplies interface elements.
final class Paper: NSView {
    override func draw(_ rect: NSRect) {
        let colors = [
            NSColor(srgbRed:0.58,green:0.64,blue:0.78,alpha:1),
            NSColor(srgbRed:0.78,green:0.82,blue:0.91,alpha:1),
            NSColor(srgbRed:0.90,green:0.90,blue:0.95,alpha:1),
            NSColor(srgbRed:0.95,green:0.93,blue:0.91,alpha:1),
        ]
        NSGradient(colors:colors)?.draw(in:bounds,angle:-35)
    }
}
final class PaperWindow: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }
}
@main @MainActor enum Backdrop {
    static func main() {
        let app = NSApplication.shared
        guard let id = Bundle.main.bundleIdentifier,
              id.hasPrefix("kr.flyjung.DynamicContinent.QA.Press039."),
              id.hasSuffix(".StudioPaper"),
              let screen = NSScreen.screens.first(where: {
                  guard let number = $0.deviceDescription[.init("NSScreenNumber")] as? NSNumber else { return false }
                  return CGDisplayIsBuiltin(number.uint32Value) != 0
              }) else { exit(2) }
        app.setActivationPolicy(.prohibited)
        let frame = NSRect(x:screen.frame.midX - 544, y:screen.frame.maxY - 700, width:1088, height:700)
        let paper = PaperWindow(contentRect:frame,styleMask:[.borderless,.nonactivatingPanel],backing:.buffered,defer:false)
        paper.contentView = Paper(frame:NSRect(origin:.zero,size:frame.size))
        paper.isOpaque = true
        paper.isFloatingPanel = false
        paper.hidesOnDeactivate = false
        paper.hasShadow = false
        paper.ignoresMouseEvents = true
        paper.level = .init(rawValue:Int(CGWindowLevelForKey(.desktopWindow)) + 1)
        paper.collectionBehavior = [.canJoinAllSpaces,.stationary,.ignoresCycle]
        paper.title = "Dynamic Continent press background"
        paper.orderFrontRegardless()
        withExtendedLifetime(paper) { app.run() }
    }
}
