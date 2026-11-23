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
        print("Passed detached capsule alignment, camera and capsule hits, clear gap, and rounded corners.")
    }
}
