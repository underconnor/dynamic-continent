import AppKit
import ObjectiveC
import QuartzCore

@main
@MainActor
private enum NotchAccessibilityChecks {
    static func main() {
        guard Bundle.main.bundleIdentifier == "kr.flyjung.DynamicContinent.QA.NotchAccessibility",
              CommandLine.arguments.count == 2 else {
            fatalError("Run QA/check-notch-accessibility.sh with an evidence directory.")
        }
        let output = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
        let app = NSApplication.shared
        app.setActivationPolicy(.prohibited)
        Task { @MainActor in
            do {
                try await check(output)
                exit(EXIT_SUCCESS)
            } catch {
                FileHandle.standardError.write(Data("Notch accessibility QA: \(error)\n".utf8))
                exit(EXIT_FAILURE)
            }
        }
        app.run()
    }

    private static func check(_ output: URL) async throws {
        let workspace = NSWorkspace.shared
        let motion = WorkspaceFlag(#selector(getter: NSWorkspace.accessibilityDisplayShouldReduceMotion))
        let contrast = WorkspaceFlag(#selector(getter: NSWorkspace.accessibilityDisplayShouldIncreaseContrast))
        defer { contrast.restore(); motion.restore() }
        motion.set(false)
        contrast.set(false)
        precondition(!workspace.accessibilityDisplayShouldReduceMotion && !workspace.accessibilityDisplayShouldIncreaseContrast)

        let frame = NSRect(x: 0, y: 0, width: 404, height: 434)
        let canvas = NSView(frame: frame)
        canvas.wantsLayer = true
        canvas.layer?.backgroundColor = NSColor(srgbRed: 0.24, green: 0.28, blue: 0.34, alpha: 1).cgColor
        let window = NotchPanel(content: canvas, level: .floating, acceptsKeyboard: true)
        let right = NSScreen.screens.map { $0.frame.maxX }.max() ?? 0
        window.setFrame(frame.offsetBy(dx: right + 1024, dy: 0), display: false)
        window.orderBack(nil)
        defer { window.orderOut(nil) }
        precondition(window.isVisible && NSScreen.screens.allSatisfy { !window.frame.intersects($0.frame) })

        let shelf = NotchShelfView(onAction: { _ in }, onPage: { _ in })
        let drop = NotchFileDropView(onDrop: { _, _, _ in false }, onDragFinished: {})
        canvas.addSubview(shelf)
        canvas.addSubview(drop)
        shelf.frame = NSRect(x: 24, y: 174, width: NotchShelfView.panelSize.width, height: NotchShelfView.panelSize.height)
        drop.frame = NSRect(x: 46, y: 24, width: 312, height: 126)
        shelf.update(state: NotchShelfState(trayCount: 2), page: .tools, feedback: nil, animated: false)
        shelf.setExpanded(true, animated: false)
        shelf.focusFirstControl()
        let focused = window.firstResponder as? NSView
        precondition(focused?.accessibilityLabel() == "도구")
        drop.setDestinationActive(true)
        canvas.layoutSubtreeIfNeeded()

        let shelfLayer = shelf.layer!
        let dropLayer = drop.subviews[0].layer!
        let shelfOutline = outline(in: shelfLayer)
        let dropOutline = outline(in: dropLayer)
        let fullShelf = shape(in: shelfLayer)
        let fullDrop = shape(in: dropLayer)
        let shelfAnchor = shelf.popoverAnchor
        precondition(fullShelf.size == shelf.bodySize && fullDrop.size == NSSize(width: 312, height: 90))
        precondition(shelfOutline.strokeColor?.alpha == 0.12 && dropOutline.strokeColor == nil)

        drop.setGuideVisible(true, animated: false)
        try capture(canvas, named: "notch-standard", in: output)
        drop.setGuideVisible(false, animated: false)
        drop.setGuideVisible(true)
        precondition(dropLayer.animation(forKey: "notchSize") is CASpringAnimation)
        var finished = false
        shelf.setExpanded(false, animated: true) { finished = true }
        precondition(Mirror(reflecting: shelf).children.first { $0.label == "displayLink" }?.value as? CADisplayLink != nil)

        motion.set(true)
        precondition(workspace.accessibilityDisplayShouldReduceMotion)
        shelf.updateAccessibilityAppearance()
        drop.updateAccessibilityAppearance()
        checkFade(on: shelfLayer, key: "reducedMotion", from: 1, to: 0)
        precondition(shape(in: shelfLayer) == fullShelf && shelf.popoverAnchor == shelfAnchor)
        precondition(dropLayer.animation(forKey: "notchSize") == nil && CATransform3DIsIdentity(dropLayer.transform))
        drop.setGuideVisible(false)
        checkFade(on: dropLayer, key: "notchOpacity", from: 1, to: 0)
        precondition(shape(in: dropLayer) == fullDrop && CATransform3DIsIdentity(dropLayer.transform))
        precondition(drop.hitTest(NSPoint(x: drop.frame.midX, y: drop.frame.minY + 45)) === drop)
        precondition(drop.hitTest(NSPoint(x: drop.frame.midX, y: drop.frame.minY + 94)) == nil)
        precondition(drop.hitTest(NSPoint(x: drop.frame.midX, y: drop.frame.minY + 112)) === drop)
        precondition(window.firstResponder === focused)
        print("PASS injecting Reduce Motion mid-transition removes transform animations, retains both full silhouettes, the shelf popover anchor and both drop targets")

        try await wait { finished }
        precondition(shape(in: shelfLayer).isEmpty)
        shelf.setExpanded(true, animated: true)
        checkFade(on: shelfLayer, key: "reducedMotion", from: 0, to: 1)
        precondition(shape(in: shelfLayer) == fullShelf && shelf.popoverAnchor == shelfAnchor)
        try await wait { shelfLayer.animation(forKey: "reducedMotion") == nil }

        contrast.set(true)
        precondition(workspace.accessibilityDisplayShouldIncreaseContrast)
        shelf.updateAccessibilityAppearance()
        drop.updateAccessibilityAppearance()
        drop.setGuideVisible(true)
        checkFade(on: dropLayer, key: "notchOpacity", from: 0, to: 1)
        precondition(shelfOutline.strokeColor?.alpha == 0.68 && (dropOutline.strokeColor?.alpha ?? 0) > 0.5)
        precondition(shape(in: shelfLayer) == fullShelf && shelf.popoverAnchor == shelfAnchor &&
                     shape(in: dropLayer) == fullDrop && CATransform3DIsIdentity(dropLayer.transform))
        precondition(window.firstResponder === focused)
        window.selectNextKeyView(nil)
        precondition((window.firstResponder as? NSView)?.accessibilityLabel() == "설정")
        window.selectPreviousKeyView(nil)
        precondition(window.firstResponder === focused)
        print("PASS Increase Contrast changes both outlines, retains geometry and current focus, and preserves forward and reverse keyboard navigation")

        drop.setGuideVisible(true, animated: false)
        try capture(canvas, named: "notch-increased-contrast", in: output)
        contrast.set(false)
        shelf.updateAccessibilityAppearance()
        drop.updateAccessibilityAppearance()
        precondition(shelfOutline.strokeColor?.alpha == 0.12 && dropOutline.strokeColor == nil)
        print("PASS restoring standard contrast returns both outlines to their original values")
    }

    private static func outline(in layer: CALayer) -> CAShapeLayer {
        layer.sublayers!.compactMap { $0 as? CAShapeLayer }.first { $0.lineWidth == 2 }!
    }

    private static func shape(in layer: CALayer) -> NSRect {
        (layer.mask as! CAShapeLayer).path!.boundingBoxOfPath
    }

    private static func checkFade(on layer: CALayer, key: String, from: Float, to: Float) {
        let animation = layer.animation(forKey: key) as? CABasicAnimation
        precondition(Set(layer.animationKeys() ?? []) == [key] && animation?.keyPath == "opacity")
        precondition(animation?.fromValue as? Float == from && animation?.toValue as? Float == to)
    }

    private static func wait(_ condition: () -> Bool) async throws {
        for _ in 0..<50 {
            if condition() { return }
            try await Task.sleep(for: .milliseconds(20))
        }
        preconditionFailure("Shelf fade did not settle")
    }

    private static func capture(_ view: NSView, named name: String, in output: URL) throws {
        view.layoutSubtreeIfNeeded()
        view.displayIfNeeded()
        CATransaction.flush()
        let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds)!
        view.cacheDisplay(in: view.bounds, to: bitmap)
        try bitmap.representation(using: .png, properties: [:])!.write(to: output.appendingPathComponent(name + ".png"))
    }

    private final class WorkspaceFlag {
        private let method: Method
        private let original: IMP
        private var replacement: IMP?

        init(_ selector: Selector) {
            method = class_getInstanceMethod(NSWorkspace.self, selector)!
            original = method_getImplementation(method)
        }

        func set(_ flag: Bool) {
            let getter: @convention(block) (AnyObject) -> Bool = { _ in flag }
            let implementation = imp_implementationWithBlock(getter)
            method_setImplementation(method, implementation)
            if let replacement { imp_removeBlock(replacement) }
            replacement = implementation
        }

        func restore() {
            method_setImplementation(method, original)
            if let replacement { imp_removeBlock(replacement) }
            replacement = nil
        }
    }
}
