import AppKit
import ImageIO
import UniformTypeIdentifiers

struct ShelfPhotoWidget: Hashable, Sendable {
    let id: UUID
    let assetID: UUID
    let name: String

    init?(id: UUID, assetID: UUID, name: String) {
        let cleaned = String(name.split(whereSeparator: \.isNewline).joined(separator: " ")
            .filter { !$0.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains) }
            .trimmingCharacters(in: .whitespaces).prefix(255))
        guard !cleaned.isEmpty else { return nil }
        self.id = id
        self.assetID = assetID
        self.name = cleaned
    }

    init?(fields: [Substring]) {
        guard fields.count == 4, let id = UUID(uuidString: String(fields[1])),
              let assetID = UUID(uuidString: String(fields[2])),
              let bytes = Data(base64Encoded: String(fields[3])), let name = String(data: bytes, encoding: .utf8)
        else { return nil }
        self.init(id: id, assetID: assetID, name: name)
    }

    var preferenceValue: String {
        "photo|\(id.uuidString)|\(assetID.uuidString)|\(Data(name.utf8).base64EncodedString())"
    }

    static func setting(_ photo: ShelfPhotoWidget, replacing original: ShelfPhotoWidget?,
                        in widgets: [NotchShelfWidget]) -> [NotchShelfWidget]? {
        guard let original else { return widgets + [.photo(photo)] }
        guard let index = widgets.firstIndex(of: .photo(original)) else { return nil }
        var result = widgets
        result[index] = .photo(photo)
        return result
    }
}

enum ShelfPhotoWidgetsPreference {
    static let key = "shelfPhotoWidgetsEnabled"

    static func isEnabled(in defaults: UserDefaults = .standard) -> Bool {
        defaults.bool(forKey: key)
    }
}

struct ShelfPhotoLibrary: Sendable {
    enum ImportError: Error { case unreadable, storageUnavailable }

    private static let maximumPixelSize = 960
    private let directory: URL?

    static let current = ShelfPhotoLibrary(directory: FileManager.default.urls(for: .applicationSupportDirectory,
                                                                               in: .userDomainMask).first?
        .appendingPathComponent("DynamicContinent", isDirectory: true)
        .appendingPathComponent("PhotoWidgets", isDirectory: true))

    init(directory: URL?) { self.directory = directory }

    func importSelectedImage(_ url: URL, replacing original: ShelfPhotoWidget?) throws -> ShelfPhotoWidget {
        guard let directory else { throw ImportError.storageUnavailable }
        let scope = url.startAccessingSecurityScopedResource()
        defer { if scope { url.stopAccessingSecurityScopedResource() } }
        guard url.isFileURL, (try? url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true,
              let photo = ShelfPhotoWidget(id: original?.id ?? UUID(), assetID: UUID(), name: url.lastPathComponent),
              let source = CGImageSourceCreateWithURL(url as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary),
              let format = CGImageSourceGetType(source), UTType(format as String)?.conforms(to: .image) == true,
              let image = Self.thumbnail(from: source, applyOrientation: true)
        else { throw ImportError.unreadable }

        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil)
        else { throw ImportError.storageUnavailable }
        // Encode a fresh image so the private copy contains pixels without the source metadata.
        CGImageDestinationAddImage(destination, image, nil)
        guard CGImageDestinationFinalize(destination) else { throw ImportError.storageUnavailable }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
        try (data as Data).write(to: assetURL(for: photo, in: directory), options: .atomic)
        return photo
    }

    func thumbnail(for photo: ShelfPhotoWidget) -> CGImage? {
        guard let directory, let source = CGImageSourceCreateWithURL(assetURL(for: photo, in: directory) as CFURL, nil)
        else { return nil }
        return Self.thumbnail(from: source, applyOrientation: false)
    }

    func remove(_ photo: ShelfPhotoWidget) {
        guard let directory else { return }
        try? FileManager.default.removeItem(at: assetURL(for: photo, in: directory))
    }

    func removeUnreferencedAssets(keeping assetIDs: Set<UUID>) {
        let fileManager = FileManager.default
        guard let directory, let directoryValues = try? directory.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey]),
              directoryValues.isDirectory == true, directoryValues.isSymbolicLink == false,
              let files = try? fileManager.contentsOfDirectory(at: directory,
                                                               includingPropertiesForKeys: [.isRegularFileKey, .isSymbolicLinkKey],
                                                               options: .skipsHiddenFiles)
        else { return }
        for file in files {
            guard file.pathExtension == "png", let id = UUID(uuidString: file.deletingPathExtension().lastPathComponent),
                  file.lastPathComponent == "\(id.uuidString).png", !assetIDs.contains(id),
                  let values = try? file.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey]),
                  values.isRegularFile == true, values.isSymbolicLink == false
            else { continue }
            try? fileManager.removeItem(at: file)
        }
    }

    private func assetURL(for photo: ShelfPhotoWidget, in directory: URL) -> URL {
        directory.appendingPathComponent(photo.assetID.uuidString).appendingPathExtension("png")
    }

    private static func thumbnail(from source: CGImageSource, applyOrientation: Bool) -> CGImage? {
        CGImageSourceCreateThumbnailAtIndex(source, 0, [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: applyOrientation,
            kCGImageSourceThumbnailMaxPixelSize: maximumPixelSize,
            kCGImageSourceShouldCacheImmediately: true
        ] as CFDictionary)
    }
}

actor ShelfPhotoThumbnailLoader {
    static let shared = ShelfPhotoThumbnailLoader(library: .current)

    private let library: ShelfPhotoLibrary

    init(library: ShelfPhotoLibrary) { self.library = library }

    func thumbnail(for photo: ShelfPhotoWidget) -> CGImage? {
        guard !Task.isCancelled else { return nil }
        return library.thumbnail(for: photo)
    }
}
