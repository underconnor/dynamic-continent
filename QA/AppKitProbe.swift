import AppKit
import ApplicationServices
import CryptoKit
import Foundation

private let productID = "kr.flyjung.DynamicContinent"
private let manifestName = "fixture-manifest.json"
private let fixtureFormat = "dynamic-continent-qa-v1"

private enum ProbeError: Error {
    case usage
    case invalidFixtures
    case invalidApp
    case ambiguousApp
    case invalidServiceDeclaration
    case pasteboardWriteFailed
    case serviceInvocationFailed
    case accessibilityUnavailable
    case airDropWindowMissingOrAmbiguous
    case cancelButtonMissingOrAmbiguous
    case cancelFailed
}

private struct FixtureManifest: Decodable {
    var format: String
    var sha256: [String: String]
}

private func fixtureURLs(at path: String) throws -> [URL] {
    let root = URL(fileURLWithPath: path, isDirectory: true).resolvingSymlinksInPath()
    guard root.lastPathComponent.hasPrefix("dynamic-continent-qa.") else {
        throw ProbeError.invalidFixtures
    }
    let manifestURL = root.appendingPathComponent(manifestName)
    guard manifestURL.resolvingSymlinksInPath() == manifestURL else { throw ProbeError.invalidFixtures }
    let manifest = try JSONDecoder().decode(FixtureManifest.self, from: Data(contentsOf: manifestURL))
    let names = ["intake/sample.txt", "intake/pixel.png"]
    guard manifest.format == fixtureFormat else { throw ProbeError.invalidFixtures }

    return try names.map { name in
        let url = root.appendingPathComponent(name)
        let values = try url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])
        guard let expected = manifest.sha256[name], values.isRegularFile == true, values.isSymbolicLink == false,
              url.resolvingSymlinksInPath() == url else {
            throw ProbeError.invalidFixtures
        }
        let actual = SHA256.hash(data: try Data(contentsOf: url)).map { String(format: "%02x", $0) }.joined()
        guard actual == expected else { throw ProbeError.invalidFixtures }
        return url
    }
}

private func checkEnvironment(_ files: [URL]) {
    let airDrop = NSSharingService(named: .sendViaAirDrop)
    print("accessibility_trusted=\(AXIsProcessTrusted())")
    print("screen_capture_authorized=\(CGPreflightScreenCaptureAccess())")
    print("product_running=\(!NSRunningApplication.runningApplications(withBundleIdentifier: productID).isEmpty)")
    print("airdrop_service_exists=\(airDrop != nil)")
    print("airdrop_can_perform_for_two_fixtures=\(airDrop?.canPerform(withItems: files) == true)")
}

private func matchingRunningApp(at appPath: String) throws -> (Bundle, NSRunningApplication) {
    let appURL = URL(fileURLWithPath: appPath, isDirectory: true).resolvingSymlinksInPath()
    guard let app = Bundle(url: appURL), let bundleID = app.bundleIdentifier,
          bundleID == productID || bundleID.hasPrefix(productID + ".QA.") else {
        throw ProbeError.invalidApp
    }
    let running = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID)
    guard running.count == 1, let instance = running.first,
          instance.bundleURL?.resolvingSymlinksInPath().path == appURL.path else {
        throw ProbeError.ambiguousApp
    }
    return (app, instance)
}

// Service delivery from a private pasteboard is independent of Finder menu exposure.
private func invokeService(appPath: String, files: [URL]) throws {
    let (app, _) = try matchingRunningApp(at: appPath)
    guard let bundleID = app.bundleIdentifier else { throw ProbeError.invalidApp }
    let registrations = Set(NSWorkspace.shared.urlsForApplications(withBundleIdentifier: bundleID)
        .map { $0.resolvingSymlinksInPath().path })
    guard registrations == Set([app.bundleURL.resolvingSymlinksInPath().path]) else {
        throw ProbeError.ambiguousApp
    }
    guard let services = app.object(forInfoDictionaryKey: "NSServices") as? [[String: Any]],
          services.count == 1,
          let service = services.first,
          let menu = service["NSMenuItem"] as? [String: String],
          let name = menu["default"], !name.isEmpty else {
        throw ProbeError.invalidServiceDeclaration
    }
    let board = NSPasteboard.withUniqueName()
    defer { board.releaseGlobally() }
    guard board.writeObjects(files.map { $0 as NSURL }) else { throw ProbeError.pasteboardWriteFailed }
    guard NSPerformService(name, board) else { throw ProbeError.serviceInvocationFailed }
    print("services_request_returned_success=true")
}

private func attribute(_ element: AXUIElement, _ name: String) -> CFTypeRef? {
    var value: CFTypeRef?
    return AXUIElementCopyAttributeValue(element, name as CFString, &value) == .success ? value : nil
}

private func cancelButtons(in element: AXUIElement, remainingDepth: Int) -> [AXUIElement] {
    guard remainingDepth > 0 else { return [] }
    let labels = ["Cancel", "취소"]
    if attribute(element, kAXRoleAttribute) as? String == kAXButtonRole,
       [kAXTitleAttribute, kAXDescriptionAttribute].contains(where: {
           guard let value = attribute(element, $0) as? String else { return false }
           return labels.contains(value)
       }) {
        return [element]
    }
    let children = attribute(element, kAXChildrenAttribute) as? [AXUIElement] ?? []
    return children.flatMap { cancelButtons(in: $0, remainingDepth: remainingDepth - 1) }
}

private func cancelAirDrop(appPath: String) throws {
    guard AXIsProcessTrusted() else { throw ProbeError.accessibilityUnavailable }
    let (_, instance) = try matchingRunningApp(at: appPath)
    let target = AXUIElementCreateApplication(instance.processIdentifier)
    let windows = attribute(target, kAXWindowsAttribute) as? [AXUIElement] ?? []
    let airDropWindows = windows.filter { attribute($0, kAXTitleAttribute) as? String == "AirDrop" }
    guard airDropWindows.count == 1, let airDrop = airDropWindows.first else {
        throw ProbeError.airDropWindowMissingOrAmbiguous
    }
    let buttons = cancelButtons(in: airDrop, remainingDepth: 8)
    guard buttons.count == 1, let cancel = buttons.first else { throw ProbeError.cancelButtonMissingOrAmbiguous }
    guard AXUIElementPerformAction(cancel, kAXPressAction as CFString) == .success else {
        throw ProbeError.cancelFailed
    }
    print("airdrop_window_unique=true cancel_pressed=true")
}

@MainActor
private final class AirDropProbe: NSObject, NSApplicationDelegate, NSSharingServiceDelegate {
    private let files: [URL]
    private var service: NSSharingService?
    private var window: NSWindow?

    init(files: [URL]) {
        self.files = files
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 370, height: 110),
            styleMask: [.titled], backing: .buffered, defer: false
        )
        window.title = "Dynamic Continent QA AirDrop Probe"
        let label = NSTextField(labelWithString: "Cancel the AirDrop window without selecting a recipient.")
        label.frame = NSRect(x: 12, y: 41, width: 346, height: 28)
        window.contentView?.addSubview(label)
        window.center()
        window.makeKeyAndOrderFront(nil)
        self.window = window
        NSApp.activate()

        DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(300)) { self.presentService() }
        DispatchQueue.main.asyncAfter(deadline: .now() + .seconds(45)) {
            print("airdrop_callback_timeout=true")
            exit(3)
        }
    }

    private func presentService() {
        guard let service = NSSharingService(named: .sendViaAirDrop),
              service.canPerform(withItems: files) else {
            print("airdrop_can_perform=false")
            exit(2)
        }
        self.service = service
        service.delegate = self
        print("airdrop_perform_requested=true")
        service.perform(withItems: files)
    }

    func sharingService(_ sharingService: NSSharingService, willShareItems items: [Any]) {
        print("airdrop_will_share_count=\(items.count)")
    }

    func sharingService(_ sharingService: NSSharingService, didShareItems items: [Any]) {
        print("unexpected_airdrop_completion_count=\(items.count)")
        exit(4)
    }

    func sharingService(_ sharingService: NSSharingService, didFailToShareItems items: [Any], error: any Error) {
        let failure = error as NSError
        print("airdrop_failure_callback domain=\(failure.domain) code=\(failure.code) item_count=\(items.count)")
        exit(0)
    }
}

@main
private enum Probe {
    @MainActor
    static func main() {
        setbuf(stdout, nil)
        do {
            switch Array(CommandLine.arguments.dropFirst()) {
            case let arguments where arguments.count == 2 && arguments[0] == "preflight":
                checkEnvironment(try fixtureURLs(at: arguments[1]))
            case let arguments where arguments.count == 2 && arguments[0] == "airdrop":
                let delegate = AirDropProbe(files: try fixtureURLs(at: arguments[1]))
                let app = NSApplication.shared
                app.setActivationPolicy(.regular)
                app.delegate = delegate
                withExtendedLifetime(delegate) { app.run() }
            case let arguments where arguments.count == 3 && arguments[0] == "service":
                try invokeService(appPath: arguments[1], files: fixtureURLs(at: arguments[2]))
            case let arguments where arguments.count == 2 && arguments[0] == "cancel-airdrop":
                try cancelAirDrop(appPath: arguments[1])
            default:
                throw ProbeError.usage
            }
        } catch {
            if let error = error as? ProbeError {
                fputs("QA probe: \(error)\n", stderr)
            } else {
                let error = error as NSError
                fputs("QA probe: \(error.domain) (\(error.code))\n", stderr)
            }
            exit(2)
        }
    }
}
