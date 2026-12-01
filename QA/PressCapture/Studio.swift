import AppKit
import AVFoundation
import ScreenCaptureKit

enum StudioError: Error { case invalidInput, locked, noPrivateHost, captureUnavailable, outputExists, unexpectedEnd, pointerMoved }

/// ScreenCaptureKit emits a new complete sample whenever the window changes. Preserve the
/// original presentation timestamps, holding the preceding screen frame between samples.
private final class Writer: NSObject, SCStreamOutput, @unchecked Sendable {
    let queue = DispatchQueue(label: "kr.flyjung.DynamicContinent.PressRecorder")
    let encoder = Process()
    let input: FileHandle
    var firstStamp: Double?
    var lastImage: Data?
    var frames = 0
    var samples = 0
    var completeSamples = 0
    var distinctFrames = 0
    var previousChange: Double?
    var motionRun = 0
    var longestMotionRun = 0
    let width: Int
    let height: Int
    let fps: Int
    let parkedPointer: CGPoint?
    var error: Error?

    init(url: URL, width: Int, height: Int, fps: Int, parkedPointer: CGPoint?) throws {
        self.width = width; self.height = height
        self.fps = fps
        self.parkedPointer = parkedPointer
        guard let ffmpeg = ProcessInfo.processInfo.environment["DC_PRESS_FFMPEG"], ffmpeg.hasPrefix("/") else {
            throw StudioError.invalidInput
        }
        let pipe = Pipe()
        input = pipe.fileHandleForWriting
        encoder.executableURL = URL(fileURLWithPath:ffmpeg)
        encoder.standardInput = pipe.fileHandleForReading
        encoder.standardOutput = FileHandle.nullDevice
        let codec = fps == 60
            ? ["-c:v", "libx264rgb", "-preset", "ultrafast", "-crf", "0"]
            : ["-c:v", "libx264", "-preset", "veryfast", "-crf", "17", "-pix_fmt", "yuv420p",
               "-colorspace", "bt709", "-color_trc", "bt709", "-color_primaries", "bt709"]
        encoder.arguments = ["-v", "error", "-f", "rawvideo", "-pix_fmt", "bgra", "-s", "\(width)x\(height)",
                             "-r", String(fps), "-i", "pipe:0", "-an"] + codec + ["-movflags", "+faststart", "-n", url.path]
        try encoder.run()
    }

    func stream(_ stream: SCStream, didOutputSampleBuffer sample: CMSampleBuffer, of type: SCStreamOutputType) {
        guard error == nil, type == .screen, let image = CMSampleBufferGetImageBuffer(sample),
              let meta = CMSampleBufferGetSampleAttachmentsArray(sample, createIfNecessary:false) as? [[SCStreamFrameInfo:Any]],
              let status = meta.first?[.status] as? Int, status == SCFrameStatus.complete.rawValue,
              CVPixelBufferGetWidth(image) == width, CVPixelBufferGetHeight(image) == height else { return }
        if let parkedPointer {
            guard let position = CGEvent(source: nil)?.location, abs(position.x - parkedPointer.x) < 1,
                  abs(position.y - parkedPointer.y) < 1 else {
                error = StudioError.pointerMoved
                return
            }
        }
        let stamp = CMSampleBufferGetPresentationTimeStamp(sample).seconds
        completeSamples += 1
        if firstStamp == nil { firstStamp = stamp }
        guard let firstStamp, stamp.isFinite else { return }
        let index = Int(((stamp - firstStamp) * Double(fps)).rounded())
        guard index >= frames || frames == 0 else { return }
        do {
            if let lastImage {
                while frames < index { try input.write(contentsOf:lastImage); frames += 1 }
            }
            CVPixelBufferLockBaseAddress(image, .readOnly)
            defer { CVPixelBufferUnlockBaseAddress(image, .readOnly) }
            guard let bytes = CVPixelBufferGetBaseAddress(image) else { return }
            let stride = CVPixelBufferGetBytesPerRow(image)
            var next: Data
            if stride == width * 4 { next = Data(bytes:bytes,count:stride * height) }
            else {
                next = Data(capacity:width * height * 4)
                for row in 0..<height { next.append(bytes.advanced(by:row * stride).assumingMemoryBound(to:UInt8.self),count:width * 4) }
            }
            if lastImage != next {
                distinctFrames += 1
                let delta = previousChange.map { stamp - $0 } ?? 0
                motionRun = (0.012...0.020).contains(delta) ? motionRun + 1 : 1
                longestMotionRun = max(longestMotionRun, motionRun)
                previousChange = stamp
            }
            try input.write(contentsOf:next)
            lastImage = next
            frames += 1; samples += 1
        } catch { self.error = error }
    }

    func saveLastFrame(to path: URL) throws {
        guard let data = queue.sync(execute:{ lastImage }), let provider = CGDataProvider(data:data as CFData),
              let image = CGImage(width:width,height:height,bitsPerComponent:8,bitsPerPixel:32,
                                  bytesPerRow:width*4,space:CGColorSpace(name:CGColorSpace.sRGB)!,
                                  bitmapInfo:[.byteOrder32Little,CGBitmapInfo(rawValue:CGImageAlphaInfo.premultipliedFirst.rawValue)],
                                  provider:provider,decode:nil,shouldInterpolate:false,intent:.defaultIntent),
              let png = NSBitmapImageRep(cgImage:image).representation(using:.png,properties:[:]) else {
            throw StudioError.captureUnavailable
        }
        try png.write(to:path,options:.atomic)
    }

    func finish(elapsed: Double) throws {
        try queue.sync {
            if let error { throw error }
            guard let lastImage else { throw StudioError.unexpectedEnd }
            let total = Int((elapsed * Double(fps)).rounded())
            while frames < total { try input.write(contentsOf:lastImage); frames += 1 }
            try input.close()
        }
        encoder.waitUntilExit()
        guard encoder.terminationStatus == 0, frames > 0 else { throw StudioError.unexpectedEnd }
        print("actual WindowServer samples=\(samples) encoded frames=\(frames) at \(fps) fps")
        print("complete=\(completeSamples) accepted=\(samples) distinct=\(distinctFrames) held=\(frames - samples) unchanged=\(samples - distinctFrames) motionRun60=\(longestMotionRun)")
        if parkedPointer != nil { print("Stationary pointer verified on \(completeSamples) complete samples") }
    }
}

@main @MainActor
private enum Studio {
    static func rgba(_ cg: CGImage) -> [UInt8]? {
        var bytes = [UInt8](repeating:0,count:cg.width*cg.height*4)
        return bytes.withUnsafeMutableBytes { b -> Bool in
            guard let ctx = CGContext(data:b.baseAddress,width:cg.width,height:cg.height,bitsPerComponent:8,
                bytesPerRow:cg.width*4,space:CGColorSpace(name:CGColorSpace.sRGB)!,bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue)
            else { return false }
            ctx.draw(cg,in:CGRect(x:0,y:0,width:cg.width,height:cg.height))
            return true
        } ? bytes : nil
    }

    /// App-only content filters keep the rest of the desktop, menu bar, cursor and audio out of the stream.
    static func main() async throws {
        let a = Array(CommandLine.arguments.dropFirst())
        guard a.count == 3, ["ko","en"].contains(a[0]) else { throw StudioError.invalidInput }
        let target = URL(fileURLWithPath: a[1])
        guard !FileManager.default.fileExists(atPath: target.path) else { throw StudioError.outputExists }
        guard CGPreflightScreenCaptureAccess() else { throw StudioError.captureUnavailable }
        let session = CGSessionCopyCurrentDictionary() as? [String: Any]
        guard session?["CGSSessionScreenIsLocked"] as? Bool != true else { throw StudioError.locked }
        let namespace = ProcessInfo.processInfo.environment["DC_PRESS_NAMESPACE"] ?? "kr.flyjung.DynamicContinent.QA.Press039"
        guard namespace == "kr.flyjung.DynamicContinent.QA.Press039" || namespace.hasPrefix("kr.flyjung.DynamicContinent.QA.Press039.") else { throw StudioError.invalidInput }
        let id = namespace + "." + a[0]
        let apps = NSRunningApplication.runningApplications(withBundleIdentifier: id).filter {
            $0.bundleURL?.lastPathComponent == "Dynamic Continent Press.app"
        }
        guard apps.count == 1, let privateHost = apps.first else { throw StudioError.noPrivateHost }
        let content = try await SCShareableContent.excludingDesktopWindows(false,onScreenWindowsOnly:false)
        guard let display = content.displays.first(where: { CGDisplayIsBuiltin($0.displayID) != 0 }),
              let host = content.applications.first(where: { $0.processID == privateHost.processIdentifier && $0.bundleIdentifier == id }),
              let screen = NSScreen.screens.first(where: { ($0.deviceDescription[.init("NSScreenNumber")] as? NSNumber)?.uint32Value == display.displayID })
        else { throw StudioError.captureUnavailable }
        let paperID = namespace + ".StudioPaper"
        let papers = NSRunningApplication.runningApplications(withBundleIdentifier:paperID)
        guard papers.count == 1, let pid = papers.first?.processIdentifier,
              let paper = content.applications.first(where: { $0.processID == pid && $0.bundleIdentifier == paperID })
        else { throw StudioError.captureUnavailable }
        let hardware = a[2] == "context"
        var sources = [host, paper]
        if hardware {
            guard let island = content.applications.first(where: { $0.bundleIdentifier == "com.apple.MenuBarAgent" }) else {
                FileHandle.standardError.write(Data("MenuBarAgent is not available in ScreenCaptureKit's application list.\n".utf8))
                throw StudioError.captureUnavailable
            }
            sources.append(island)
        }
        let filter = SCContentFilter(display: display, including:sources, exceptingWindows:[])
        filter.includeMenuBar = false
        let config = SCStreamConfiguration()
        let wide = ProcessInfo.processInfo.environment["DC_PRESS_WIDE"] == "1"
        let width: CGFloat = hardware ? 456 : (wide ? 1088 : 640)
        let height: CGFloat = hardware ? 300 : (wide ? 680 : 400)
        let center = screen.frame.midX - screen.frame.minX
        let sourceY: CGFloat = hardware ? 0 : 9
        config.sourceRect = .init(x:center - width / 2, y:sourceY, width:width, height:height)
        config.width = Int(width * 2)
        config.height = Int(height * 2)
        let fps = ProcessInfo.processInfo.environment["DC_PRESS_FPS"] == "60" ? 60 : 30
        config.minimumFrameInterval = CMTime(value:1, timescale:Int32(fps))
        config.showsCursor = false
        config.capturesAudio = false
        config.captureMicrophone = false
        config.shouldBeOpaque = true
        let background = CGColor(srgbRed:0.838, green:0.867, blue:0.925, alpha:1)
        defer { withExtendedLifetime(background) {} }
        config.backgroundColor = background
        if a[2] == "shot" || hardware {
            let cg = try await SCScreenshotManager.captureImage(contentFilter:filter, configuration:config)
            if hardware {
                // Only a tightly cropped system camera island may differ from the selected product + empty paper.
                let base = SCContentFilter(display:display,including:[host,paper],exceptingWindows:[])
                base.includeMenuBar = false
                let reference = try await SCScreenshotManager.captureImage(contentFilter:base,configuration:config)
                guard let imagePixels = rgba(cg), let basePixels = rgba(reference) else { throw StudioError.captureUnavailable }
                var changedInside = 0, unexpected = 0
                var internalMarks = 0
                let middle = cg.width / 2
                var cameraRows: [Int: ClosedRange<Int>] = [:]
                for y in 6..<82 {
                    let dark = (middle - 128..<middle + 128).filter { x in
                        let ix = 4 * (y * cg.width + x)
                        return (0..<3).allSatisfy { imagePixels[ix+$0] < 26 && basePixels[ix+$0] > 80 }
                    }
                    guard let left = dark.first, let right = dark.last, left < middle, right >= middle else { continue }
                    cameraRows[y] = left...right
                    changedInside += dark.count
                    // The isolated hardware capture may contain a wider pill. Only preserve a solid
                    // black capsule. Any glyph or activity inside the pill prevents publication.
                    if right - left > 10 {
                        for x in (left + 3)..<(right - 2) {
                            let ix = 4 * (y * cg.width + x)
                            if (0..<3).contains(where: { imagePixels[ix+$0] > 35 }) { internalMarks += 1 }
                        }
                    }
                }
                for y in 0..<cg.height {
                    let adjacent = ((y-2)...(y+2)).compactMap { cameraRows[$0] }
                    for x in 0..<cg.width {
                        let ix = 4 * (y * cg.width + x)
                        guard (0..<3).contains(where: { abs(Int(imagePixels[ix+$0]) - Int(basePixels[ix+$0])) > 12 }) else { continue }
                        let resemblesCapsuleEdge = adjacent.contains { (x >= $0.lowerBound - 3) && (x <= $0.upperBound + 3) }
                            && (0..<3).allSatisfy { Int(imagePixels[ix+$0]) <= Int(basePixels[ix+$0]) + 12 }
                        if !resemblesCapsuleEdge {
                            unexpected += 1
                        }
                    }
                }
                let capsuleWidth = cameraRows.values.map(\.count).max() ?? 0
                print("camera-area dark pixel difference=\(changedInside) exterior pixel difference=\(unexpected) internal glyph pixels=\(internalMarks) capsule width=\(capsuleWidth)")
                fflush(stdout)
                guard changedInside > 1500, unexpected < 32, internalMarks == 0 else { throw StudioError.captureUnavailable }
            }
            try NSBitmapImageRep(cgImage:cg).representation(using:.png,properties:[:])!.write(to:target)
            return
        }
        guard let duration = Double(a[2]), duration > 0, duration <= 90 else { throw StudioError.invalidInput }
        config.pixelFormat = kCVPixelFormatType_32BGRA
        let capture = SCStream(filter:filter, configuration:config, delegate:nil)
        let bounds = CGDisplayBounds(display.displayID)
        let parking = ProcessInfo.processInfo.environment["DC_PRESS_UNPINNED"] == "1"
            ? CGPoint(x: bounds.midX, y: bounds.minY + 52) : nil
        let output = try Writer(url:target,width:config.width,height:config.height,fps:fps,parkedPointer:parking)
        try capture.addStreamOutput(output,type:.screen,sampleHandlerQueue:output.queue)
        try await capture.startCapture()
        for _ in 0..<120 where output.queue.sync(execute:{ output.frames == 0 }) {
            try await Task.sleep(for:.milliseconds(25))
        }
        guard output.queue.sync(execute:{ output.frames > 0 }) else { throw StudioError.unexpectedEnd }
        print("recording \(id) width=\(config.width) height=\(config.height) audio=false cursor=false displayFilter=isolatedProductAndStudioBackdrop")
        fflush(stdout)
        let start = ProcessInfo.processInfo.systemUptime
        let directory = target.deletingLastPathComponent()
        let keys = ["dashboard", "files-tab", "files", "tools", "library", "search", "detail"]
        while ProcessInfo.processInfo.systemUptime - start < duration {
            if let error = output.queue.sync(execute: { output.error }) {
                try await capture.stopCapture()
                throw error
            }
            for key in keys {
                let request = directory.appendingPathComponent(key + ".request")
                if FileManager.default.fileExists(atPath:request.path) {
                    try output.saveLastFrame(to:directory.appendingPathComponent(key + ".png"))
                    try FileManager.default.removeItem(at:request)
                }
            }
            if FileManager.default.fileExists(atPath:directory.appendingPathComponent("stop.request").path) { break }
            try await Task.sleep(for:.milliseconds(30))
        }
        let elapsed = ProcessInfo.processInfo.systemUptime - start
        try await capture.stopCapture()
        try output.finish(elapsed:elapsed)
    }
}
