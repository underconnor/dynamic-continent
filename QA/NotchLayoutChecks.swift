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
        var session = ShelfSessionAvailability()
        session.screensAwake = false
        session.systemAwake = false
        session.systemAwake = true
        precondition(!session.allowsInteraction)
        session.sessionActive = false
        session.screensAwake = true
        precondition(!session.allowsInteraction)
        session.sessionActive = true
        precondition(session.allowsInteraction)
        precondition(gap >= 8, "Keep the lower island visibly separate.")
        let trigger = geometry.trigger(for: .belowMenuBar)
        precondition(geometry.trigger(for: .manual).isNull)
        precondition(!trigger.contains(NSPoint(x: geometry.hoverFrame.midX, y: geometry.hoverFrame.midY)))
        precondition(trigger.midX == geometry.dropFrame.midX)
        let anchor = geometry.systemAnchor
        let compact = CGRect(x: anchor.x - 95, y: anchor.y, width: 190, height: geometry.systemBandHeight)
        let expanded = CGRect(x: anchor.x - 145, y: anchor.y, width: 290, height: geometry.systemBandHeight + 85)
        precondition(!geometry.isExpandedSystemSurface(compact, level: 25, alpha: 1))
        precondition(geometry.isExpandedSystemSurface(expanded, level: 25, alpha: 1))
        precondition(!geometry.isExpandedSystemSurface(expanded.offsetBy(dx: 450, dy: 0), level: 25, alpha: 1))
        precondition(!geometry.isExpandedSystemSurface(expanded, level: 25, alpha: 0))
        var priority = ShelfSystemPriority()
        precondition(!priority.shouldYield(at: 1, overlappingPicker: false, committingDrop: false) { false })
        precondition(!priority.shouldYield(at: 1.02, overlappingPicker: false, committingDrop: false) { fatalError("Cached") })
        precondition(priority.shouldYield(at: 1.03, overlappingPicker: false, committingDrop: true) { true })
        precondition(priority.shouldYield(at: 1.04, overlappingPicker: true, committingDrop: true) { fatalError("Already sharing") })
        precondition(!priority.shouldYield(at: 1.20, overlappingPicker: false, committingDrop: false) { false })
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
