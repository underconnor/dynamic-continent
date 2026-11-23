import AVFoundation
import Foundation
import ImageIO
import UniformTypeIdentifiers

let arguments = CommandLine.arguments
let video = URL(fileURLWithPath: arguments[1])
let output = URL(fileURLWithPath: arguments[2], isDirectory: true)
let asset = AVURLAsset(url: video)
let duration = try await asset.load(.duration)
guard duration.seconds.isFinite, duration.seconds > 0 else { throw CocoaError(.fileReadCorruptFile) }
let generator = AVAssetImageGenerator(asset: asset)
generator.appliesPreferredTrackTransform = true
generator.requestedTimeToleranceBefore = .zero
generator.requestedTimeToleranceAfter = .zero

let positions = arguments.dropFirst(3).map { Double($0)! }.sorted()
for (index, position) in positions.enumerated() {
    let boundedTime = min(position, max(0, duration.seconds - 0.025))
    let time = CMTime(seconds: boundedTime, preferredTimescale: 600)
    let (image, actualTime) = try await generator.image(at: time)
    let file = String(format: "%02d-requested-%06.3fs-frame-%06.3fs.png", index + 1, position, actualTime.seconds)
    if let destination = CGImageDestinationCreateWithURL(
        output.appending(path: file) as CFURL,
        UTType.png.identifier as CFString,
        1,
        nil
    ) {
        CGImageDestinationAddImage(destination, image, nil)
        guard CGImageDestinationFinalize(destination) else { throw CocoaError(.fileWriteUnknown) }
        print(file)
    } else {
        throw CocoaError(.fileWriteUnknown)
    }
}
