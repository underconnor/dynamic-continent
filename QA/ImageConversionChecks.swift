import AppKit
import ImageIO
import IslandCore
import UniformTypeIdentifiers

@main
@MainActor
private enum ImageConversionChecks {
    static func main() throws {
        let identifier = "kr.flyjung.DynamicContinent.QA.ImageConversion"
        guard Bundle.main.bundleIdentifier == identifier else {
            fatalError("Run QA/check-image-conversion.sh")
        }
        let files = FileManager.default
        let sandbox = try files.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: false)
        precondition(sandbox.pathComponents.contains(identifier), "Run the checks in the app's isolated sandbox")
        let root = files.temporaryDirectory.appendingPathComponent("image-conversion-\(UUID())", isDirectory: true)
        try files.createDirectory(at: root, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        defer { try? files.removeItem(at: root) }
        let model = HostSessionModel(directory: root.appendingPathComponent("store", isDirectory: true))

        let original = root.appendingPathComponent("orientation.tiff")
        try makeImage(at: original, type: .tiff, orientation: 6)
        let originalBytes = try Data(contentsOf: original)
        let source = try add(original, to: model)
        let snapshot = try source.vault.shelfSnapshot(of: source.file)
        precondition(ShelfImageConversion.canConvert(snapshot))

        let png = root.appendingPathComponent("converted.png")
        try ShelfImageConversion.export(snapshot, of: source.file, via: source.vault, to: png, as: .png)
        let output = try read(png, type: .png)
        precondition(output.width == 16 && output.height == 32)
        let pixels = NSBitmapImageRep(cgImage: output)
        let inputPixels = NSBitmapImageRep(cgImage: try read(original, type: .tiff))
        let inputRed = try color(in: inputPixels, at: (5, 8))
        let inputGreen = try color(in: inputPixels, at: (26, 8))
        precondition(inputRed.redComponent > inputGreen.redComponent &&
                     inputGreen.greenComponent > inputRed.greenComponent,
                     "Expected distinct source colors, got \(inputRed) and \(inputGreen)")
        try expect(pixels, at: (8, 5), matching: inputRed)
        try expect(pixels, at: (8, 26), matching: inputGreen)
        let sourceAfterConversion = try Data(contentsOf: original)
        precondition(sourceAfterConversion == originalBytes)
        print("PASS verified tray source, oriented PNG dimensions and visible red/green pixels, original unchanged")

        let transparent = root.appendingPathComponent("transparent.png")
        try makeImage(at: transparent, type: .png, transparent: true)
        let alphaSource = try add(transparent, to: model)
        let alphaSnapshot = try alphaSource.vault.shelfSnapshot(of: alphaSource.file)
        let jpeg = root.appendingPathComponent("converted.jpeg")
        try ShelfImageConversion.export(alphaSnapshot, of: alphaSource.file, via: alphaSource.vault, to: jpeg, as: .jpeg)
        let jpegPixels = NSBitmapImageRep(cgImage: try read(jpeg, type: .jpeg))
        let transparentPixels = NSBitmapImageRep(cgImage: try read(transparent, type: .png))
        try expect(jpegPixels, at: (5, 8), matching: color(in: transparentPixels, at: (5, 8)), tolerance: 0.11)
        try expect(jpegPixels, at: (26, 8), matching: NSColor.white.usingColorSpace(.extendedSRGB)!, tolerance: 0.08)
        print("PASS JPEG preserves opaque color and uses the advertised white background for transparency")

        let alias = root.appendingPathComponent("same-inode.png")
        try files.linkItem(at: original, to: alias)
        let symlink = root.appendingPathComponent("symlink.png")
        try files.createSymbolicLink(at: symlink, withDestinationURL: original)
        let existing = root.appendingPathComponent("prior.png")
        let priorBytes = Data("existing destination fixture".utf8)
        try priorBytes.write(to: existing)
        for target in [original, alias, symlink, existing] {
            try expectFailure(.destinationExists) {
                try ShelfImageConversion.export(snapshot, of: source.file, via: source.vault, to: target, as: .png)
            }
        }
        let sourceAfterCollision = try Data(contentsOf: original)
        let linkedBytes = try Data(contentsOf: alias)
        let symlinkTarget = try files.destinationOfSymbolicLink(atPath: symlink.path)
        let existingBytes = try Data(contentsOf: existing)
        precondition(sourceAfterCollision == originalBytes && linkedBytes == originalBytes)
        precondition(symlinkTarget == original.path && existingBytes == priorBytes)

        for type in [UTType.tiff, .gif, .png] {
            let extensionName = try require(type.preferredFilenameExtension)
            let multi = root.appendingPathComponent("multiple.\(extensionName)")
            try makeImage(at: multi, type: type, frames: 2)
            let multiEntry = try add(multi, to: model)
            let multiSnapshot = try multiEntry.vault.shelfSnapshot(of: multiEntry.file)
            let absent = root.appendingPathComponent("should-not-exist-\(extensionName).png")
            precondition(!ShelfImageConversion.canConvert(multiSnapshot))
            try expectFailure(.unsupportedImage) {
                try ShelfImageConversion.export(multiSnapshot, of: multiEntry.file, via: multiEntry.vault, to: absent, as: .png)
            }
            precondition(!files.fileExists(atPath: absent.path))
        }
        print("PASS same-path, hard-link, symlink, existing destination and animated or multipage input preserve all files")

        try files.removeItem(at: alias)
        try files.removeItem(at: original)
        try makeImage(at: original, type: .tiff, transparent: true)
        let replacement = try Data(contentsOf: original)
        let unavailable = root.appendingPathComponent("replaced-output.png")
        do {
            try ShelfImageConversion.export(snapshot, of: source.file, via: source.vault, to: unavailable, as: .png)
            fatalError("An obsolete source was exported")
        } catch FileVaultError.replacedFile {
        } catch FileVaultError.unavailable {}
        let replacementAfterAttempt = try Data(contentsOf: original)
        precondition(!files.fileExists(atPath: unavailable.path) && replacementAfterAttempt == replacement)

        model.remove([source.file.id])
        do {
            _ = try model.shelfFileSource(source.file.id)
            fatalError("The deleted tray row was resolved")
        } catch FileVaultError.unavailable {}

        let missingFolder = root.appendingPathComponent("missing/copy.png")
        do {
            try ShelfImageConversion.export(alphaSnapshot, of: alphaSource.file, via: alphaSource.vault,
                                            to: missingFolder, as: .png)
            fatalError("An invalid destination was written")
        } catch {
            precondition(!files.fileExists(atPath: missingFolder.path))
        }
        print("PASS a replaced original, removed roster UUID and invalid destination roll back without publishing")
    }

    private static func add(_ url: URL, to model: HostSessionModel) throws -> (vault: FileVault, file: SessionFile) {
        precondition(model.add([url]) == nil)
        let entry = try require(model.session?.files.first { $0.name == url.lastPathComponent })
        return try model.shelfFileSource(entry.id)
    }

    private static func makeImage(at url: URL, type: UTType, orientation: Int = 1,
                                  transparent: Bool = false, frames: Int = 1) throws {
        let space = CGColorSpace(name: CGColorSpace.sRGB)!
        let context = try require(CGContext(data: nil, width: 32, height: 16, bitsPerComponent: 8, bytesPerRow: 0,
                                            space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.setFillColor(CGColor(colorSpace: space, components: [1, 0, 0, 1])!)
        context.fill(CGRect(x: 0, y: 0, width: 16, height: 16))
        if !transparent {
            context.setFillColor(CGColor(colorSpace: space, components: [0, 1, 0, 1])!)
            context.fill(CGRect(x: 16, y: 0, width: 16, height: 16))
        }
        let image = try require(context.makeImage())
        let encoder = try require(CGImageDestinationCreateWithURL(url as CFURL, type.identifier as CFString, frames, nil))
        if frames > 1 && type == .png {
            CGImageDestinationSetProperties(encoder, [
                kCGImagePropertyPNGDictionary: [kCGImagePropertyAPNGLoopCount: 0]
            ] as CFDictionary)
        }
        for _ in 0..<frames {
            var properties: [CFString: Any] = [kCGImagePropertyOrientation: orientation]
            if frames > 1 && type == .png {
                properties[kCGImagePropertyPNGDictionary] = [kCGImagePropertyAPNGDelayTime: 0.125]
            }
            if frames > 1 && type == .gif {
                properties[kCGImagePropertyGIFDictionary] = [kCGImagePropertyGIFDelayTime: 0.125]
            }
            CGImageDestinationAddImage(encoder, image, properties as CFDictionary)
        }
        precondition(CGImageDestinationFinalize(encoder))
    }

    private static func read(_ url: URL, type: UTType) throws -> CGImage {
        let source = try require(CGImageSourceCreateWithURL(url as CFURL, nil))
        precondition(CGImageSourceGetType(source) as String? == type.identifier && CGImageSourceGetCount(source) == 1)
        return try require(CGImageSourceCreateImageAtIndex(source, 0, nil))
    }

    private static func color(in image: NSBitmapImageRep, at point: (x: Int, y: Int)) throws -> NSColor {
        try require(image.colorAt(x: point.x, y: point.y)?.usingColorSpace(.extendedSRGB))
    }

    private static func expect(_ image: NSBitmapImageRep, at point: (x: Int, y: Int),
                               matching expected: NSColor, tolerance: CGFloat = 0.05) throws {
        let actual = try color(in: image, at: point)
        let actualRGB = [actual.redComponent, actual.greenComponent, actual.blueComponent]
        let expectedRGB = [expected.redComponent, expected.greenComponent, expected.blueComponent]
        for (sample, target) in zip(actualRGB, expectedRGB) {
            precondition(abs(sample - target) <= tolerance, "Unexpected output color \(actual), expected \(expected)")
        }
    }

    private static func expectFailure(_ expected: ShelfImageConversionError, _ operation: () throws -> Void) throws {
        do {
            try operation()
            fatalError("Expected image conversion to reject the input or destination")
        } catch let error as ShelfImageConversionError {
            precondition(error == expected)
        }
    }

    private static func require<T>(_ value: T?) throws -> T {
        guard let value else { throw CocoaError(.fileReadCorruptFile) }
        return value
    }
}
