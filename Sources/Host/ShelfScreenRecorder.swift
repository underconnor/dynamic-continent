import AppKit
import ScreenCaptureKit

@MainActor
final class ShelfScreenRecorder: NSObject, SCContentSharingPickerObserver, SCRecordingOutputDelegate, SCStreamDelegate {
    enum Outcome: Sendable { case captured, cancelled, failed }

    private var stream: SCStream?
    private var recordingOutput: SCRecordingOutput?
    private var pendingURL: URL?
    private var completion: ((Outcome) -> Void)?
    private var previousPickerConfiguration: SCContentSharingPickerConfiguration?
    private var previousPickerActive = false
    private var stopItem: NSStatusItem?
    private var stopping = false
    private var finalizationTask: Task<Void, Never>?

    func presentPicker(output: URL, completion: @escaping (Outcome) -> Void) {
        let picker = SCContentSharingPicker.shared
        guard self.completion == nil, picker.isAvailable else { completion(.failed); return }
        self.completion = completion
        pendingURL = output
        previousPickerActive = picker.isActive
        previousPickerConfiguration = picker.defaultConfiguration
        var configuration = SCContentSharingPickerConfiguration()
        configuration.allowedPickerModes = [.singleWindow, .singleDisplay]
        configuration.allowsChangingSelectedContent = false
        if let identifier = Bundle.main.bundleIdentifier {
            configuration.excludedBundleIDs = [identifier]
        }
        picker.defaultConfiguration = configuration
        picker.add(self)
        picker.isActive = true
        picker.present()
    }

    func record(filter: SCContentFilter, output: URL, completion: @escaping (Outcome) -> Void) {
        guard stream == nil else { completion(.failed); return }
        self.completion = completion
        filter.includeMenuBar = false
        let configuration = SCStreamConfiguration()
        let size = filter.contentRect.size
        guard size.width.isFinite, size.height.isFinite, size.width >= 1, size.height >= 1 else {
            finish(.failed)
            return
        }
        let scale = min(max(1, CGFloat(filter.pointPixelScale)), 3840 / size.width, 2160 / size.height)
        configuration.width = max(2, Int(size.width * scale / 2) * 2)
        configuration.height = max(2, Int(size.height * scale / 2) * 2)
        configuration.minimumFrameInterval = CMTime(value: 1, timescale: 30)
        let stream = SCStream(filter: filter, configuration: configuration, delegate: self)
        let outputConfiguration = SCRecordingOutputConfiguration()
        outputConfiguration.outputURL = output
        let recording = SCRecordingOutput(configuration: outputConfiguration, delegate: self)
        self.stream = stream
        recordingOutput = recording
        Task { @MainActor [weak self] in
            do {
                try stream.addRecordingOutput(recording)
                try await stream.startCapture()
            } catch {
                if self?.stream === stream { self?.finish(.failed) }
            }
        }
    }

    @objc func stop() {
        guard let stream, !stopping else { return }
        stopping = true
        stopItem?.button?.isEnabled = false
        Task { @MainActor [weak self] in
            do {
                try await stream.stopCapture()
                if self?.stream === stream { self?.waitForFinalization() }
            } catch {
                guard let self, self.stream === stream else { return }
                let code = (error as? SCStreamError)?.code
                if code == .userStopped || code == .attemptToStopStreamState {
                    waitForFinalization()
                } else {
                    finish(.failed)
                }
            }
        }
    }

    private func waitForFinalization() {
        guard finalizationTask == nil else { return }
        stopping = true
        stopItem?.button?.isEnabled = false
        // A stream-stop notification can precede the recording output's terminal callback.
        finalizationTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(30))
            guard !Task.isCancelled else { return }
            self?.finish(.failed)
        }
    }

    private func showStopItem() {
        guard !stopping, stopItem == nil else { return }
        let title = DCText("화면 녹화 중지")
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        item.button?.image = NSImage(systemSymbolName: "stop.circle.fill", accessibilityDescription: title)
        item.button?.contentTintColor = .systemRed
        item.button?.toolTip = title
        item.button?.setAccessibilityLabel(title)
        item.button?.target = self
        item.button?.action = #selector(stop)
        stopItem = item
    }

    private func finish(_ outcome: Outcome) {
        guard let completion else { return }
        let previousStream = stream
        let shouldStop = !stopping
        finalizationTask?.cancel()
        finalizationTask = nil
        self.completion = nil
        stream = nil
        recordingOutput = nil
        pendingURL = nil
        stopping = false
        if let stopItem { NSStatusBar.system.removeStatusItem(stopItem) }
        stopItem = nil
        if let previousPickerConfiguration {
            let picker = SCContentSharingPicker.shared
            picker.remove(self)
            picker.defaultConfiguration = previousPickerConfiguration
            picker.isActive = previousPickerActive
            self.previousPickerConfiguration = nil
        }
        if shouldStop, let previousStream {
            Task { try? await previousStream.stopCapture() }
        }
        completion(outcome)
    }

    nonisolated func contentSharingPicker(_ picker: SCContentSharingPicker, didCancelFor stream: SCStream?) {
        guard stream == nil else { return }
        Task { @MainActor [weak self] in
            if self?.pendingURL != nil { self?.finish(.cancelled) }
        }
    }

    nonisolated func contentSharingPicker(_ picker: SCContentSharingPicker, didUpdateWith filter: SCContentFilter,
                                         for stream: SCStream?) {
        guard stream == nil else { return }
        // Only our main-actor capture code uses this new filter after delivery.
        nonisolated(unsafe) let selectedFilter = filter
        Task { @MainActor [weak self] in
            guard let self, let pendingURL, let completion else { return }
            self.pendingURL = nil
            record(filter: selectedFilter, output: pendingURL, completion: completion)
        }
    }

    nonisolated func contentSharingPickerStartDidFailWithError(_ error: any Error) {
        Task { @MainActor [weak self] in
            if self?.pendingURL != nil { self?.finish(.failed) }
        }
    }

    nonisolated func recordingOutputDidStartRecording(_ recordingOutput: SCRecordingOutput) {
        let outputID = ObjectIdentifier(recordingOutput)
        Task { @MainActor [weak self] in
            if self?.recordingOutput.map(ObjectIdentifier.init) == outputID { self?.showStopItem() }
        }
    }

    nonisolated func recordingOutputDidFinishRecording(_ recordingOutput: SCRecordingOutput) {
        let outputID = ObjectIdentifier(recordingOutput)
        Task { @MainActor [weak self] in
            if self?.recordingOutput.map(ObjectIdentifier.init) == outputID { self?.finish(.captured) }
        }
    }

    nonisolated func recordingOutput(_ recordingOutput: SCRecordingOutput, didFailWithError error: any Error) {
        let outputID = ObjectIdentifier(recordingOutput)
        Task { @MainActor [weak self] in
            if self?.recordingOutput.map(ObjectIdentifier.init) == outputID { self?.finish(.failed) }
        }
    }

    nonisolated func stream(_ stream: SCStream, didStopWithError error: any Error) {
        let userStopped = (error as? SCStreamError)?.code == .userStopped
        let streamID = ObjectIdentifier(stream)
        Task { @MainActor [weak self] in
            guard let self, self.stream.map(ObjectIdentifier.init) == streamID else { return }
            if userStopped {
                waitForFinalization()
            } else {
                finish(.failed)
            }
        }
    }
}
