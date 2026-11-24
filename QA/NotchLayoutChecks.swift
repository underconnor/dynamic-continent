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
        let island = geometry.hoverFrame
        let lane = geometry.belowMenuBarHoverFrame
        let islandPoint = NSPoint(x: island.midX, y: island.maxY - 5)
        let lowerPoint = NSPoint(x: lane.midX, y: lane.minY + 1)
        let menuPoint = NSPoint(x: island.maxX + 12, y: islandPoint.y)
        let lowerOutsidePoint = NSPoint(x: lane.maxX + 12, y: lowerPoint.y)
        precondition(island.midX == geometry.dropFrame.midX && lane.midX == island.midX)
        let sideInset = min(8, floor(geometry.topGuideWidth / 8))
        let hasNotch = geometry.allowsIslandClick(at: islandPoint)
        precondition(island.width == geometry.topGuideWidth - (hasNotch ? 0 : 2 * sideInset) &&
                     lane.size == NSSize(width: 94, height: 12))
        if hasNotch {
            for point in [NSPoint(x: island.minX, y: island.maxY), NSPoint(x: island.maxX - 0.25, y: island.minY + 0.25)] {
                precondition(geometry.allowsHover(at: point, placement: .notch) && geometry.allowsIslandClick(at: point))
            }
            precondition(!geometry.allowsHover(at: NSPoint(x: island.midX, y: island.minY), placement: .notch))
        }
        let oldCameraEdge = hasNotch ? NSPoint(x: island.midX, y: island.minY - 1)
            : NSPoint(x: island.maxX + 2, y: islandPoint.y)
        let oldLaneEdge = NSPoint(x: lane.maxX + 3, y: lane.midY)
        let oldLaneBottom = NSPoint(x: lane.midX, y: lane.minY - 2)
        for point in [oldCameraEdge, oldLaneEdge, oldLaneBottom] {
            precondition(!geometry.allowsHover(at: point, placement: .belowMenuBar))
            precondition(geometry.allowsHover(at: point, placement: .belowMenuBar, continuing: true))
            precondition(geometry.approachFrame.contains(point))
        }
        precondition(geometry.allowsHover(at: islandPoint, placement: .belowMenuBar))
        precondition(geometry.allowsHover(at: lowerPoint, placement: .belowMenuBar))
        precondition(geometry.allowsHover(at: islandPoint, placement: .notch))
        precondition(!geometry.allowsHover(at: lowerPoint, placement: .notch))
        precondition(!geometry.allowsHover(at: islandPoint, placement: .manual))
        precondition(!geometry.allowsHover(at: lowerPoint, placement: .manual))
        precondition(!geometry.allowsHover(at: menuPoint, placement: .belowMenuBar))
        precondition(!geometry.allowsHover(at: lowerOutsidePoint, placement: .belowMenuBar))
        let anchor = geometry.systemAnchor
        let compact = CGRect(x: anchor.x - 95, y: anchor.y, width: 190, height: geometry.systemBandHeight)
        let expanded = CGRect(x: anchor.x - 145, y: anchor.y, width: 290, height: geometry.systemBandHeight + 85)
        precondition(!geometry.isExpandedSystemSurface(compact, level: 25, alpha: 1))
        precondition(geometry.isExpandedSystemSurface(expanded, level: 25, alpha: 1))
        precondition(!geometry.isExpandedSystemSurface(expanded.offsetBy(dx: 450, dy: 0), level: 25, alpha: 1))
        precondition(!geometry.isExpandedSystemSurface(expanded, level: 25, alpha: 0))
        let shallow = CGRect(x: anchor.x - 90, y: anchor.y, width: 180, height: geometry.systemBandHeight + 40)
        precondition(geometry.isTransientSystemSurface(shallow, owner: "com.apple.controlcenter"))
        precondition(geometry.isTransientSystemSurface(shallow, owner: "com.apple.OSDUIHelper"))
        precondition(!geometry.isTransientSystemSurface(shallow, owner: "com.apple.WindowManager"))
        precondition(!geometry.isTransientSystemSurface(shallow.offsetBy(dx: 16, dy: 0), owner: "com.apple.controlcenter"))
        precondition(!geometry.isTransientSystemSurface(expanded, owner: "com.apple.controlcenter"))
        precondition(!geometry.allowsIslandClick(at: lowerPoint) && !geometry.allowsIslandClick(at: menuPoint))
        if NSScreen.screens.contains(where: { $0.auxiliaryTopLeftArea != nil && $0.auxiliaryTopRightArea != nil }) {
            precondition(geometry.allowsIslandClick(at: islandPoint))
        }
        var priority = ShelfSystemPriority()
        precondition(priority.current(at: 1, recheck: false, tracking: false) { .clear } == .clear)
        precondition(priority.current(at: 1.02, recheck: false, tracking: false) { fatalError("Cached") } == .clear)
        precondition(priority.current(at: 1.03, recheck: true, tracking: true) { .priority } == .priority)
        precondition(priority.current(at: 1.04, recheck: false, tracking: true) { fatalError("Cached") } == .priority)
        precondition(priority.current(at: 1.10, recheck: false, tracking: true) { .indicator } == .indicator)
        for feedback in [false, true] {
            let shelf = geometry.shelfFrame(showsFeedback: feedback)
            precondition(shelf.midX == geometry.dropFrame.midX)
            precondition(shelf.maxY == geometry.dropFrame.minY + lowerTop)
        }

        let middle = viewBounds.midX
        for expanded in [false, true, false] {
            drop.setGuideVisible(expanded, animated: false)
            precondition(drop.hitTest(NSPoint(x: middle, y: lowerTop / 2)) === drop)
            let cameraY = (lowerTop + gap + size.height) / 2
            precondition(drop.hitTest(NSPoint(x: middle, y: cameraY)) === drop)
            precondition(drop.hitTest(NSPoint(x: middle + geometry.topGuideWidth / 2 + 5, y: cameraY)) === drop)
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
        print("Default hover uses the physical notch or notchless fallback. Optional below-menu hover remains separate.")
        print("island=\(island) below_menu=\(lane) inside=\(islandPoint) below=\(lowerPoint) outside_menu=\(menuPoint)")
        print("Passed top-center anchor, detached capsule, stable camera and capsule hits, clear gap, and rounded corners.")
    }
}
