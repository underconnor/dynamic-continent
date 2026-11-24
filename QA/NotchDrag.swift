import AppKit
import ApplicationServices
import CoreGraphics
import Foundation

private let fixturePrefix = "dynamic-continent-notch-qa."
private let dropFixtures = Set(["01-anchor.txt", "02-payload.png"])
private let approvedFixtures = Set(["sample.txt", "pixel.png"])
private let allowedFiles = dropFixtures.union(approvedFixtures)

private enum NotchQAError: Error {
    case arguments, display, notch, accessibility, eventPosting, source, target, mouse
    case finderForeground, finderFixtureWindow, finderSelection, finderRow
}

@MainActor
private struct Display {
    let screen: NSScreen
    let bounds: CGRect

    static func builtIn() throws -> Display {
        let key = NSDeviceDescriptionKey("NSScreenNumber")
        let displays = NSScreen.screens.compactMap { screen -> Display? in
            guard let id = (screen.deviceDescription[key] as? NSNumber)?.uint32Value,
                  CGDisplayIsBuiltin(id) != 0 else { return nil }
            return Display(screen: screen, bounds: CGDisplayBounds(id))
        }
        guard displays.count == 1, let display = displays.first else { throw NotchQAError.display }
        return display
    }

    var notch: CGRect? {
        guard let left = screen.auxiliaryTopLeftArea, let right = screen.auxiliaryTopRightArea,
              right.minX > left.maxX, screen.safeAreaInsets.top > 0 else { return nil }
        return CGRect(
            x: bounds.minX + left.maxX - screen.frame.minX, y: bounds.minY,
            width: right.minX - left.maxX, height: screen.safeAreaInsets.top
        )
    }

    var probePoint: CGPoint {
        CGPoint(x: bounds.minX + bounds.width * 0.79, y: bounds.minY + bounds.height * 0.56)
    }

    func point(at depth: String) throws -> CGPoint {
        guard let notch else { throw NotchQAError.notch }
        switch depth {
        case "notch":
            return CGPoint(x: notch.midX, y: notch.midY)
        case "below":
            return CGPoint(x: notch.midX, y: notch.maxY + 50)
        case "probe":
            return probePoint
        default:
            guard let offset = Double(depth), (0...115).contains(offset) else {
                throw NotchQAError.arguments
            }
            return CGPoint(x: notch.midX, y: notch.minY + offset)
        }
    }
}

private func attribute(_ element: AXUIElement, _ name: String) -> CFTypeRef? {
    var value: CFTypeRef?
    return AXUIElementCopyAttributeValue(element, name as CFString, &value) == .success ? value : nil
}

private func strings(_ element: AXUIElement) -> [String] {
    [kAXTitleAttribute, kAXDescriptionAttribute, kAXValueAttribute].compactMap {
        attribute(element, $0) as? String
    }
}

private func elements(_ value: CFTypeRef?) -> [AXUIElement] {
    value as? [AXUIElement] ?? []
}

private func descendants(_ element: AXUIElement, depth: Int = 0) -> [AXUIElement] {
    guard depth < 14 else { return [] }
    return [element] + elements(attribute(element, kAXChildrenAttribute)).flatMap {
        descendants($0, depth: depth + 1)
    }
}

private func frame(_ element: AXUIElement) -> CGRect? {
    guard let position = attribute(element, kAXPositionAttribute), CFGetTypeID(position) == AXValueGetTypeID(),
          let size = attribute(element, kAXSizeAttribute), CFGetTypeID(size) == AXValueGetTypeID() else { return nil }
    var point = CGPoint.zero
    var dimensions = CGSize.zero
    guard AXValueGetValue(unsafeBitCast(position, to: AXValue.self), .cgPoint, &point),
          AXValueGetValue(unsafeBitCast(size, to: AXValue.self), .cgSize, &dimensions) else { return nil }
    return CGRect(origin: point, size: dimensions)
}

private func validatedFolder(_ path: String) throws -> URL {
    let folder = URL(fileURLWithPath: path, isDirectory: true).resolvingSymlinksInPath()
    guard folder.lastPathComponent.hasPrefix(fixturePrefix), folder.isFileURL else { throw NotchQAError.source }
    let contents = try FileManager.default.contentsOfDirectory(
        at: folder, includingPropertiesForKeys: [.isRegularFileKey, .isSymbolicLinkKey]
    )
    let visibleFiles = contents.filter { !$0.lastPathComponent.hasPrefix(".") }
    let names = Set(visibleFiles.map(\.lastPathComponent))
    guard names == dropFixtures || names == approvedFixtures else { throw NotchQAError.source }
    for file in visibleFiles {
        let values = try file.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])
        guard values.isRegularFile == true, values.isSymbolicLink == false else { throw NotchQAError.source }
    }
    return folder
}

@MainActor
private func finderSource(folder: URL, selection: [String]) throws -> CGPoint {
    guard !selection.isEmpty, Set(selection).count == selection.count,
          Set(selection).isSubset(of: allowedFiles),
          let finder = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.finder").first else {
        throw NotchQAError.source
    }
    guard NSWorkspace.shared.frontmostApplication?.processIdentifier == finder.processIdentifier else {
        throw NotchQAError.finderForeground
    }
    let application = AXUIElementCreateApplication(finder.processIdentifier)
    let windows = elements(attribute(application, kAXWindowsAttribute))
    let matches = windows.filter { (attribute($0, kAXTitleAttribute) as? String) == folder.lastPathComponent }
    let activeMatches = matches.count == 1 ? matches : matches.filter {
        attribute($0, kAXMainAttribute) as? Bool == true
    }
    guard activeMatches.count == 1, let window = activeMatches.first, let windowFrame = frame(window) else {
        throw NotchQAError.finderFixtureWindow
    }
    let startName = selection[0]
    let windowNodes = descendants(window)
    let tables = windowNodes.filter {
        [kAXOutlineRole, kAXTableRole].contains(attribute($0, kAXRoleAttribute) as? String ?? "")
    }
    let selectionMatches = tables.compactMap { table -> [AXUIElement]? in
        let rows = elements(attribute(table, kAXSelectedRowsAttribute))
        let selectedNames = Set(rows.flatMap { descendants($0).flatMap(strings) }.filter(allowedFiles.contains))
        return rows.count == selection.count && selectedNames == Set(selection) ? rows : nil
    }
    guard selectionMatches.count == 1, let selectedRows = selectionMatches.first else {
        throw NotchQAError.finderSelection
    }
    let matchingLines = selectedRows.flatMap { descendants($0) }.filter {
        [kAXTextFieldRole, kAXStaticTextRole, kAXCellRole].contains(attribute($0, kAXRoleAttribute) as? String ?? "")
            && strings($0).contains(startName)
    }
    let items = matchingLines.compactMap(frame).filter { !$0.isEmpty && windowFrame.contains($0) }
    guard let item = items.min(by: { $0.width < $1.width }) else { throw NotchQAError.finderRow }
    return CGPoint(x: item.minX + min(item.width / 2, 24), y: item.midY)
}

private func postMouse(_ type: CGEventType, _ point: CGPoint, option: Bool) throws {
    guard sessionUnlocked() else { throw NotchQAError.eventPosting }
    guard let event = CGEvent(mouseEventSource: nil, mouseType: type, mouseCursorPosition: point, mouseButton: .left) else {
        throw NotchQAError.mouse
    }
    event.flags = option ? .maskAlternate : []
    event.setIntegerValueField(.mouseEventClickState, value: 1)
    event.post(tap: .cghidEventTap)
}

private func sessionUnlocked() -> Bool {
    let session = CGSessionCopyCurrentDictionary() as? [String: Any]
    return session?["CGSSessionScreenIsLocked"] as? Bool != true
}

private func finderOwnsFixturePoint(_ point: CGPoint, folder: URL, pid: pid_t) -> Bool {
    var hit: AXUIElement?
    var hitPID: pid_t = 0
    guard AXUIElementCopyElementAtPosition(AXUIElementCreateSystemWide(), Float(point.x), Float(point.y), &hit) == .success,
          let hit, AXUIElementGetPid(hit, &hitPID) == .success, hitPID == pid,
          let owner = attribute(hit, kAXWindowAttribute), CFGetTypeID(owner) == AXUIElementGetTypeID() else { return false }
    return attribute(unsafeDowncast(owner, to: AXUIElement.self), kAXTitleAttribute) as? String == folder.lastPathComponent
}

@MainActor
private func clickFixture(folder: URL, file: String) throws {
    guard AXIsProcessTrusted(), CGPreflightPostEventAccess(),
          !CGEventSource.buttonState(.combinedSessionState, button: .left),
          let finder = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.finder").first else {
        throw NotchQAError.accessibility
    }
    let point = try finderSource(folder: folder, selection: [file])
    guard finderOwnsFixturePoint(point, folder: folder, pid: finder.processIdentifier) else {
        throw NotchQAError.finderFixtureWindow
    }
    try postMouse(.mouseMoved, point, option: false)
    try postMouse(.leftMouseDown, point, option: false)
    Thread.sleep(forTimeInterval: 0.05)
    try postMouse(.leftMouseUp, point, option: false)
    print("qa_finder_fixture_clicked=true")
}

private func postOption(pressed: Bool) {
    guard sessionUnlocked() else { return }
    guard let event = CGEvent(keyboardEventSource: nil, virtualKey: 58, keyDown: pressed) else { return }
    event.type = .flagsChanged
    event.flags = pressed ? .maskAlternate : []
    event.post(tap: .cghidEventTap)
}

private func isVerifiedSurface(at point: CGPoint, owner: pid_t) -> Bool {
    // The menu's transparent compositor surface and drag feedback can cover
    // the screen in CGWindowList without receiving the actual pointer.
    var element: AXUIElement?
    guard AXUIElementCopyElementAtPosition(AXUIElementCreateSystemWide(), Float(point.x), Float(point.y), &element)
            == .success, let element else { return false }
    var hitPID: pid_t = 0
    guard AXUIElementGetPid(element, &hitPID) == .success, hitPID == owner else { return false }
    return ownsVisibleSurface(at: point, owner: owner)
}

private func ownsVisibleSurface(at point: CGPoint, owner: pid_t) -> Bool {
    let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
        as? [[String: Any]] ?? []
    return windows.contains { window in
        guard window[kCGWindowOwnerPID as String] as? pid_t == owner,
              let data = window[kCGWindowBounds as String] as? [String: Any],
              let bounds = CGRect(dictionaryRepresentation: data as CFDictionary) else { return false }
        return bounds.contains(point)
    }
}

@MainActor
private func targetPID(_ description: String) throws -> pid_t {
    if description.hasPrefix("probe:"),
       let pid = pid_t(description.dropFirst(6)),
       let process = NSRunningApplication(processIdentifier: pid),
       let executable = process.executableURL?.resolvingSymlinksInPath(),
       executable == URL(fileURLWithPath: CommandLine.arguments[0]).resolvingSymlinksInPath() {
        return pid
    }
    let url = URL(fileURLWithPath: description).resolvingSymlinksInPath()
    guard let id = Bundle(url: url)?.bundleIdentifier,
          id.hasPrefix("kr.flyjung.DynamicContinent.QA.Notch") else { throw NotchQAError.target }
    let apps = NSRunningApplication.runningApplications(withBundleIdentifier: id)
    guard apps.count == 1, let app = apps.first,
          app.bundleURL?.resolvingSymlinksInPath() == url else { throw NotchQAError.target }
    return app.processIdentifier
}

private struct DragReceipt {
    let file: URL
    let offset: Int
    let itemCount: Int

    init(path: String, itemCount: Int) throws {
        let file = URL(fileURLWithPath: path).resolvingSymlinksInPath()
        guard file.lastPathComponent == "drag-acceptance.log",
              file.deletingLastPathComponent().lastPathComponent.hasPrefix("dynamic-continent-notch.") else {
            throw NotchQAError.target
        }
        self.file = file
        offset = try Data(contentsOf: file).count
        self.itemCount = itemCount
    }

    @MainActor
    func verified(at point: CGPoint, owner: pid_t) -> Bool {
        guard let pointer = CGEvent(source: nil)?.location,
              abs(pointer.x - point.x) < 1, abs(pointer.y - point.y) < 1,
              NSWorkspace.shared.frontmostApplication?.bundleIdentifier == "com.apple.finder",
              CGEventSource.buttonState(.combinedSessionState, button: .left),
              ownsVisibleSurface(at: point, owner: owner),
              let data = try? Data(contentsOf: file), data.count > offset else { return false }
        let record = String(decoding: data.dropFirst(offset), as: UTF8.self).split(separator: "\n")
            .last { $0.hasPrefix("QA_DROP_PROOF ") }
        guard let record else { return false }
        var fields: [String: String] = [:]
        for token in record.split(separator: " ").dropFirst() {
            let parts = token.split(separator: "=", maxSplits: 1)
            if parts.count == 2 { fields[String(parts[0])] = String(parts[1]) }
        }
        // An exit or other subsequent AppKit callback invalidates this proof.
        guard fields["event"] == "updated", fields["pid"] == String(owner), fields["copy"] == "true",
              fields["itemCount"] == String(itemCount), let sequence = fields["seq"], !sequence.isEmpty,
              let x = fields["x"].flatMap(Double.init), let y = fields["y"].flatMap(Double.init),
              let timestamp = fields["time"].flatMap(Double.init),
              abs(x - point.x) < 1, abs(y - point.y) < 1,
              (0..<0.3).contains(Date().timeIntervalSince1970 - timestamp) else { return false }
        print("drop_destination_verified_by_live_appkit_copy=true sequence=\(sequence)")
        return true
    }
}

private func cancelDrag(at source: CGPoint, option: Bool) {
    guard sessionUnlocked() else { return }
    let eventSource = CGEventSource(stateID: .hidSystemState)
    for down in [true, false] {
        if let event = CGEvent(keyboardEventSource: eventSource, virtualKey: 53, keyDown: down) {
            var character: UniChar = 27
            event.keyboardSetUnicodeString(stringLength: 1, unicodeString: &character)
            event.flags = option ? .maskAlternate : []
            event.post(tap: .cghidEventTap)
            if down { Thread.sleep(forTimeInterval: 0.025) }
        }
    }
    Thread.sleep(forTimeInterval: 0.10)
    try? postMouse(.leftMouseDragged, source, option: option)
    try? postMouse(.leftMouseUp, source, option: option)
}

@MainActor
private func cancelFixtureDrag(folder: URL, file: String) throws {
    guard AXIsProcessTrusted(), CGPreflightPostEventAccess(),
          !CGEventSource.buttonState(.combinedSessionState, button: .left),
          let finder = NSWorkspace.shared.frontmostApplication, finder.bundleIdentifier == "com.apple.finder" else {
        throw NotchQAError.eventPosting
    }
    let start = try finderSource(folder: folder, selection: [file])
    let end = CGPoint(x: start.x + 150, y: max(start.y + 145, 410))
    guard [start, end].allSatisfy({ finderOwnsFixturePoint($0, folder: folder, pid: finder.processIdentifier) }) else {
        throw NotchQAError.finderFixtureWindow
    }
    try postMouse(.mouseMoved, start, option: false)
    Thread.sleep(forTimeInterval: 0.10)
    try postMouse(.leftMouseDown, start, option: false)
    defer { cancelDrag(at: start, option: false) }
    Thread.sleep(forTimeInterval: 0.12)
    for step in 1...26 {
        let progress = CGFloat(step) / 26
        let point = CGPoint(x: start.x + progress * (end.x - start.x), y: start.y + progress * (end.y - start.y))
        try postMouse(.leftMouseDragged, point, option: false)
        Thread.sleep(forTimeInterval: 0.016)
    }
    Thread.sleep(forTimeInterval: 0.20)
    let dragLayer = Int(CGWindowLevelForKey(.draggingWindow))
    let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
        as? [[String: Any]] ?? []
    let finderPreviewCount = windows.filter {
        $0[kCGWindowOwnerPID as String] as? pid_t == finder.processIdentifier
            && $0[kCGWindowLayer as String] as? Int == dragLayer
    }.count
    print("qa_far_finder_drag x=\(end.x) y=\(end.y) finder_drag_layer_windows=\(finderPreviewCount) cancel=escape")
}

@MainActor
private func drag(from start: CGPoint, to end: CGPoint, target: pid_t, option: Bool,
                  hold: TimeInterval, receipt: DragReceipt?) throws {
    guard CGPreflightPostEventAccess(),
          !CGEventSource.buttonState(.combinedSessionState, button: .left),
          !CGEventSource.flagsState(.combinedSessionState).contains(.maskAlternate) else { throw NotchQAError.eventPosting }
    if option { postOption(pressed: true) }
    defer { if option { postOption(pressed: false) } }
    try postMouse(.mouseMoved, start, option: option)
    Thread.sleep(forTimeInterval: 0.12)
    try postMouse(.leftMouseDown, start, option: option)
    var released = false
    defer { if !released { cancelDrag(at: start, option: option) } }
    Thread.sleep(forTimeInterval: 0.14)
    let threshold = CGPoint(x: start.x + 10, y: start.y - 3)
    try postMouse(.leftMouseDragged, threshold, option: option)
    Thread.sleep(forTimeInterval: 0.12)
    for step in 1...48 {
        let progress = CGFloat(step) / 48
        let current = CGPoint(x: threshold.x + progress * (end.x - threshold.x),
                          y: threshold.y + progress * (end.y - threshold.y))
        try postMouse(.leftMouseDragged, current, option: option)
        Thread.sleep(forTimeInterval: 0.013)
    }
    print("finder_drag_point x=\(end.x) y=\(end.y) option=\(option)")
    fflush(stdout)
    Thread.sleep(forTimeInterval: hold)
    guard isVerifiedSurface(at: end, owner: target) || receipt?.verified(at: end, owner: target) == true else {
        print("drop_aborted_unverified_surface=true")
        throw NotchQAError.target
    }
    try postMouse(.leftMouseUp, end, option: option)
    released = true
    if option { Thread.sleep(forTimeInterval: 0.35) }
    print("drop_released_on_verified_qa_surface=true")
}

@MainActor
private final class ProbeView: NSView {
    var folder: URL?
    private let message = NSTextField(labelWithString: "Synthetic Finder drag control")

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.backgroundColor = NSColor.windowBackgroundColor.cgColor
        message.frame = NSRect(x: 18, y: 70, width: 244, height: 30)
        addSubview(message)
        registerForDraggedTypes([.fileURL])
    }

    required init?(coder: NSCoder) { nil }

    override func draggingEntered(_ sender: any NSDraggingInfo) -> NSDragOperation {
        sender.draggingPasteboard.canReadObject(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) ? .copy : []
    }

    override func performDragOperation(_ sender: any NSDraggingInfo) -> Bool {
        guard let folder,
              let urls = sender.draggingPasteboard.readObjects(
                forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]
              ) as? [URL],
              !urls.isEmpty,
              urls.allSatisfy({
                  $0.deletingLastPathComponent().resolvingSymlinksInPath() == folder
                      && allowedFiles.contains($0.lastPathComponent)
              }) else { return false }
        let names = urls.map(\.lastPathComponent).sorted().joined(separator: ",")
        message.stringValue = "Received \(urls.count) synthetic file(s)"
        print("finder_probe_files=\(urls.count) names=\(names)")
        fflush(stdout)
        return true
    }
}

@MainActor
private func runProbe(folder: URL) throws {
    let display = try Display.builtIn()
    let center = display.probePoint
    let screen = display.screen.frame
    let window = NSWindow(
        contentRect: NSRect(x: center.x - 135, y: screen.maxY - center.y + display.bounds.minY - 85, width: 270, height: 170),
        styleMask: [.titled, .closable], backing: .buffered, defer: false
    )
    let view = ProbeView(frame: NSRect(x: 0, y: 0, width: 270, height: 170))
    view.folder = folder
    window.contentView = view
    window.title = "Notch QA Finder drag control"
    window.level = .popUpMenu
    window.hidesOnDeactivate = false
    let app = NSApplication.shared
    app.setActivationPolicy(.regular)
    window.makeKeyAndOrderFront(nil)
    window.orderFrontRegardless()
    app.activate()
    print("finder_probe_ready=true pid=\(ProcessInfo.processInfo.processIdentifier)")
    fflush(stdout)
    withExtendedLifetime(window) { app.run() }
}

@MainActor
private func inspectHost(path: String, cancel: Bool) throws {
    let appURL = URL(fileURLWithPath: path).resolvingSymlinksInPath()
    guard let bundle = Bundle(url: appURL), let id = bundle.bundleIdentifier,
          id == "kr.flyjung.DynamicContinent" || id.hasPrefix("kr.flyjung.DynamicContinent.QA.Notch"),
          let process = NSRunningApplication.runningApplications(withBundleIdentifier: id).first,
          NSRunningApplication.runningApplications(withBundleIdentifier: id).count == 1,
          process.bundleURL?.resolvingSymlinksInPath() == appURL else { throw NotchQAError.target }
    let root = AXUIElementCreateApplication(process.processIdentifier)
    let windows = elements(attribute(root, kAXWindowsAttribute))
    let airDrop = windows.filter { attribute($0, kAXTitleAttribute) as? String == "AirDrop" }
    let standard = windows.filter { window in
        attribute(window, kAXSubroleAttribute) as? String == kAXStandardWindowSubrole
            && !airDrop.contains(where: { CFEqual($0, window) })
    }
    print("host_standard_windows=\(standard.count) system_airdrop_windows=\(airDrop.count)")
    if cancel {
        guard sessionUnlocked(), airDrop.count == 1, let target = airDrop.first else { throw NotchQAError.target }
        let buttons = descendants(target).filter {
            attribute($0, kAXRoleAttribute) as? String == kAXButtonRole
                && strings($0).contains(where: { ["Cancel", "취소"].contains($0) })
        }
        guard buttons.count == 1, let button = buttons.first,
              AXUIElementPerformAction(button, kAXPressAction as CFString) == .success else {
            throw NotchQAError.target
        }
        print("system_airdrop_cancelled=true")
    }
}

@main
private enum NotchQA {
    @MainActor
    static func main() {
        do {
            let arguments = Array(CommandLine.arguments.dropFirst())
            guard let operation = arguments.first else { throw NotchQAError.arguments }
            switch operation {
            case "display":
                let display = try Display.builtIn()
                let screen = display.screen
                print("built_in_frame=\(screen.frame) display_bounds=\(display.bounds) scale=\(screen.backingScaleFactor)")
                print("top_safe_area=\(screen.safeAreaInsets.top) notch=\(String(describing: display.notch))")
                print("accessibility=\(AXIsProcessTrusted()) event_post=\(CGPreflightPostEventAccess()) screen_capture=\(CGPreflightScreenCaptureAccess())")
            case "probe":
                guard arguments.count == 2 else { throw NotchQAError.arguments }
                try runProbe(folder: validatedFolder(arguments[1]))
            case "click-fixture":
                guard arguments.count == 3 else { throw NotchQAError.arguments }
                try clickFixture(folder: validatedFolder(arguments[1]), file: arguments[2])
            case "far-cancel":
                guard arguments.count == 3,
                      NSRunningApplication.runningApplications(withBundleIdentifier: "kr.flyjung.DynamicContinent").isEmpty
                else { throw NotchQAError.arguments }
                try cancelFixtureDrag(folder: validatedFolder(arguments[1]), file: arguments[2])
            case "drag":
                guard arguments.count >= 6, AXIsProcessTrusted(),
                      let hold = Double(arguments[4]), (0.15...3).contains(hold) else { throw NotchQAError.arguments }
                let folder = try validatedFolder(arguments[1])
                let display = try Display.builtIn()
                var input = Array(arguments.dropFirst(5))
                var proof: String?
                if let index = input.firstIndex(of: "--proof") {
                    guard input.indices.contains(index + 1),
                          Bundle(path: arguments[3])?.bundleIdentifier == "kr.flyjung.DynamicContinent.QA.NotchDiag" else {
                        throw NotchQAError.arguments
                    }
                    proof = input.remove(at: index + 1)
                    input.remove(at: index)
                }
                let selection = input.filter { $0 != "--option" }
                let source = try finderSource(folder: folder, selection: selection)
                let receipt = try proof.map { try DragReceipt(path: $0, itemCount: selection.count) }
                let destination = try display.point(at: arguments[2])
                let target = try targetPID(arguments[3])
                if arguments[2] == "probe", !isVerifiedSurface(at: destination, owner: target) {
                    throw NotchQAError.target
                }
                try drag(from: source, to: destination, target: target,
                         option: arguments.contains("--option"), hold: hold, receipt: receipt)
            case "hover":
                guard arguments.count == 2, CGPreflightPostEventAccess(),
                      !CGEventSource.buttonState(.combinedSessionState, button: .left) else { throw NotchQAError.arguments }
                let display = try Display.builtIn()
                let point = arguments[1] == "away"
                    ? CGPoint(x: display.bounds.midX, y: display.bounds.midY)
                    : try display.point(at: arguments[1])
                guard CGWarpMouseCursorPosition(point) == .success else { throw NotchQAError.mouse }
                try postMouse(.mouseMoved, point, option: false)
            case "observe", "cancel":
                guard arguments.count == 2, AXIsProcessTrusted() else { throw NotchQAError.accessibility }
                try inspectHost(path: arguments[1], cancel: operation == "cancel")
            default:
                throw NotchQAError.arguments
            }
        } catch {
            fputs("Notch QA: \(error)\n", stderr)
            fputs("Usage: display | probe FIXTURE_FOLDER | click-fixture|far-cancel FIXTURE_FOLDER FILE | drag FIXTURE_FOLDER notch|below|probe|DEPTH APP|probe:PID HOLD_SECONDS FILE... [--option] [--proof RECEIPT] | hover notch|below|away|DEPTH | observe APP | cancel APP\n", stderr)
            exit(2)
        }
    }
}
