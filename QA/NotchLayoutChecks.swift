import AppKit

@main
@MainActor
private enum NotchLayoutChecks {
    static func main() {
        NSApplication.shared.setActivationPolicy(.prohibited)
        guard let geometry = NotchDropGeometry.current() else {
            fatalError("The layout check requires a connected display.")
        }
        let size = geometry.dropFrame.size
        let viewBounds = NSRect(origin: .zero, size: size)
        let container = NSView(frame: viewBounds)
        let drop = NotchFileDropView(onDrop: { _, _, _ in false }, onDragFinished: {})
        container.addSubview(drop)
        drop.frame = viewBounds
        drop.setGuideWidth(geometry.topGuideWidth)
        drop.layoutSubtreeIfNeeded()
        drop.setDestinationActive(true)

        let lowerTop = NotchDropGeometry.cardHeight
        let gap = NotchDropGeometry.gapBelowNotch
        precondition(gap >= 8, "Keep the lower island visibly separate.")
        for feedback in [false, true] {
            let shelf = geometry.shelfFrame(showsFeedback: feedback)
            precondition(shelf.midX == geometry.dropFrame.midX)
            precondition(shelf.maxY == geometry.dropFrame.minY + lowerTop)
        }

        let middle = viewBounds.midX
        for expanded in [false, true, false] {
            drop.setGuideVisible(expanded, animated: false)
            precondition(drop.hitTest(NSPoint(x: middle, y: lowerTop / 2)) === drop)
            precondition(drop.hitTest(NSPoint(x: middle, y: (lowerTop + gap + size.height) / 2)) === drop)
            precondition(drop.hitTest(NSPoint(x: middle, y: lowerTop + gap / 2)) == nil)
            precondition(drop.hitTest(NSPoint(x: 1, y: lowerTop - 1)) == nil)
        }
        guard let surface = drop.subviews.first, let layer = surface.layer else {
            fatalError("The drop surface needs a compositor layer.")
        }
        // AppKit view-backed layers can anchor at (0, 0). A center-anchored
        // scale would make the capsule visibly jump left or down on this Mac.
        let upperMiddle = surface.convertToLayer(NSPoint(x: surface.bounds.midX, y: surface.bounds.maxY))
        let anchorX = layer.bounds.width * layer.anchorPoint.x
        let anchorY = layer.bounds.height * layer.anchorPoint.y
        let transform = layer.transform
        let x = (upperMiddle.x - anchorX) * transform.m11 + transform.m41 + anchorX
        let y = (upperMiddle.y - anchorY) * transform.m22 + transform.m42 + anchorY
        precondition(abs(x - upperMiddle.x) < 0.01 && abs(y - upperMiddle.y) < 0.01)
        print("Passed top-center anchor, detached capsule, stable camera and capsule hits, clear gap, and rounded corners.")
    }
}
