import AppKit
import AVFoundation
import os
import SwiftUI

@MainActor
protocol ShelfMirrorSource: AnyObject {
    var authorization: AVAuthorizationStatus { get }
    func requestAccess() async
    func start(_ update: @escaping @MainActor @Sendable (CALayer?) -> Void)
    func stop()
}

@MainActor
final class ShelfMirrorModel: ObservableObject {
    enum State {
        case paused, needsPermission, requesting, denied, restricted, starting, unavailable
        case preview(CALayer)

        var previewLayer: CALayer? {
            if case .preview(let layer) = self { return layer }
            return nil
        }
    }

    @Published private(set) var state: State = .paused
    private let source: any ShelfMirrorSource
    private let onPermissionPrompt: (Bool) -> Void
    private var isPresented = false
    private var surfaceVisible = false
    // The system request can outlast the popover's permission callback.
    private var requestingPermission = false
    private var permissionPromptActive = false
    private var captureID: UUID?

    init(source: any ShelfMirrorSource, onPermissionPrompt: @escaping (Bool) -> Void = { _ in }) {
        self.source = source
        self.onPermissionPrompt = onPermissionPrompt
    }

    isolated deinit { finishPermissionPrompt() }

    func setPresented(_ presented: Bool) {
        let wasVisible = isVisible
        isPresented = presented
        updateCaptureVisibility(wasVisible: wasVisible)
        if !presented { finishPermissionPrompt() }
    }

    func setVisible(_ visible: Bool) {
        let wasVisible = isVisible
        surfaceVisible = visible
        updateCaptureVisibility(wasVisible: wasVisible)
    }

    private var isVisible: Bool { isPresented && surfaceVisible }

    private func updateCaptureVisibility(wasVisible: Bool) {
        guard isVisible != wasVisible else { return }
        if isVisible {
            refresh()
        } else {
            stopCapture()
            state = .paused
        }
    }

    func requestPermission() {
        guard isVisible, case .needsPermission = state, !requestingPermission else { return }
        requestingPermission = true
        permissionPromptActive = true
        state = .requesting
        onPermissionPrompt(true)
        Task { [weak self, source] in
            if self?.permissionPromptActive == true { await source.requestAccess() }
            guard let self else { return }
            self.requestingPermission = false
            self.finishPermissionPrompt()
            if self.isVisible, self.captureID == nil { self.refresh() }
        }
    }

    func endPresentation() {
        setVisible(false)
        finishPermissionPrompt()
    }

    private func finishPermissionPrompt() {
        guard permissionPromptActive else { return }
        permissionPromptActive = false
        onPermissionPrompt(false)
    }

    private func refresh() {
        if requestingPermission {
            state = .requesting
            return
        }
        if let permissionState {
            state = permissionState
            return
        }

        let id = UUID()
        captureID = id
        state = .starting
        source.start { [weak self] layer in
            guard let self, self.captureID == id else { return }
            if let layer {
                self.state = .preview(layer)
            } else {
                self.stopCapture()
                self.state = self.permissionState ?? .unavailable
            }
        }
    }

    private var permissionState: State? {
        switch source.authorization {
        case .notDetermined: .needsPermission
        case .denied: .denied
        case .restricted: .restricted
        case .authorized: nil
        @unknown default: .unavailable
        }
    }

    private func stopCapture() {
        guard captureID != nil else { return }
        captureID = nil
        source.stop()
    }
}

@MainActor
private final class ShelfMirrorCamera: ShelfMirrorSource {
    private static let queue = DispatchQueue(label: "kr.flyjung.DynamicContinent.mirror", qos: .userInitiated)
    private var run: CaptureRun?

    isolated deinit { stop() }

    var authorization: AVAuthorizationStatus { AVCaptureDevice.authorizationStatus(for: .video) }

    func requestAccess() async {
        guard authorization == .notDetermined else { return }
        _ = await AVCaptureDevice.requestAccess(for: .video)
    }

    func start(_ update: @escaping @MainActor @Sendable (CALayer?) -> Void) {
        let run = CaptureRun()
        self.run = run
        Self.queue.async { run.start(update) }
    }

    func stop() {
        guard let run else { return }
        self.run = nil
        run.cancel()
        Self.queue.async { run.stop() }
    }

    // Only the camera queue accesses the session and observers. Cancellation
    // also has to reach a run still configuring or blocked inside startRunning.
    private final class CaptureRun: @unchecked Sendable {
        private let cancelled = OSAllocatedUnfairLock(initialState: false)
        private var session: AVCaptureSession?
        private var observations: [any NSObjectProtocol] = []

        func cancel() {
            cancelled.withLock { $0 = true }
        }

        func start(_ update: @escaping @MainActor @Sendable (CALayer?) -> Void) {
            let unavailable: @Sendable () -> Void = {
                DispatchQueue.main.async { update(nil) }
            }
            guard !cancelled.withLock({ $0 }) else { return }
            guard AVCaptureDevice.authorizationStatus(for: .video) == .authorized,
                  let device = AVCaptureDevice.default(for: .video),
                  let input = try? AVCaptureDeviceInput(device: device) else {
                unavailable()
                return
            }

            let session = AVCaptureSession()
            guard session.canAddInput(input) else {
                unavailable()
                return
            }
            session.addInput(input)
            let preview = AVCaptureVideoPreviewLayer(session: session)
            guard let connection = preview.connection else {
                unavailable()
                return
            }
            preview.videoGravity = .resizeAspectFill
            if connection.isVideoMirroringSupported {
                // The display layer applies the same horizontal flip to all feeds.
                connection.automaticallyAdjustsVideoMirroring = false
                connection.isVideoMirrored = false
            }
            self.session = session

            let center = NotificationCenter.default
            for name in [AVCaptureSession.runtimeErrorNotification, AVCaptureSession.wasInterruptedNotification] {
                observations.append(center.addObserver(forName: name, object: session, queue: nil) { _ in unavailable() })
            }
            observations.append(center.addObserver(forName: AVCaptureDevice.wasDisconnectedNotification,
                                                    object: device, queue: nil) { _ in unavailable() })
            guard !cancelled.withLock({ $0 }) else {
                stop()
                return
            }
            session.startRunning()
            if cancelled.withLock({ $0 }) {
                stop()
            } else if session.isRunning {
                // The configured layer is handed to the main actor for display.
                DispatchQueue.main.async { update(preview) }
            } else {
                unavailable()
            }
        }

        func stop() {
            for observation in observations { NotificationCenter.default.removeObserver(observation) }
            observations.removeAll()
            session?.stopRunning()
            session = nil
        }
    }
}

struct ShelfMirrorView: View {
    @StateObject private var model: ShelfMirrorModel
    private let embedded: Bool
    private let onResize: ((NSSize) -> Void)?
    @AppStorage("largerShelfMirror") private var larger = false

    static var preferredPanelSize: NSSize {
        panelSize(larger: UserDefaults.standard.bool(forKey: "largerShelfMirror"))
    }

    private static func panelSize(larger: Bool) -> NSSize {
        // The 4:3 viewport sits inside 12 pt side insets and the shelf navigation area.
        larger ? NSSize(width: 384, height: 324) : NSSize(width: 344, height: 294)
    }

    init(embedded: Bool = false, onPermissionPrompt: @escaping (Bool) -> Void = { _ in },
         onResize: ((NSSize) -> Void)? = nil) {
        self.onResize = onResize
        self.embedded = embedded
        _model = StateObject(wrappedValue: ShelfMirrorModel(source: ShelfMirrorCamera(),
                                                           onPermissionPrompt: onPermissionPrompt))
    }

    init(model: ShelfMirrorModel, embedded: Bool = false, onResize: ((NSSize) -> Void)? = nil) {
        self.onResize = onResize
        self.embedded = embedded
        _model = StateObject(wrappedValue: model)
    }

    var body: some View {
        Group {
            if embedded {
                viewport
                    .aspectRatio(4.0 / 3.0, contentMode: .fit)
                    .overlay(alignment: .bottomTrailing) {
                        if let onResize {
                            Button {
                                larger.toggle()
                                onResize(Self.panelSize(larger: larger))
                            } label: {
                                Image(systemName: larger ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right")
                                    .font(.system(size: 12, weight: .semibold))
                                    .foregroundStyle(.white)
                                    .frame(width: 26, height: 26)
                                    .background(.black.opacity(0.72), in: Circle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel(DCText(larger ? "거울 작게 보기" : "거울 크게 보기"))
                            .help(DCText(larger ? "거울 작게 보기" : "거울 크게 보기"))
                            .padding(6)
                        }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                VStack(alignment: .leading, spacing: 12) {
                    Label(DCText("거울"), systemImage: "camera")
                        .font(.headline)
                    viewport.frame(width: 320, height: 240)
                }
                .padding(14)
            }
        }
        .onAppear { model.setPresented(true) }
        .onDisappear { model.setPresented(false) }
    }

    private var viewport: some View {
        ZStack {
            Color(nsColor: .controlBackgroundColor)
            ShelfMirrorSurface(model: model, embedded: embedded, preview: model.state.previewLayer)
                .accessibilityLabel(DCText("좌우 반전된 카메라 미리보기"))
                .accessibilityHidden(model.state.previewLayer == nil)
            status
        }
        .clipShape(.rect(cornerRadius: 10))
    }

    @ViewBuilder
    private var status: some View {
        switch model.state {
        case .paused:
            message("카메라가 일시 정지되었습니다.", icon: "pause.circle")
        case .needsPermission:
            VStack(spacing: 12) {
                message("거울을 열어 둔 동안 카메라 영상을 표시합니다.", icon: "camera")
                Button(DCText("카메라 허용"), action: model.requestPermission)
                    .buttonStyle(.borderedProminent)
            }
        case .requesting:
            ProgressView(DCText("카메라 권한 확인 중"))
        case .denied:
            message("카메라 접근이 꺼져 있습니다.", icon: "camera.slash",
                    detail: "시스템 설정의 개인정보 보호 및 보안에서 카메라 접근을 허용하세요.")
        case .restricted:
            message("이 Mac에서는 카메라 접근이 제한되어 있습니다.", icon: "camera.slash")
        case .starting:
            ProgressView(DCText("카메라 연결 중"))
        case .unavailable:
            message("카메라를 사용할 수 없습니다.", icon: "camera.slash",
                    detail: "카메라 연결 상태와 다른 앱에서 사용 중인지 확인한 뒤 거울을 다시 여세요.")
        case .preview:
            EmptyView()
        }
    }

    private func message(_ title: String, icon: String, detail: String? = nil) -> some View {
        VStack(spacing: 7) {
            Image(systemName: icon)
                .font(.title2)
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
            Text(DCText(title)).font(.callout.weight(.medium))
            if let detail { Text(DCText(detail)).font(.caption).foregroundStyle(.secondary) }
        }
        .multilineTextAlignment(.center)
        .padding(.horizontal, 24)
    }
}

private struct ShelfMirrorSurface: NSViewRepresentable {
    let model: ShelfMirrorModel
    let embedded: Bool
    let preview: CALayer?

    func makeNSView(context: Context) -> ShelfMirrorSurfaceView {
        ShelfMirrorSurfaceView(model: model, embedded: embedded)
    }

    func updateNSView(_ view: ShelfMirrorSurfaceView, context: Context) {
        view.display(preview)
    }

    static func dismantleNSView(_ view: ShelfMirrorSurfaceView, coordinator: ()) {
        view.invalidate()
    }
}

final class ShelfMirrorSurfaceView: NSView {
    private let model: ShelfMirrorModel
    private var observations: [(NotificationCenter, any NSObjectProtocol)] = []
    private var preview: CALayer?
    private var visibilityCheck: Task<Void, Never>?
    private var closed = false
    private var applicationInactive: Bool
    private var systemSleeping = false
    private var screenSleeping = false
    private var sessionInactive = false
    private var invalidated = false

    init(model: ShelfMirrorModel, embedded: Bool) {
        self.model = model
        applicationInactive = embedded && NSApp?.isActive != true
        super.init(frame: .zero)
        wantsLayer = true
        layer?.masksToBounds = true
        observe(NSWindow.didChangeOcclusionStateNotification, in: .default) { view, sender in
            guard let window = view.window, sender === window else { return }
            view.updateVisibility()
        }
        if !embedded {
            for name in [NSPopover.didShowNotification, NSPopover.willCloseNotification] {
                observe(name, in: .default) { view, sender in
                    guard let window = view.window, let popover = sender as? NSPopover,
                          popover.contentViewController?.viewIfLoaded?.window === window else { return }
                    view.closed = name == NSPopover.willCloseNotification
                    view.updateVisibility()
                }
            }
        }
        for name in [NSApplication.didHideNotification, NSApplication.didUnhideNotification] {
            observe(name, in: .default) { view, _ in view.updateVisibility() }
        }
        for name in [NSApplication.didResignActiveNotification, NSApplication.didBecomeActiveNotification] {
            observe(name, in: .default) { view, _ in
                view.applicationInactive = name == NSApplication.didResignActiveNotification
                view.updateVisibility()
            }
        }

        let workspace = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.willSleepNotification, NSWorkspace.didWakeNotification,
                     NSWorkspace.screensDidSleepNotification, NSWorkspace.screensDidWakeNotification,
                     NSWorkspace.sessionDidResignActiveNotification, NSWorkspace.sessionDidBecomeActiveNotification] {
            observe(name, in: workspace) { view, _ in
                switch name {
                case NSWorkspace.willSleepNotification: view.systemSleeping = true
                case NSWorkspace.didWakeNotification: view.systemSleeping = false
                case NSWorkspace.screensDidSleepNotification: view.screenSleeping = true
                case NSWorkspace.screensDidWakeNotification: view.screenSleeping = false
                case NSWorkspace.sessionDidResignActiveNotification: view.sessionInactive = true
                case NSWorkspace.sessionDidBecomeActiveNotification: view.sessionInactive = false
                default: break
                }
                view.updateVisibility()
            }
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    isolated deinit {
        for (center, token) in observations { center.removeObserver(token) }
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        updateVisibility()
    }

    override func viewDidHide() {
        super.viewDidHide()
        updateVisibility()
    }

    override func viewDidUnhide() {
        super.viewDidUnhide()
        updateVisibility()
    }

    override func layout() {
        super.layout()
        fitPreview()
    }

    func display(_ candidate: CALayer?) {
        let next = canShow ? candidate : nil
        guard preview !== next else { return }
        preview?.removeFromSuperlayer()
        preview = next
        if let next {
            next.setAffineTransform(CGAffineTransform(scaleX: -1, y: 1))
            layer?.addSublayer(next)
            fitPreview()
        }
    }

    func invalidate() {
        invalidated = true
        updateVisibility()
    }

    private var canShow: Bool {
        guard let window, window.isVisible, window.occlusionState.contains(.visible) else { return false }
        return !invalidated && !closed && !applicationInactive && !systemSleeping && !screenSleeping && !sessionInactive
            && !isHiddenOrHasHiddenAncestor && NSApp?.isHidden != true
    }

    private func updateVisibility() {
        visibilityCheck?.cancel()
        if canShow {
            // Window attachment may occur during a SwiftUI update.
            visibilityCheck = Task { @MainActor [weak self] in
                guard !Task.isCancelled, let self, self.canShow else { return }
                self.model.setVisible(true)
            }
        } else {
            display(nil)
            if invalidated || closed || window == nil {
                model.endPresentation()
            } else {
                // A system consent window can obscure or deactivate the visible detail.
                model.setVisible(false)
            }
        }
    }

    private func fitPreview() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        preview?.bounds = CGRect(origin: .zero, size: bounds.size)
        preview?.position = CGPoint(x: bounds.midX, y: bounds.midY)
        CATransaction.commit()
    }

    private func observe(
        _ name: Notification.Name, in center: NotificationCenter,
        _ handler: @escaping @MainActor @Sendable (ShelfMirrorSurfaceView, NSResponder?) -> Void
    ) {
        let token = center.addObserver(forName: name, object: nil, queue: .main) { [weak self] note in
            let sender = note.object as? NSResponder
            MainActor.assumeIsolated {
                if let self { handler(self, sender) }
            }
        }
        observations.append((center, token))
    }
}
