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

private final class FixturePanel: NSPanel {
    var shown = true {
        didSet { NotificationCenter.default.post(name: NSWindow.didChangeOcclusionStateNotification, object: self) }
    }

    override var isVisible: Bool { shown }
    override var occlusionState: NSWindow.OcclusionState { shown ? [.visible] : [] }
}

@main
@MainActor
private enum MirrorChecks {
    static func main() {
        let app = NSApplication.shared
        app.setActivationPolicy(.prohibited)
        Task {
            do {
                let folder = CommandLine.arguments.dropFirst().first.map { URL(fileURLWithPath: $0) }
                if let folder { try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true) }
                try await checkPermissionAndStaleUpdates()
                try await checkEmbedded(snapshots: folder)
                print("PASS: offscreen panel layout and mirroring, same-window navigation, HUD and app deactivation, permission and stale callbacks")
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
        model.setPresented(true)
        try require(source.requests == 0 && source.starts == 0 && promptChanges.isEmpty, "opening alone does not prompt")

        model.requestPermission()
        try require(promptChanges == [true] && source.requests == 0, "prompt callback runs synchronously before the request")
        try await eventually("explicit action prompts") { source.requests == 1 }
        model.requestPermission()
        try require(source.requests == 1 && promptChanges == [true], "a pending request cannot be repeated")
        model.setPresented(false)
        try require(promptChanges == [true, false], "ending the presentation clears a pending prompt immediately")
        source.resolvePermission(.authorized)
        model.setVisible(false)
        model.setVisible(true)
        await Task.yield()
        try require(source.starts == 0, "a visibility signal after the detail disappears cannot start capture")

        model.setPresented(true)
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

    private static func checkEmbedded(snapshots: URL?) async throws {
        let panel = FixturePanel(contentRect: CGRect(x: -8000, y: -8000, width: 420, height: 220),
                                 styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        let slot = NSView(frame: CGRect(x: 0, y: 0, width: 420, height: 220))
        panel.contentView = slot

        let source = FixtureSource(.authorized)
        let model = ShelfMirrorModel(source: source)
        let detail = push(model, into: slot)
        try await eventually("the embedded detail mounts in the offscreen panel") {
            mirrorSurface(in: detail)?.window === panel
        }
        try require(!NSApp.isActive && source.starts == 0, "an inactive application cannot start a new embedded run")
        postActivation(true)
        try await eventually("an active, mounted detail starts capture") { source.starts == 1 }
        let feed = syntheticPreview()
        source.deliver(feed)
        try await eventually("synthetic layer is mounted") { feed.superlayer != nil }
        guard let surface = mirrorSurface(in: detail), let layer = surface.layer,
              let image = render(layer) else { throw Failure("synthetic preview did not render") }
        try require(abs(surface.bounds.width - 220 * 4.0 / 3.0) < 1 && abs(surface.bounds.height - 220) < 1,
                    "preview fits 4:3 and uses the full height without an extra header, found \(surface.bounds.size)")
        let mirrored = NSBitmapImageRep(cgImage: image)
        let left = mirrored.colorAt(x: image.width / 4, y: image.height / 2)
        let right = mirrored.colorAt(x: image.width * 3 / 4, y: image.height / 2)
        try require(left.map { $0.blueComponent > $0.redComponent } == true
                    && right.map { $0.redComponent > $0.blueComponent } == true,
                    "synthetic red and blue sides must be horizontally reversed")
        try snapshot(detail, named: "preview", in: snapshots)

        detail.frame.size = NSSize(width: 230, height: 220)
        try await eventually("a narrower detail fits the preview to its width") {
            detail.layoutSubtreeIfNeeded()
            return abs(surface.bounds.width - 230) < 1 && abs(surface.bounds.height - 172.5) < 1
        }
        try snapshot(detail, named: "narrow", in: snapshots)

        panel.shown = false
        try require(source.stops == 1 && feed.superlayer == nil, "a HUD hiding the panel releases and clears the preview")
        postActivation(true)
        await Task.yield()
        try require(source.starts == 1, "a hidden panel cannot resume when the app is activated")
        panel.shown = true
        try await eventually("a shown panel with the same detail resumes capture") { source.starts == 2 }

        postActivation(false)
        try require(source.stops == 2, "deactivating the app releases capture")
        postActivation(true)
        try await eventually("an active app can resume its visible detail") { source.starts == 3 }

        let workspace = NSWorkspace.shared.notificationCenter
        workspace.post(name: NSWorkspace.willSleepNotification, object: nil)
        workspace.post(name: NSWorkspace.screensDidSleepNotification, object: nil)
        try require(source.stops == 3, "simulated sleep releases capture")
        workspace.post(name: NSWorkspace.didWakeNotification, object: nil)
        await Task.yield()
        try require(source.starts == 3, "system wake alone cannot restart with screens asleep")
        workspace.post(name: NSWorkspace.screensDidWakeNotification, object: nil)
        try await eventually("screen wake resumes a still-visible detail") { source.starts == 4 }

        workspace.post(name: NSWorkspace.sessionDidResignActiveNotification, object: nil)
        try require(source.stops == 4, "simulated session switch releases capture")
        workspace.post(name: NSWorkspace.sessionDidBecomeActiveNotification, object: nil)
        try await eventually("active session can resume the visible detail") { source.starts == 5 }

        let backPage = NSView(frame: slot.bounds)
        detail.removeFromSuperview()
        slot.addSubview(backPage)
        try require(source.stops == 5 && backPage.window === panel && detail.window == nil && panel.isVisible,
                    "same-window Back removes the detail and releases capture without closing the panel")
        let staleFeed = syntheticPreview()
        source.deliver(staleFeed)
        postActivation(true)
        await Task.yield()
        try require(source.starts == 5 && staleFeed.superlayer == nil,
                    "the previous detail cannot display a late frame after Back")
        backPage.removeFromSuperview()
        slot.addSubview(detail)
        detail.layoutSubtreeIfNeeded()
        try await eventually("returning to a retained detail starts one fresh run") { source.starts == 6 }
        detail.removeFromSuperview()
        try require(source.stops == 6, "removing the detail again releases the new run")

        try await checkEmbeddedPermission(in: slot, panel: panel, switchTabs: false)
        try await checkEmbeddedPermission(in: slot, panel: panel, switchTabs: true)

        for (name, access) in [("permission", AVAuthorizationStatus.notDetermined),
                               ("denied", .denied), ("restricted", .restricted), ("unavailable", .authorized)] {
            let fixture = FixtureSource(access)
            let model = ShelfMirrorModel(source: fixture)
            let detail = push(model, into: slot)
            defer { detail.removeFromSuperview() }
            postActivation(true)
            try await eventually("\(name) state appears in the embedded detail") {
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
            try await Task.sleep(for: .milliseconds(50))
            try snapshot(detail, named: name, in: snapshots)
        }
    }

    private static func checkEmbeddedPermission(in slot: NSView, panel: FixturePanel, switchTabs: Bool) async throws {
        let source = FixtureSource(.notDetermined)
        var promptChanges: [Bool] = []
        let model = ShelfMirrorModel(source: source) { promptChanges.append($0) }
        let detail = push(model, into: slot)
        defer { detail.removeFromSuperview() }
        postActivation(true)
        try await eventually("the embedded mirror offers the permission action") {
            if case .needsPermission = model.state { return true }
            return false
        }
        model.requestPermission()
        try require(promptChanges == [true] && source.requests == 0, "callback is emitted before asking for permission")
        try await eventually("the synthetic permission request is pending") { source.requests == 1 }

        if switchTabs {
            let otherTab = NSView(frame: slot.bounds)
            detail.removeFromSuperview()
            slot.addSubview(otherTab)
            defer { otherTab.removeFromSuperview() }
            try require(promptChanges == [true, false] && otherTab.window === panel,
                        "switching tabs in the panel ends the pending prompt callback")
            source.resolvePermission(.authorized)
            postActivation(true)
            await Task.yield()
            try require(source.starts == 0 && promptChanges == [true, false],
                        "a late permission reply cannot restart the old tab")
            return
        }

        postActivation(false)
        panel.shown = false
        try require(promptChanges == [true], "temporarily hiding the panel keeps the pending prompt callback")
        source.resolvePermission(.authorized)
        try await eventually("the permission reply clears the callback") { promptChanges == [true, false] }
        try require(source.starts == 0, "granting permission does not revive the hidden detail")
        panel.shown = true
        await Task.yield()
        try require(source.starts == 0, "showing the panel while the app is inactive cannot start capture")
        postActivation(true)
        try await eventually("returning to an authorized, visible embedded mirror starts capture") { source.starts == 1 }
    }

    private static func push(_ model: ShelfMirrorModel, into slot: NSView) -> NSHostingView<ShelfMirrorView> {
        let detail = NSHostingView(rootView: ShelfMirrorView(model: model, embedded: true) { size in
            slot.frame.size = size
        })
        detail.frame = slot.bounds
        slot.addSubview(detail)
        detail.layoutSubtreeIfNeeded()
        return detail
    }

    private static func postActivation(_ active: Bool) {
        let name = active ? NSApplication.didBecomeActiveNotification : NSApplication.didResignActiveNotification
        NotificationCenter.default.post(name: name, object: NSApp)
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
    private static func snapshot(_ view: NSView, named name: String, in folder: URL?) throws {
        guard let folder else { return }
        guard let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds) else {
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
