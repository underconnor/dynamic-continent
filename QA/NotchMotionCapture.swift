import AppKit
import AVFoundation
import CoreGraphics
import ScreenCaptureKit

private enum MotionQAError: Error {
    case arguments, screenAccess, appIdentity, runningPersonalApp, builtInDisplay
    case missingCaptureApplication, recordingDidNotFinish, outputAlreadyExists
    case missingVideoTrack, unexpectedAudio, unreadableVideo, exportUnavailable
}

private final class RecordingEvents: NSObject, SCRecordingOutputDelegate {
    enum Event { case started, finished }

    let stream: AsyncThrowingStream<Event, Error>
    private let continuation: AsyncThrowingStream<Event, Error>.Continuation

    override init() {
        (stream, continuation) = AsyncThrowingStream.makeStream()
        super.init()
    }

    func recordingOutputDidStartRecording(_ recordingOutput: SCRecordingOutput) {
        continuation.yield(.started)
    }

    func recordingOutputDidFinishRecording(_ recordingOutput: SCRecordingOutput) {
        continuation.yield(.finished)
        continuation.finish()
    }

    func recordingOutput(_ recordingOutput: SCRecordingOutput, didFailWithError error: Error) {
        continuation.finish(throwing: error)
    }
}

private final class HoverFrameTrace: NSObject, SCStreamOutput, @unchecked Sendable {
    let queue = DispatchQueue(label: "dynamic-continent.qa.hover-frames")
    private let startRow: Int
    private let scale: Double
    private var rows = ["mach_time,status,top_pt,bottom_pt,left_pt,right_pt"]
    private var lastExtent: CGRect?

    init(startRow: Int, scale: Double) {
        self.startRow = startRow
        self.scale = scale
    }

    func stream(_ stream: SCStream, didOutputSampleBuffer sampleBuffer: CMSampleBuffer,
                of type: SCStreamOutputType) {
        guard type == .screen,
              let attachments = CMSampleBufferGetSampleAttachmentsArray(sampleBuffer, createIfNecessary: false)
                    as? [[SCStreamFrameInfo: Any]],
              let detail = attachments.first,
              let raw = detail[.status] as? Int, let status = SCFrameStatus(rawValue: raw),
              let tick = detail[.displayTime] as? UInt64 else { return }
        if status == .complete, let image = CMSampleBufferGetImageBuffer(sampleBuffer) {
            lastExtent = NotchMotionCapture.capsuleExtent(in: image, startRow: startRow)
        } else if status != .idle {
            return
        }
        let fields = lastExtent.map { rect in
            String(format: "%.1f,%.1f,%.1f,%.1f", rect.minY / scale, rect.maxY / scale,
                   rect.minX / scale, rect.maxX / scale)
        } ?? ",,,"
        rows.append("\(tick),\(status == .complete ? "complete" : "idle"),\(fields)")
    }

    func write(to destination: URL) throws {
        let text = queue.sync { rows.joined(separator: "\n") + "\n" }
        try text.write(to: destination, atomically: true, encoding: .utf8)
    }
}

@main
private enum NotchMotionCapture {
    private static let personalID = "kr.flyjung.DynamicContinent"
    private static let productQAID = personalID + ".QA.NotchMotion"
    private static let backdropQAID = personalID + ".QA.NotchBackdrop"

    @MainActor
    private static func isolatedPID(_ path: String, expectedID: String) throws -> pid_t {
        let bundleURL = URL(fileURLWithPath: path).resolvingSymlinksInPath()
        guard Bundle(url: bundleURL)?.bundleIdentifier == expectedID else { throw MotionQAError.appIdentity }
        let instances = NSRunningApplication.runningApplications(withBundleIdentifier: expectedID)
        guard instances.count == 1, let instance = instances.first,
              instance.bundleURL?.resolvingSymlinksInPath() == bundleURL else { throw MotionQAError.appIdentity }
        return instance.processIdentifier
    }

    @MainActor
    private static func record(_ args: ArraySlice<String>) async throws {
        let fields = Array(args)
        guard [6, 7].contains(fields.count), let width = Int(fields[3]), (340...720).contains(width),
              let height = Int(fields[4]), (140...480).contains(height),
              let seconds = Int(fields[5]), (2...15).contains(seconds) else { throw MotionQAError.arguments }
        let target = URL(fileURLWithPath: fields[2])
        guard target.pathExtension.lowercased() == "mp4" else { throw MotionQAError.arguments }
        guard !FileManager.default.fileExists(atPath: target.path) else { throw MotionQAError.outputAlreadyExists }
        let traceURL = fields.count == 7 ? URL(fileURLWithPath: fields[6]) : nil
        if let traceURL {
            guard traceURL.pathExtension == "csv" else { throw MotionQAError.arguments }
            guard !FileManager.default.fileExists(atPath: traceURL.path) else { throw MotionQAError.outputAlreadyExists }
        }
        guard NSRunningApplication.runningApplications(withBundleIdentifier: personalID).isEmpty else {
            throw MotionQAError.runningPersonalApp
        }
        guard CGPreflightScreenCaptureAccess() else { throw MotionQAError.screenAccess }
        let testPID = try isolatedPID(fields[0], expectedID: productQAID)
        let backdropPID = try isolatedPID(fields[1], expectedID: backdropQAID)
        let shareable = try await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: false)
        let builtIn = shareable.displays.filter { CGDisplayIsBuiltin($0.displayID) != 0 }
        guard builtIn.count == 1, let display = builtIn.first,
              let screen = NSScreen.screens.first(where: {
                  let number = $0.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber
                  return number?.uint32Value == display.displayID
              }), screen.frame.width >= CGFloat(width), screen.frame.height >= CGFloat(height),
              let left = screen.auxiliaryTopLeftArea,
              let right = screen.auxiliaryTopRightArea,
              left.maxX < right.minX else { throw MotionQAError.builtInDisplay }

        // The display stream includes the two QA applications and omits the desktop and system UI.
        let applications = shareable.applications.filter {
            ($0.processID == testPID && $0.bundleIdentifier == productQAID)
                || ($0.processID == backdropPID && $0.bundleIdentifier == backdropQAID)
        }
        guard applications.count == 2 else { throw MotionQAError.missingCaptureApplication }
        let filter = SCContentFilter(display: display, including: applications, exceptingWindows: [])
        filter.includeMenuBar = false

        let center = (left.maxX + right.minX) / 2 - screen.frame.minX
        let config = SCStreamConfiguration()
        config.sourceRect = CGRect(x: center - CGFloat(width) / 2, y: 0, width: CGFloat(width), height: CGFloat(height))
        config.width = Int(CGFloat(width) * screen.backingScaleFactor)
        config.height = Int(CGFloat(height) * screen.backingScaleFactor)
        config.minimumFrameInterval = CMTime(value: 1, timescale: traceURL == nil ? 60 : 120)
        if traceURL != nil { config.pixelFormat = kCVPixelFormatType_32BGRA }
        config.showsCursor = ProcessInfo.processInfo.environment["DC_QA_SHOW_CURSOR"] == "1"
        config.capturesAudio = false
        config.captureMicrophone = false

        let events = RecordingEvents()
        let destination = SCRecordingOutputConfiguration()
        destination.outputURL = target
        destination.outputFileType = .mp4
        destination.videoCodecType = .h264
        let output = SCRecordingOutput(configuration: destination, delegate: events)
        let capture = SCStream(filter: filter, configuration: config, delegate: nil)
        try capture.addRecordingOutput(output)
        let trace = traceURL.map { _ in
            HoverFrameTrace(startRow: Int(screen.safeAreaInsets.top * screen.backingScaleFactor),
                            scale: screen.backingScaleFactor)
        }
        if let trace {
            try capture.addStreamOutput(trace, type: .screen, sampleHandlerQueue: trace.queue)
        }
        do {
            try await capture.startCapture()
            var didFinish = false
            for try await event in events.stream {
                switch event {
                case .started:
                    print("notch_recording_ready format=mp4 rate=1x")
                    fflush(stdout)
                    try await Task.sleep(for: .seconds(seconds))
                    try await capture.stopCapture()
                case .finished:
                    didFinish = true
                }
            }
            guard didFinish, output.recordedDuration.seconds > 0 else { throw MotionQAError.recordingDidNotFinish }
            if let traceURL { try trace?.write(to: traceURL) }
        } catch {
            try? await capture.stopCapture()
            try? FileManager.default.removeItem(at: target)
            throw error
        }
    }

    private static func measure(_ arguments: ArraySlice<String>) async throws {
        let args = Array(arguments)
        guard args.count == 3, let scale = Int(args[1]), (1...4).contains(scale),
              let startY = Int(args[2]), startY >= 0 else { throw MotionQAError.arguments }
        let asset = AVURLAsset(url: URL(fileURLWithPath: args[0]))
        guard let track = try await asset.loadTracks(withMediaType: .video).first else {
            throw MotionQAError.missingVideoTrack
        }
        guard try await asset.loadTracks(withMediaType: .audio).isEmpty else { throw MotionQAError.unexpectedAudio }

        let reader = try AVAssetReader(asset: asset)
        let settings = [kCVPixelBufferPixelFormatTypeKey as String: Int(kCVPixelFormatType_32BGRA)]
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: settings)
        let provider = reader.outputProvider(for: output)
        try reader.start()

        print("ms,top_pt,bottom_pt,left_pt,right_pt")
        var origin: CMTime?
        while let sample = try await provider.next() {
            let time = sample.presentationTimeStamp
            if origin == nil { origin = time }
            let offset = (time - (origin ?? time)).seconds * 1_000
            let extent = sample.withUnsafeSampleBuffer { buffer in
                CMSampleBufferGetImageBuffer(buffer).flatMap { capsuleExtent(in: $0, startRow: startY * scale) }
            }
            if let extent {
                let divisor = Double(scale)
                print(String(format: "%.1f,%.1f,%.1f,%.1f,%.1f", offset,
                             Double(extent.minY) / divisor, Double(extent.maxY) / divisor,
                             Double(extent.minX) / divisor, Double(extent.maxX) / divisor))
            } else {
                print(String(format: "%.1f,,,,", offset))
            }
        }
        guard reader.status == .completed else { throw reader.error ?? MotionQAError.unreadableVideo }
    }

    /// The neutral backdrop is visible at the left edge. Compare each scanline
    /// against that row to reject background and the camera strip above it.
    fileprivate static func capsuleExtent(in image: CVPixelBuffer, startRow: Int) -> CGRect? {
        guard CVPixelBufferLockBaseAddress(image, .readOnly) == kCVReturnSuccess else { return nil }
        defer { CVPixelBufferUnlockBaseAddress(image, .readOnly) }
        let width = CVPixelBufferGetWidth(image)
        let height = CVPixelBufferGetHeight(image)
        guard startRow < height, width >= 340,
              let base = CVPixelBufferGetBaseAddress(image)?.assumingMemoryBound(to: UInt8.self) else { return nil }
        let stride = CVPixelBufferGetBytesPerRow(image)
        let middle = (width * 4 / 10)..<(width * 6 / 10)
        var first: Int?
        var last: Int?
        for y in startRow..<height {
            let line = base.advanced(by: y * stride)
            let reference = luminance(line, at: width / 40)
            guard reference >= 80 else { continue }
            let dark = middle.reduce(into: 0) { count, x in
                if reference - luminance(line, at: x) >= 24 { count += 1 }
            }
            if dark * 2 >= middle.count {
                first = first ?? y
                last = y
            }
        }
        guard let first, let last, last - first >= 3 else { return nil }
        let mid = (first + last) / 2
        var left = width
        var right = 0
        for y in (mid - 1)...(mid + 1) {
            let line = base.advanced(by: y * stride)
            let reference = luminance(line, at: width / 40)
            for x in (width / 20)..<(width - width / 20) where reference - luminance(line, at: x) >= 24 {
                left = min(left, x)
                right = max(right, x)
            }
        }
        guard right > left else { return nil }
        return CGRect(x: left, y: first, width: right + 1 - left, height: last + 1 - first)
    }

    private static func luminance(_ line: UnsafePointer<UInt8>, at x: Int) -> Int {
        let pixel = line.advanced(by: x * 4)
        return (Int(pixel[0]) + 4 * Int(pixel[1]) + 2 * Int(pixel[2])) / 7
    }

    private static func slow(_ arguments: ArraySlice<String>) async throws {
        let files = Array(arguments)
        guard files.count == 2 else { throw MotionQAError.arguments }
        let destination = URL(fileURLWithPath: files[1])
        guard destination.pathExtension.lowercased() == "mp4" else { throw MotionQAError.arguments }
        guard !FileManager.default.fileExists(atPath: destination.path) else { throw MotionQAError.outputAlreadyExists }
        let asset = AVURLAsset(url: URL(fileURLWithPath: files[0]))
        guard let source = try await asset.loadTracks(withMediaType: .video).first else {
            throw MotionQAError.missingVideoTrack
        }
        let duration = try await asset.load(.duration)
        let range = CMTimeRange(start: .zero, duration: duration)
        let composition = AVMutableComposition()
        guard let video = composition.addMutableTrack(withMediaType: .video,
                  preferredTrackID: kCMPersistentTrackID_Invalid) else { throw MotionQAError.exportUnavailable }
        try video.insertTimeRange(range, of: source, at: .zero)
        video.scaleTimeRange(range, toDuration: CMTimeMultiply(duration, multiplier: 4))
        guard let export = AVAssetExportSession(asset: composition, presetName: AVAssetExportPresetHighestQuality) else {
            throw MotionQAError.exportUnavailable
        }
        try await export.export(to: destination, as: .mp4)
        print("notch_motion_playback rate=0.25x")
    }

    @MainActor
    static func main() async {
        let args = Array(CommandLine.arguments.dropFirst())
        do {
            switch args.first {
            case "record": try await record(args.dropFirst())
            case "measure": try await measure(args.dropFirst())
            case "slow": try await slow(args.dropFirst())
            default: throw MotionQAError.arguments
            }
        } catch {
            fputs("Notch motion QA: \(error)\n", stderr)
            fputs("Usage: record QA_HOST QA_BACKDROP VIDEO.mp4 WIDTH_PT HEIGHT_PT SECONDS [TRACE.csv] | measure VIDEO.mp4 SCALE START_Y_PT | slow VIDEO.mp4 SLOW.mp4\n", stderr)
            exit(2)
        }
    }
}
