import AppKit
import Darwin
import ImageIO
import IslandCore
import UniformTypeIdentifiers

enum ShelfImageFormat: Sendable {
    case png, jpeg

    var type: UTType { self == .png ? .png : .jpeg }
    var filenameExtension: String { self == .png ? "png" : "jpeg" }
}

enum ShelfImageConversionError: LocalizedError {
    case unsupportedImage, destinationExists, cannotSave

    var errorDescription: String? {
        switch self {
        case .unsupportedImage: DCText("단일 이미지의 사본만 변환할 수 있습니다.")
        case .destinationExists: DCText("이미 사용 중인 이름입니다. 새 이름을 선택하세요.")
        case .cannotSave: DCText("변환한 이미지 사본을 저장할 수 없습니다.")
        }
    }
}

enum ShelfImageConversion {
    private static let maximumPixels = 64_000_000
    private static let supportedSources = Set([UTType.jpeg, .png, .tiff, .heic, .heif, .bmp].map(\.identifier))

    static func canConvert(_ snapshot: ShelfFileSnapshot) -> Bool {
        withExtendedLifetime(snapshot) { readableImage(at: snapshot.url) != nil }
    }

    private static func readableImage(at url: URL) -> (source: CGImageSource, width: Int, height: Int, swapsAxes: Bool)? {
        let options = [kCGImageSourceShouldCache: false] as CFDictionary
        guard let source = CGImageSourceCreateWithURL(url as CFURL, options),
              let sourceType = CGImageSourceGetType(source) as String?, supportedSources.contains(sourceType),
              CGImageSourceGetStatus(source) == .statusComplete, CGImageSourceGetCount(source) == 1,
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, options) as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? Int, width > 0,
              let height = properties[kCGImagePropertyPixelHeight] as? Int, height > 0,
              width <= maximumPixels / height else { return nil }
        let orientation = properties[kCGImagePropertyOrientation] as? Int ?? 1
        guard (1...8).contains(orientation) else { return nil }
        if sourceType == UTType.png.identifier {
            let containerProperties = CGImageSourceCopyProperties(source, options) as? [CFString: Any]
            for metadata in [properties, containerProperties ?? [:]] {
                let png = metadata[kCGImagePropertyPNGDictionary] as? [CFString: Any]
                if png?[kCGImagePropertyAPNGLoopCount] != nil || png?[kCGImagePropertyAPNGFrameInfoArray] != nil {
                    return nil
                }
            }
        }
        return (source, width, height, (5...8).contains(orientation))
    }

    @MainActor
    static func chooseDestination(for file: SessionFile, format: ShelfImageFormat) async -> (url: URL?, panel: NSSavePanel) {
        let panel = NSSavePanel()
        let validator = ShelfImageSaveValidator()
        panel.delegate = validator
        panel.title = DCText("변환한 이미지 사본 저장")
        panel.message = DCText("새 이름으로 이미지 사본을 저장합니다.")
        panel.allowedContentTypes = [format.type]
        panel.canCreateDirectories = true
        panel.isExtensionHidden = false
        let basename = (file.name as NSString).deletingPathExtension
        let filename = DCText("%@ 사본", basename.isEmpty ? file.name : basename)
        panel.nameFieldStringValue = filename + "." + format.filenameExtension
        NSApp.activate()
        let result = await panel.begin()
        return withExtendedLifetime(validator) { (result == .OK ? panel.url : nil, panel) }
    }

    static func export(_ snapshot: ShelfFileSnapshot, of file: SessionFile, via vault: FileVault,
                       to destination: URL, as format: ShelfImageFormat) throws {
        try Task.checkCancellation()
        let scoped = destination.startAccessingSecurityScopedResource()
        defer { if scoped { destination.stopAccessingSecurityScopedResource() } }
        try requireNewDestination(destination, inspectingOnly: false)
        try vault.withOriginalURL(of: file) { _ in
            try withExtendedLifetime(snapshot) {
                try encodeAndPublish(snapshot.url, to: destination, as: format)
            }
        }
    }

    fileprivate static func requireNewDestination(_ url: URL, inspectingOnly: Bool) throws {
        guard url.isFileURL, url.host?.isEmpty != false || url.host?.lowercased() == "localhost" else {
            throw ShelfImageConversionError.cannotSave
        }
        var info = stat()
        if lstat(url.path, &info) == 0 { throw ShelfImageConversionError.destinationExists }
        let code = errno
        // The panel can ask for validation before granting the write scope.
        if inspectingOnly && (code == EACCES || code == EPERM) { return }
        if code != ENOENT { throw ShelfImageConversionError.cannotSave }
    }

    private static func encodeAndPublish(_ sourceURL: URL, to destination: URL, as format: ShelfImageFormat) throws {
        guard let input = readableImage(at: sourceURL) else { throw ShelfImageConversionError.unsupportedImage }
        let options = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: max(input.width, input.height)
        ] as CFDictionary
        guard let oriented = CGImageSourceCreateThumbnailAtIndex(input.source, 0, options),
              oriented.width == (input.swapsAxes ? input.height : input.width),
              oriented.height == (input.swapsAxes ? input.width : input.height) else {
            throw ShelfImageConversionError.unsupportedImage
        }
        try Task.checkCancellation()
        let pixels = try exportPixels(oriented, as: format)
        let files = FileManager.default
        let directory = try files.url(for: .itemReplacementDirectory, in: .userDomainMask,
                                      appropriateFor: destination, create: true)
        defer { try? files.removeItem(at: directory) }
        let temporary = directory.appendingPathComponent("image.(format.filenameExtension)", isDirectory: false)
        guard let encoder = CGImageDestinationCreateWithURL(temporary as CFURL, format.type.identifier as CFString, 1, nil) else {
            throw ShelfImageConversionError.cannotSave
        }
        let properties = format == .jpeg ? [kCGImageDestinationLossyCompressionQuality: 0.92] as CFDictionary : nil
        CGImageDestinationAddImage(encoder, pixels, properties)
        guard CGImageDestinationFinalize(encoder) else { throw ShelfImageConversionError.cannotSave }
        try Task.checkCancellation()
        guard renamex_np(temporary.path, destination.path, UInt32(RENAME_EXCL)) == 0 else {
            throw errno == EEXIST ? ShelfImageConversionError.destinationExists : ShelfImageConversionError.cannotSave
        }
    }

    private static func exportPixels(_ image: CGImage, as format: ShelfImageFormat) throws -> CGImage {
        let sourceSpace = image.colorSpace
        if format == .png, sourceSpace?.model == .rgb || sourceSpace?.model == .monochrome { return image }
        let space = sourceSpace.flatMap { $0.model == .rgb ? $0 : nil } ?? CGColorSpace(name: CGColorSpace.sRGB)
        let alpha = format == .jpeg ? CGImageAlphaInfo.noneSkipLast : .premultipliedLast
        guard let space, let context = CGContext(data: nil, width: image.width, height: image.height,
                                                 bitsPerComponent: 8, bytesPerRow: 0, space: space,
                                                 bitmapInfo: alpha.rawValue) else {
            throw ShelfImageConversionError.cannotSave
        }
        let bounds = CGRect(x: 0, y: 0, width: image.width, height: image.height)
        if format == .jpeg {
            context.setFillColor(gray: 1, alpha: 1)
            context.fill(bounds)
        }
        context.draw(image, in: bounds)
        guard let result = context.makeImage() else { throw ShelfImageConversionError.cannotSave }
        return result
    }
}

@MainActor
private final class ShelfImageSaveValidator: NSObject, NSOpenSavePanelDelegate {
    func panel(_ sender: Any, validate url: URL) throws {
        try ShelfImageConversion.requireNewDestination(url, inspectingOnly: true)
    }
}
