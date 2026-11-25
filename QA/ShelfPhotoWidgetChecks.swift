import AppKit
import ImageIO
import UniformTypeIdentifiers

@main
@MainActor
private enum ShelfPhotoWidgetChecks {
    static func main() async throws {
        guard let identifier = Bundle.main.bundleIdentifier,
              identifier.hasPrefix("kr.flyjung.DynamicContinent.QA.PhotoWidgets.") else {
            fatalError("Run QA/check-photo-widgets.sh with an evidence directory.")
        }
        if CommandLine.arguments[1] == "--reopen" {
            checkReopenedPhotos(arguments: Array(CommandLine.arguments.dropFirst(2)))
            return
        }
        let output = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
        let scratch = URL(fileURLWithPath: CommandLine.arguments[2], isDirectory: true)
        let libraryPath = scratch.appendingPathComponent("PhotoWidgets", isDirectory: true)
        let library = ShelfPhotoLibrary(directory: libraryPath)
        let defaults = UserDefaults.standard
        defer { defaults.removePersistentDomain(forName: identifier) }
        NSApplication.shared.setActivationPolicy(.prohibited)

        let clock = NotchShelfWidget.worldClock(ShelfWorldClock(zoneIdentifier: "Asia/Seoul")!)
        let legacy = [.tray, clock, .clock]
        precondition(!ShelfPhotoWidgetsPreference.isEnabled(in: defaults))
        NotchShelfPreferences.saveWidgets(legacy, in: defaults, photoLibrary: library)

        let source = scratch.appendingPathComponent("Synthetic, photo | 가나다.jpg")
        let other = scratch.appendingPathComponent("Other synthetic photo.jpg")
        try writeFixture(to: source, orientation: 6, colors: [.systemBlue, .systemCyan, .systemPink])
        try writeFixture(to: other, orientation: 1, colors: [.systemOrange, .systemYellow, .systemPurple])
        let first = try library.importSelectedImage(source, replacing: nil)
        let second = try library.importSelectedImage(source, replacing: nil)
        precondition(first.id != second.id && first.assetID != second.assetID && first.name == second.name)
        precondition(first.name == source.lastPathComponent)
        var widgets = ShelfPhotoWidget.setting(first, replacing: nil, in: legacy)!
        widgets = ShelfPhotoWidget.setting(second, replacing: nil, in: widgets)!
        NotchShelfPreferences.saveWidgets(widgets, in: defaults, photoLibrary: library)
        precondition(NotchShelfPreferences.decodeWidgets(defaults.string(forKey: NotchShelfPreferences.widgetsKey)) == widgets)
        precondition(NotchShelfWidget(rawValue: "photo|invalid-id|invalid-asset|value") == nil)

        let rotated = library.thumbnail(for: first)!
        precondition(rotated.height == 960 && rotated.width == 540)
        let file = libraryPath.appendingPathComponent(first.assetID.uuidString).appendingPathExtension("png")
        let savedImage = CGImageSourceCreateWithURL(file as CFURL, nil)!
        let savedProperties = CGImageSourceCopyPropertiesAtIndex(savedImage, 0, nil) as! [CFString: Any]
        precondition(savedProperties[kCGImagePropertyGPSDictionary] == nil)
        precondition(savedProperties[kCGImagePropertyOrientation] as? Int ?? 1 == 1)
        try FileManager.default.removeItem(at: source)
        let reopenedLibrary = ShelfPhotoLibrary(directory: libraryPath)
        let reopenedPhoto = NotchShelfPreferences.decodeWidgets(defaults.string(forKey: NotchShelfPreferences.widgetsKey)).last!.photo!
        precondition(reopenedLibrary.thumbnail(for: reopenedPhoto) != nil)

        let changed = try library.importSelectedImage(other, replacing: first)
        let updated = ShelfPhotoWidget.setting(changed, replacing: first, in: widgets)!
        precondition(changed.id == first.id && changed.assetID != first.assetID)
        precondition(updated == legacy + [.photo(changed), .photo(second)])
        precondition(ShelfPhotoWidget.setting(changed, replacing: first, in: updated) == nil)
        NotchShelfPreferences.saveWidgets(updated, in: defaults, photoLibrary: library)
        precondition(library.thumbnail(for: first) == nil && library.thumbnail(for: second) != nil)
        precondition(defaults.synchronize())
        let reopened = Process()
        reopened.executableURL = URL(fileURLWithPath: CommandLine.arguments[0])
        reopened.arguments = ["--reopen", libraryPath.path, changed.id.uuidString, second.id.uuidString, changed.name, second.name]
        try reopened.run()
        reopened.waitUntilExit()
        precondition(reopened.terminationStatus == 0)

        let broken = scratch.appendingPathComponent("Broken fixture.jpg")
        try Data("invalid".utf8).write(to: broken)
        do {
            _ = try library.importSelectedImage(broken, replacing: second)
            preconditionFailure("A broken image was accepted")
        } catch ShelfPhotoLibrary.ImportError.unreadable { }
        precondition(NotchShelfPreferences.decodeWidgets(defaults.string(forKey: NotchShelfPreferences.widgetsKey)) == updated)
        print("PASS distinct copies, delimiter-safe settings, orientation, bounded pixels, GPS removal, relaunch copy, replacement, corrupt rejection")

        try checkStartupReconciliation(library: library, directory: libraryPath, source: other,
                                       savedWidgets: updated, defaults: defaults)

        defaults.set(true, forKey: ShelfPhotoWidgetsPreference.key)
        let missing = ShelfPhotoWidget(id: UUID(), assetID: UUID(), name: "Missing fixture.jpg")!
        try await checkHome(library: library, widgets: [.photo(changed), .photo(second), .photo(missing), clock], output: output)

        NotchShelfPreferences.saveWidgets(updated.filter { $0.photo != second }, in: defaults, photoLibrary: library)
        precondition(library.thumbnail(for: second) == nil && library.thumbnail(for: changed) != nil)
        NotchShelfPreferences.saveWidgets(nil, in: defaults, photoLibrary: library)
        precondition(library.thumbnail(for: changed) == nil)
        precondition(defaults.string(forKey: NotchShelfPreferences.widgetsKey) == nil)
        print("PASS removal and restoring defaults delete only unreferenced thumbnails")
    }

    private static func checkStartupReconciliation(library: ShelfPhotoLibrary, directory: URL, source: URL,
                                                   savedWidgets: [NotchShelfWidget], defaults: UserDefaults) throws {
        let files = FileManager.default
        let orphan = try library.importSelectedImage(source, replacing: nil)
        let saved = NotchShelfPreferences.encodeWidgets(savedWidgets)
        let affected = savedWidgets.compactMap(\.photo)
        let sharedID = ShelfPhotoWidget(id: affected[0].id, assetID: orphan.assetID, name: "Conflicting fixture")!
        let malformedLayouts: [Any] = [saved + ",unknown", saved + ",", saved + "," + sharedID.preferenceValue, 42]
        for layout in malformedLayouts {
            defaults.set(layout, forKey: NotchShelfPreferences.widgetsKey)
            NotchShelfPreferences.reconcilePhotoLibrary(in: defaults, photoLibrary: library)
            precondition(library.thumbnail(for: orphan) != nil)
            precondition(defaults.object(forKey: NotchShelfPreferences.widgetsKey) as? NSObject == layout as? NSObject)
        }

        let unrelated = ["outside.png", "\(UUID().uuidString).PNG", "\(UUID().uuidString.lowercased()).png", "\(UUID().uuidString).jpg"]
            .map { directory.appendingPathComponent($0) }
        for file in unrelated { try files.copyItem(at: source, to: file) }
        let assetSymlink = directory.appendingPathComponent("\(UUID().uuidString).png")
        try files.createSymbolicLink(at: assetSymlink, withDestinationURL: unrelated[0])
        let subdirectory = directory.appendingPathComponent("\(UUID().uuidString).png", isDirectory: true)
        try files.createDirectory(at: subdirectory, withIntermediateDirectories: false)
        let redirected = directory.deletingLastPathComponent().appendingPathComponent("linked-library", isDirectory: true)
        try files.createSymbolicLink(at: redirected, withDestinationURL: directory)

        defaults.set(saved, forKey: NotchShelfPreferences.widgetsKey)
        precondition(!ShelfPhotoWidgetsPreference.isEnabled(in: defaults))
        NotchShelfPreferences.reconcilePhotoLibrary(in: defaults, photoLibrary: ShelfPhotoLibrary(directory: redirected))
        precondition(library.thumbnail(for: orphan) != nil)
        NotchShelfPreferences.reconcilePhotoLibrary(in: defaults, photoLibrary: library)
        precondition(library.thumbnail(for: orphan) == nil)
        precondition(affected.allSatisfy { library.thumbnail(for: $0) != nil })
        precondition((unrelated + [assetSymlink, subdirectory]).allSatisfy { files.fileExists(atPath: $0.path) })
        precondition(defaults.string(forKey: NotchShelfPreferences.widgetsKey) == saved)
        print("PASS startup removes orphan UUID thumbnails and preserves referenced photos, invalid layouts, external files, directories and links")
    }

    private static func checkReopenedPhotos(arguments: [String]) {
        let library = ShelfPhotoLibrary(directory: URL(fileURLWithPath: arguments[0], isDirectory: true))
        let widgets = NotchShelfPreferences.decodeWidgets(UserDefaults.standard.string(forKey: NotchShelfPreferences.widgetsKey))
        let photos = widgets.compactMap(\.photo)
        precondition(photos.map { $0.id.uuidString } == Array(arguments[1...2]))
        precondition(photos.map(\.name) == Array(arguments[3...4]))
        precondition(photos.allSatisfy { library.thumbnail(for: $0) != nil })
        print("PASS a fresh process reopens the replacement and the other instance in saved order")
    }

    private static func checkHome(library: ShelfPhotoLibrary, widgets: [NotchShelfWidget], output: URL) async throws {
        UserDefaults.standard.set(DCLanguage.english.rawValue, forKey: DCLanguage.defaultsKey)
        var state = NotchShelfState()
        state.widgets = widgets
        precondition(state.visibleWidgets == [widgets.last!])
        precondition(!ShelfCatalogKind.widgets.entries(in: state).contains { $0.item == .photo })
        state.showsPhotoWidgets = true
        precondition(state.visibleWidgets == widgets)
        let entry = ShelfCatalogKind.widgets.entries(in: state).first { $0.item == .photo }!
        precondition(!entry.isAdded && entry.item.title == "Photo" && entry.item.matches("사진 image"))

        var actions: [NotchShelfAction] = []
        let shelf = NotchShelfView(onAction: { actions.append($0) }, onPage: { _ in },
                                   photoLoader: ShelfPhotoThumbnailLoader(library: library))
        let size = NotchShelfView.panelSize
        let edge = NSScreen.screens.map { $0.frame.maxX }.max() ?? 0
        let window = NSWindow(contentRect: NSRect(origin: NSPoint(x: edge + 1024, y: 0), size: size),
                              styleMask: .borderless, backing: .buffered, defer: false)
        window.contentView = shelf
        window.orderBack(nil)
        shelf.setExpanded(true, animated: false)
        shelf.update(state: state, page: .dashboard, feedback: nil, animated: false)
        shelf.layoutSubtreeIfNeeded()
        let buttons = descendants(shelf).compactMap { $0 as? NSButton }
        let tiles = widgets.prefix(3).map { widget in buttons.first { $0.accessibilityIdentifier() == widget.id }! }
        for _ in 0..<100 where !hasThumbnail(tiles[1]) || tiles[2].accessibilityValue() as? String != "Photo Unavailable" {
            try await Task.sleep(for: .milliseconds(10))
        }
        precondition(hasThumbnail(tiles[0]) && hasThumbnail(tiles[1]) && !hasThumbnail(tiles[2]))
        precondition(tiles[2].accessibilityValue() as? String == "Photo Unavailable")
        precondition(tiles[1].accessibilityLabel() == "\(widgets[1].title) Photo Widget")
        tiles[1].performClick(nil)
        precondition(actions.last == .chooseWidgetPhoto(widgets[1].photo))
        try capture(shelf, to: output.appendingPathComponent("photo-widgets-home-en.png"))

        buttons.first { $0.accessibilityLabel() == "Edit Widgets" }!.performClick(nil)
        precondition(window.makeFirstResponder(tiles[1]))
        let key = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
                                   windowNumber: window.windowNumber, context: nil, characters: "\u{F702}",
                                   charactersIgnoringModifiers: "\u{F702}", isARepeat: false, keyCode: 123)!
        tiles[1].keyDown(with: key)
        precondition(actions.last == .setWidgets([widgets[1], widgets[0], widgets[2], widgets[3]]))
        shelf.layoutSubtreeIfNeeded()
        let remove = buttons.first {
            $0.superview === tiles[1].superview && $0.bounds.width == 24 && $0.frame.intersects(tiles[1].frame)
        }!
        remove.performClick(nil)
        precondition(actions.last == .setWidgets([widgets[0], widgets[2], widgets[3]]))
        try capture(shelf, to: output.appendingPathComponent("photo-widgets-edit-en.png"))

        state.showsPhotoWidgets = false
        shelf.update(state: state, page: .dashboard, feedback: nil, animated: false)
        precondition(tiles[1].window == nil && state.widgets == widgets)
        UserDefaults.standard.set(DCLanguage.korean.rawValue, forKey: DCLanguage.defaultsKey)
        precondition(ShelfCatalogItem.photo.title == "사진" && DCText("사진 변경") == "사진 변경")
        print("PASS Labs gating, repeatable catalog, Home thumbnail and placeholder, VoiceOver, change, keyboard reorder, remove, KO/EN")
    }

    private static func writeFixture(to url: URL, orientation: Int, colors: [NSColor]) throws {
        let image = CGContext(data: nil, width: 1920, height: 1080, bitsPerComponent: 8, bytesPerRow: 0,
                              space: CGColorSpace(name: CGColorSpace.sRGB)!,
                              bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        image.setFillColor(colors[0].cgColor)
        image.fill(CGRect(x: 0, y: 0, width: 1920, height: 1080))
        image.setFillColor(colors[1].cgColor)
        image.fillEllipse(in: CGRect(x: 480, y: 120, width: 960, height: 840))
        image.setFillColor(colors[2].cgColor)
        image.fill(CGRect(x: 790, y: 318, width: 340, height: 444))
        let destination = CGImageDestinationCreateWithURL(url as CFURL, UTType.jpeg.identifier as CFString, 1, nil)!
        CGImageDestinationAddImage(destination, image.makeImage()!, [
            kCGImagePropertyOrientation: orientation,
            kCGImagePropertyGPSDictionary: [kCGImagePropertyGPSLatitude: 1, kCGImagePropertyGPSLatitudeRef: "N"]
        ] as CFDictionary)
        precondition(CGImageDestinationFinalize(destination))
    }

    private static func hasThumbnail(_ tile: NSView) -> Bool {
        descendants(tile).contains { $0.layer?.contentsGravity == .resizeAspectFill && $0.layer?.contents != nil }
    }

    private static func descendants(_ view: NSView) -> [NSView] {
        [view] + view.subviews.flatMap(descendants)
    }

    private static func capture(_ view: NotchShelfView, to url: URL) throws {
        view.layoutSubtreeIfNeeded()
        view.displayIfNeeded()
        let size = view.bodySize
        let bounds = NSRect(x: view.bounds.midX - size.width / 2, y: view.bounds.maxY - size.height,
                            width: size.width, height: size.height)
        let image = view.bitmapImageRepForCachingDisplay(in: bounds)!
        view.cacheDisplay(in: bounds, to: image)
        try image.representation(using: .png, properties: [:])!.write(to: url)
    }
}
