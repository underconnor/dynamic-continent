import AppKit
import AVFoundation
import SwiftUI

@MainActor
private final class FixtureSource: ShelfMirrorSource {
    var authorization: AVAuthorizationStatus
    private(set) var requests = 0
    private(set) var stops = 0
    private var permission: CheckedContinuation<Void, Never>?
    private var updates: [@MainActor @Sendable (CALayer?) -> Void] = []

    init(_ authorization: AVAuthorizationStatus) {
        self.authorization = authorization
    }

    var starts: Int { updates.count }

    func requestAccess() async {
        requests += 1
        await withCheckedContinuation { permission = $0 }
    }

    func resolvePermission(_ status: AVAuthorizationStatus) {
        authorization = status
        permission?.resume()
        permission = nil
    }

    func start(_ update: @escaping @MainActor @Sendable (CALayer?) -> Void) {
        updates.append(update)
    }

    func stop() { stops += 1 }

    func deliver(_ layer: CALayer?, from index: Int? = nil) {
        updates[index ?? (starts - 1)](layer)
    }
}

private final class FixtureWindow: NSWindow {
    var obscured = false {
        didSet { NotificationCenter.default.post(name: NSWindow.didChangeOcclusionStateNotification, object: self) }
    }

    override var occlusionState: NSWindow.OcclusionState { obscured ? [] : super.occlusionState }
}

@main
@MainActor
private enum MirrorChecks {
    static func main() {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        Task {
            do {
                let folder = CommandLine.arguments.dropFirst().first.map { URL(fileURLWithPath: $0) }
                if let folder { try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true) }
                try await checkPermissionAndStaleUpdates()
                try await checkPopover(snapshots: folder)
                print("PASS: permission callback and lifecycle, denied/restricted/unavailable UI, synthetic mirroring, occlusion and sleep signals")
                exit(0)
            } catch {
                fputs("FAIL: \(error.localizedDescription)\n", stderr)
                exit(1)
            }
        }
        app.run()
    }

    private static func checkPermissionAndStaleUpdates() async throws {
        let source = FixtureSource(.notDetermined)
        var promptChanges: [Bool] = []
        let model = ShelfMirrorModel(source: source) { promptChanges.append($0) }
        model.requestPermission()
        try require(source.requests == 0 && source.starts == 0 && promptChanges.isEmpty,
                    "hidden mirror can neither prompt nor start")
        model.setVisible(true)
        try require(source.requests == 0 && source.starts == 0 && promptChanges.isEmpty, "opening alone does not prompt")

        model.requestPermission()
        try require(promptChanges == [true] && source.requests == 0, "prompt callback runs synchronously before the request")
        try await eventually("explicit action prompts") { source.requests == 1 }
        model.requestPermission()
        try require(source.requests == 1 && promptChanges == [true], "a pending request cannot be repeated")
        model.endPresentation()
        try require(promptChanges == [true, false], "ending the presentation clears a pending prompt immediately")
        source.resolvePermission(.authorized)
        await Task.yield()
        try require(source.starts == 0, "permission result after close cannot start capture")

        model.setVisible(true)
        try await eventually("reopening with permission starts one run") { source.starts == 1 }
        try require(promptChanges == [true, false], "late permission result cannot emit a second completion callback")
        model.setVisible(false)
        try require(source.stops == 1, "closing while connecting cancels the run")
        model.setVisible(true)
        source.deliver(syntheticPreview(), from: 0)
        try require(model.state.previewLayer == nil, "an earlier run cannot display in the current one")
        source.deliver(nil)
        guard case .unavailable = model.state else { throw Failure("unavailable capture state expected") }
        try require(source.stops == 2, "capture failure releases the run")
    }

    private static func checkPopover(snapshots: URL?) async throws {
        guard let screen = NSScreen.main else { throw Failure("fixture needs a macOS desktop session") }
        let window = FixtureWindow(contentRect: CGRect(x: screen.visibleFrame.midX - 36, y: screen.visibleFrame.maxY - 60,
                                                       width: 72, height: 28),
                                   styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.level = .floating
        window.contentView = NSHostingView(rootView: Text("거울 QA").padding(4))
        window.orderFrontRegardless()
        defer { window.close() }
        guard let anchor = window.contentView else { throw Failure("fixture anchor missing") }

        let source = FixtureSource(.authorized)
        let model = ShelfMirrorModel(source: source)
        let popover = show(model, from: anchor)
        defer { popover.close() }
        try await eventually("visible popover starts capture") { source.starts == 1 }
        let feed = syntheticPreview()
        source.deliver(feed)
        try await eventually("synthetic layer is mounted") { feed.superlayer != nil }
        guard let surface = mirrorSurface(in: popover.contentViewController?.view), let layer = surface.layer,
              let image = render(layer) else { throw Failure("synthetic preview did not render") }
        let mirrored = NSBitmapImageRep(cgImage: image)
        let left = mirrored.colorAt(x: image.width / 4, y: image.height / 2)
        let right = mirrored.colorAt(x: image.width * 3 / 4, y: image.height / 2)
        try require(left.map { $0.blueComponent > $0.redComponent } == true
                    && right.map { $0.redComponent > $0.blueComponent } == true,
                    "synthetic red and blue sides must be horizontally reversed")
        try snapshot(popover, named: "preview", in: snapshots)

        let workspace = NSWorkspace.shared.notificationCenter
        workspace.post(name: NSWorkspace.willSleepNotification, object: nil)
        workspace.post(name: NSWorkspace.screensDidSleepNotification, object: nil)
        try require(source.stops == 1 && feed.superlayer == nil, "simulated sleep stops and clears the preview")
        workspace.post(name: NSWorkspace.didWakeNotification, object: nil)
        await Task.yield()
        try require(source.starts == 1, "system wake alone cannot restart with screens asleep")
        workspace.post(name: NSWorkspace.screensDidWakeNotification, object: nil)
        try await eventually("screen wake resumes a still-visible popover") { source.starts == 2 }

        workspace.post(name: NSWorkspace.sessionDidResignActiveNotification, object: nil)
        try require(source.stops == 2, "simulated session switch stops capture")
        workspace.post(name: NSWorkspace.sessionDidBecomeActiveNotification, object: nil)
        try await eventually("active session can resume the visible popover") { source.starts == 3 }
        popover.close()
        try require(source.stops == 3, "popover close stops capture")
        workspace.post(name: NSWorkspace.didWakeNotification, object: nil)
        await Task.yield()
        try require(source.starts == 3, "wake cannot restart a closed popover")

        try await checkPermissionPopover(from: anchor, closeDuringPrompt: false)
        try await checkPermissionPopover(from: anchor, closeDuringPrompt: true)

        for (name, access) in [("permission", AVAuthorizationStatus.notDetermined),
                               ("denied", .denied), ("restricted", .restricted), ("unavailable", .authorized)] {
            let fixture = FixtureSource(access)
            let model = ShelfMirrorModel(source: fixture)
            let popover = show(model, from: anchor)
            defer { popover.close() }
            try await eventually("\(name) state appears in the popover") {
                switch (access, model.state) {
                case (.notDetermined, .needsPermission), (.denied, .denied),
                     (.restricted, .restricted), (.authorized, .starting): true
                default: false
                }
            }
            if access == .authorized {
                fixture.deliver(nil)
                guard case .unavailable = model.state else { throw Failure("unavailable UI state expected") }
            } else {
                try require(fixture.starts == 0 && fixture.requests == 0, "\(name) UI does not prompt or start capture")
            }
            try await Task.sleep(for: .milliseconds(100))
            try snapshot(popover, named: name, in: snapshots)
        }

        // Drive the documented AppKit signal directly so the check does not
        // depend on WindowServer deciding whether a fixture window is covered.
        let occludedSource = FixtureSource(.authorized)
        let occludedModel = ShelfMirrorModel(source: occludedSource)
        window.contentView = ShelfMirrorSurfaceView(model: occludedModel)
        try await eventually("visible fixture starts a run") { occludedSource.starts == 1 }
        window.obscured = true
        try require(occludedSource.stops == 1 && window.isVisible, "occlusion notification releases the visible window's run")
        window.obscured = false
        try await eventually("occlusion ending resumes capture") { occludedSource.starts == 2 }
        NotificationCenter.default.post(name: NSApplication.didResignActiveNotification, object: NSApp)
        try require(occludedSource.stops == 2, "deactivating the app releases capture")
        NotificationCenter.default.post(name: NSApplication.didBecomeActiveNotification, object: NSApp)
        try await eventually("reactivating with a visible mirror resumes capture") { occludedSource.starts == 3 }
        window.contentView?.isHidden = true
        try require(occludedSource.stops == 3, "hiding the preview view releases capture")
        window.contentView?.isHidden = false
        try await eventually("restoring the detached-check fixture starts capture") { occludedSource.starts == 4 }
        window.contentView = nil
        try require(occludedSource.stops == 4, "detaching the preview surface releases capture")
    }

    private static func checkPermissionPopover(from anchor: NSView, closeDuringPrompt: Bool) async throws {
        let popover = NSPopover()
        let source = FixtureSource(.notDetermined)
        var promptChanges: [Bool] = []
        let model = ShelfMirrorModel(source: source) { [weak popover] in
            promptChanges.append($0)
            popover?.behavior = $0 ? .applicationDefined : .transient
        }
        _ = show(model, from: anchor, in: popover)
        defer { popover.close() }
        try await eventually("open mirror shows the permission action") {
            if case .needsPermission = model.state { return true }
            return false
        }
        model.requestPermission()
        try require(popover.behavior == .applicationDefined && source.requests == 0,
                    "popover is protected before asking for permission")
        try await eventually("fixture system permission request suspends") { source.requests == 1 }
        if closeDuringPrompt {
            popover.animates = true
            popover.close()
            try require(promptChanges == [true, false] && popover.behavior == .transient,
                        "closing the popover restores transient behavior during pending permission")
            source.resolvePermission(.authorized)
            await Task.yield()
            try require(source.starts == 0, "a closed popover cannot start capture after permission is granted")
            return
        }

        NotificationCenter.default.post(name: NSApplication.didResignActiveNotification, object: NSApp)
        try require(promptChanges == [true] && popover.isShown && popover.behavior == .applicationDefined,
                    "temporary deactivation keeps the permission protection on the open popover")
        source.resolvePermission(.authorized)
        try await eventually("permission reply restores transient behavior") {
            promptChanges == [true, false] && popover.behavior == .transient
        }
        try require(popover.isShown && source.starts == 0, "granting permission keeps the popover open and capture paused")
        NotificationCenter.default.post(name: NSApplication.didBecomeActiveNotification, object: NSApp)
        try await eventually("an authorized popover starts when visible again") { source.starts == 1 }
    }

    private static func show(_ model: ShelfMirrorModel, from anchor: NSView, in popover: NSPopover = NSPopover()) -> NSPopover {
        popover.animates = false
        popover.behavior = .transient
        popover.contentViewController = NSHostingController(rootView: ShelfMirrorView(model: model))
        popover.show(relativeTo: anchor.bounds, of: anchor, preferredEdge: .minY)
        return popover
    }

    private static func mirrorSurface(in view: NSView?) -> ShelfMirrorSurfaceView? {
        guard let view else { return nil }
        if let surface = view as? ShelfMirrorSurfaceView { return surface }
        return view.subviews.lazy.compactMap { mirrorSurface(in: $0) }.first
    }

    private static func syntheticPreview() -> CALayer {
        let layer = CALayer()
        let frame = CGContext(data: nil, width: 320, height: 240, bitsPerComponent: 8, bytesPerRow: 0,
                              space: CGColorSpaceCreateDeviceRGB(),
                              bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        frame.setFillColor(red: 0.81, green: 0.30, blue: 0.22, alpha: 1)
        frame.fill(CGRect(x: 0, y: 0, width: 160, height: 240))
        frame.setFillColor(red: 0.13, green: 0.46, blue: 0.68, alpha: 1)
        frame.fill(CGRect(x: 160, y: 0, width: 160, height: 240))
        frame.setFillColor(red: 1, green: 1, blue: 1, alpha: 1)
        frame.fillEllipse(in: CGRect(x: 27, y: 164, width: 46, height: 46))
        layer.contents = frame.makeImage()
        return layer
    }

    private static func render(_ layer: CALayer) -> CGImage? {
        guard let bitmap = CGContext(data: nil, width: Int(layer.bounds.width), height: Int(layer.bounds.height),
                                     bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                     bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        layer.render(in: bitmap)
        return bitmap.makeImage()
    }

    // Render only the fixture content. No WindowServer or screen capture is used.
    private static func snapshot(_ popover: NSPopover, named name: String, in folder: URL?) throws {
        guard let folder else { return }
        guard let view = popover.contentViewController?.view,
              let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds) else {
            throw Failure("cannot render \(name) fixture")
        }
        view.cacheDisplay(in: view.bounds, to: bitmap)
        guard let data = bitmap.representation(using: .png, properties: [:]) else {
            throw Failure("cannot encode \(name) fixture")
        }
        try data.write(to: folder.appendingPathComponent("\(name).png"), options: .atomic)
    }

    private static func eventually(_ description: String, _ condition: () -> Bool) async throws {
        let deadline = ContinuousClock.now + .seconds(3)
        while !condition() {
            try require(ContinuousClock.now < deadline, description)
            try await Task.sleep(for: .milliseconds(20))
        }
    }

    private static func require(_ condition: Bool, _ description: String) throws {
        if !condition { throw Failure(description) }
    }

    private struct Failure: LocalizedError {
        let errorDescription: String?
        init(_ text: String) { errorDescription = text }
    }
}
