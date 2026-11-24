import AppKit
import AVFoundation
import ScreenCaptureKit

private final class RecordingFixtureView: NSView {
    override func draw(_ dirtyRect: NSRect) {
        NSColor(srgbRed: 0, green: 0.85, blue: 0.30, alpha: 1).setFill()
        bounds.fill()
    }
}

@main
@MainActor
private enum ScreenRecordingChecks {
    static func main() {
        guard Bundle.main.bundleIdentifier == "kr.flyjung.DynamicContinent.QA.ScreenRecording" else {
            fatalError("Run the isolated ScreenRecordingChecks app from QA/check-screen-recording.sh.")
        }
        let app = NSApplication.shared
        #if RECORDING_STOP_FIXTURE
        app.setActivationPolicy(.prohibited)
        #else
        app.setActivationPolicy(.accessory)
        #endif
        Task { @MainActor in
            do {
                #if RECORDING_STOP_FIXTURE
                try await checkSystemStopCallbacks()
                #else
                try await checkRecording()
                #endif
                exit(EXIT_SUCCESS)
            } catch {
                FileHandle.standardError.write(Data("Synthetic window recording failed: \(error)\n".utf8))
                exit(EXIT_FAILURE)
            }
        }
        Task {
            try? await Task.sleep(for: .seconds(15))
            FileHandle.standardError.write(Data("Synthetic window recording did not finish.\n".utf8))
            exit(EXIT_FAILURE)
        }
        app.run()
    }

    #if RECORDING_STOP_FIXTURE
    private static func checkSystemStopCallbacks() async throws {
        let recorder = ShelfScreenRecorder()
        let error = NSError(domain: SCStreamError.errorDomain, code: SCStreamError.Code.userStopped.rawValue)
        let output = URL(fileURLWithPath: CommandLine.arguments[1]).appendingPathComponent("unused.mp4")
        var outcomes: [ShelfScreenRecorder.Outcome] = []

        let first = recorder.seedForStopCheck(url: output) { outcomes.append($0) }
        recorder.stream(first.0, didStopWithError: error)
        try await waitForStopCheck { recorder.isFinalizingForCheck }
        recorder.recordingOutputDidFinishRecording(first.1)
        try await waitForStopCheck { outcomes == [.captured] }
        precondition(!recorder.isFinalizingForCheck)

        let second = recorder.seedForStopCheck(url: output) { outcomes.append($0) }
        recorder.stream(second.0, didStopWithError: error)
        try await waitForStopCheck { recorder.isFinalizingForCheck }
        try await waitForStopCheck { outcomes == [.captured, .failed] }
        precondition(!recorder.isFinalizingForCheck)

        let third = recorder.seedForStopCheck(url: output) { outcomes.append($0) }
        recorder.recordingOutputDidFinishRecording(second.1)
        recorder.stream(second.0, didStopWithError: error)
        recorder.recordingOutputDidFinishRecording(third.1)
        try await waitForStopCheck { outcomes == [.captured, .failed, .captured] }
        precondition(!FileManager.default.fileExists(atPath: output.path))
        print("PASS system Stop allows movie finalization, releases stalled sessions, and ignores stale callbacks")
    }

    private static func waitForStopCheck(_ condition: () -> Bool) async throws {
        for _ in 0..<80 {
            if condition() { return }
            try await Task.sleep(for: .milliseconds(10))
        }
        throw CocoaError(.fileReadUnknown)
    }
    #endif

    private static func checkRecording() async throws {
        let screen = NSScreen.main!.visibleFrame
        let window = NSWindow(contentRect: NSRect(x: screen.minX + 35, y: screen.minY + 35, width: 320, height: 180),
                              styleMask: [.titled], backing: .buffered, defer: false)
        window.title = "Synthetic recording fixture"
        window.isReleasedWhenClosed = false
        window.ignoresMouseEvents = true
        window.level = .floating
        window.contentView = RecordingFixtureView()
        window.orderFrontRegardless()
        window.display()
        defer { window.orderOut(nil) }
        try await Task.sleep(for: .milliseconds(150))

        let ownContent = try await SCShareableContent.currentProcess
        guard let source = ownContent.windows.first(where: { $0.windowID == CGWindowID(window.windowNumber) }) else {
            throw CocoaError(.fileReadNoSuchFile)
        }
        precondition(source.owningApplication?.processID == ProcessInfo.processInfo.processIdentifier)
        let filter = SCContentFilter(desktopIndependentWindow: source)
        let directory = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
        let output = directory.appendingPathComponent("Capture Fixture.mp4")
        let recorder = ShelfScreenRecorder()
        let result = await withCheckedContinuation { continuation in
            recorder.record(filter: filter, output: output) { continuation.resume(returning: $0) }
            Task { @MainActor in
                try? await Task.sleep(for: .seconds(1))
                recorder.stop()
            }
        }
        precondition(result == .captured)

        let saved = directory.appendingPathComponent("Saved Fixture.mp4")
        try ShelfScreenCapture.publish(output, to: saved, allowsReplacement: false)
        let asset = AVURLAsset(url: saved)
        let seconds = try await asset.load(.duration).seconds
        precondition(seconds > 0.2 && seconds < 5)
        let tracks = try await asset.loadTracks(withMediaType: .video)
        precondition(tracks.count == 1)
        let size = try await tracks[0].load(.naturalSize)
        precondition((320...700).contains(size.width) && (180...500).contains(size.height))
        let generator = AVAssetImageGenerator(asset: asset)
        let frame = try await generator.image(at: CMTime(seconds: seconds / 2, preferredTimescale: 600)).image
        let center = frame.cropping(to: CGRect(x: frame.width / 2, y: frame.height / 2, width: 1, height: 1))!
        var rgb = [UInt8](repeating: 0, count: 4)
        let context = CGContext(data: &rgb, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        context.draw(center, in: CGRect(x: 0, y: 0, width: 1, height: 1))
        precondition(Int(rgb[1]) > max(Int(rgb[0]), Int(rgb[2])) + 80, "Expected the synthetic green window; got \(rgb)")

        do {
            try ShelfScreenCapture.publish(output, to: saved, allowsReplacement: false)
            preconditionFailure("Publishing twice unexpectedly replaced the existing fixture")
        } catch let error as POSIXError {
            precondition(error.code == .EEXIST)
        }
        try ShelfScreenCapture.publish(output, to: saved, allowsReplacement: true)
        print("PASS recorded and stopped one synthetic window, verified its MP4 dimensions, duration and center pixel")
        print("PASS published a complete MP4, preserved a conflicting existing path, and replaced after approval")
    }
}
