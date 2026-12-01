import AppKit
import ApplicationServices
import IOKit.hid

@MainActor
private final class TouchEventProbe {
    private struct Tap {
        let time: TimeInterval
        let point: CGPoint
        var signatures: Set<String> = []
    }

    private final class TapContext {
        unowned let probe: TouchEventProbe
        let name: String
        init(_ probe: TouchEventProbe, _ name: String) { self.probe = probe; self.name = name }
    }

    private let log: FileHandle
    private let path: String
    private let limit: Int?
    private let region: CGRect
    private let cocoaTop: CGFloat
    private let started = ProcessInfo.processInfo.systemUptime
    private var taps: [Tap] = []
    private var events: [String: Int] = [:]
    private var unlocatedDirectBegins = 0
    private var monitors: [Any] = []
    private var quartzTaps: [(port: CFMachPort, source: CFRunLoopSource, context: TapContext)] = []
    private var digitizer: IOHIDManager?
    private var windowOwners: [Int: Int] = [:]
    private var stopSignals: [DispatchSourceSignal] = []
    private var stopping = false
    private let mouseTypes: Set<UInt> = [1, 2, 3, 4, 5, 6, 7, 25, 26, 27]
    private let eventNames: [UInt: String] = [
        1: "leftDown", 2: "leftUp", 3: "rightDown", 4: "rightUp", 5: "mouseMoved", 6: "leftDragged",
        7: "rightDragged", 8: "mouseEntered", 9: "mouseExited", 10: "keyDown", 11: "keyUp", 12: "flagsChanged",
        13: "appKitDefined", 14: "systemDefined", 15: "applicationDefined", 18: "periodic",
        19: "beginGesture", 20: "endGesture", 22: "scrollWheel", 23: "tabletPoint", 24: "tabletProximity",
        25: "otherDown", 26: "otherUp", 27: "otherDragged", 29: "gesture", 30: "magnify", 31: "swipe",
        32: "rotate", 33: "smartMagnify", 34: "pressure", 37: "directTouch"
    ]

    init(path: String, limit: Int?, region: CGRect, cocoaTop: CGFloat) throws {
        let descriptor = open(path, O_WRONLY | O_CREAT | O_EXCL | O_CLOEXEC, 0o600)
        guard descriptor >= 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
        self.log = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
        self.path = path
        self.limit = limit
        self.region = region
        self.cocoaTop = cocoaTop
    }

    func run(seconds: Int) {
        let app = NSApplication.shared
        app.setActivationPolicy(.prohibited)
        let access = CGPreflightListenEventAccess()
        let ax = AXIsProcessTrusted()
        status("Permissions: Accessibility=\(ax), ListenEvent/Input Monitoring=\(access). No screen capture permission used.")
        status("Quartz tap area=\(region). A tap count is an observed primary-down or direct-touch begin, not proof of a physical tap.")
        status("AppKit global watches copies routed to other apps; keyboard delivery requires Accessibility. AppKit local watches this probe's deliveries.")
        if let global = NSEvent.addGlobalMonitorForEvents(matching: .any, handler: { [weak self] event in
            MainActor.assumeIsolated { self?.observe(event, source: "appkit.global") }
        }) {
            monitors.append(global)
            status("appkit.global: installed (.any; delivery depends on the OS)")
        } else {
            status("appkit.global: unavailable")
        }
        if let local = NSEvent.addLocalMonitorForEvents(matching: .any, handler: { [weak self] event in
            MainActor.assumeIsolated { self?.observe(event, source: "appkit.local") }
            return event
        }) {
            monitors.append(local)
            status("appkit.local: installed (.any; this probe has no window)")
        } else {
            status("appkit.local: unavailable")
        }
        installQuartzTap(.cghidEventTap, name: "quartz.hid")
        installQuartzTap(.cgSessionEventTap, name: "quartz.session")
        installDigitizer()
        snapshotIsland(reason: "start")
        status("Listening for up to \(seconds) seconds. Log: \(path). Stop with Ctrl-C.")

        for code in [SIGINT, SIGTERM] {
            signal(code, SIG_IGN)
            let source = DispatchSource.makeSignalSource(signal: code, queue: .main)
            source.setEventHandler { [weak self] in self?.finish("signal") }
            source.resume()
            stopSignals.append(source)
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + .seconds(seconds)) { [weak self] in self?.finish("time limit") }
        app.run()
    }

    private func installQuartzTap(_ location: CGEventTapLocation, name: String) {
        let context = TapContext(self, name)
        guard let port = CGEvent.tapCreate(tap: location, place: .headInsertEventTap, options: .listenOnly,
                                           eventsOfInterest: CGEventMask.max, callback: { _, type, event, opaque in
            if let opaque {
                let context = Unmanaged<TapContext>.fromOpaque(opaque).takeUnretainedValue()
                MainActor.assumeIsolated { context.probe.observe(event, type: type, source: context.name) }
            }
            return Unmanaged.passUnretained(event)
        }, userInfo: Unmanaged.passUnretained(context).toOpaque()),
              let source = CFMachPortCreateRunLoopSource(nil, port, 0) else {
            status("\(name): unavailable. ListenEvent/Input Monitoring controls restricted events; the HID location can also be restricted to root.")
            return
        }
        quartzTaps.append((port, source, context))
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: port, enable: true)
        status("\(name): installed (listen-only, all event-type bits; OS may filter)")
    }

    private func installDigitizer() {
        let manager = IOHIDManagerCreate(kCFAllocatorDefault, IOOptionBits(kIOHIDOptionsTypeNone))
        IOHIDManagerSetDeviceMatching(manager, [
            kIOHIDPrimaryUsagePageKey: 13, kIOHIDPrimaryUsageKey: 4, kIOHIDBuiltInKey: true
        ] as CFDictionary)
        IOHIDManagerRegisterInputValueCallback(manager, { opaque, result, _, value in
            guard let opaque, result == kIOReturnSuccess else { return }
            let probe = Unmanaged<TouchEventProbe>.fromOpaque(opaque).takeUnretainedValue()
            MainActor.assumeIsolated { probe.observeDigitizer(value) }
        }, Unmanaged.passUnretained(self).toOpaque())
        let result = IOHIDManagerOpen(manager, IOOptionBits(kIOHIDOptionsTypeNone))
        guard result == kIOReturnSuccess else {
            status("iohid.digitizer: open failed (IOReturn \(result)); device or input access may restrict delivery")
            return
        }
        digitizer = manager
        IOHIDManagerScheduleWithRunLoop(manager, CFRunLoopGetMain(), CFRunLoopMode.commonModes.rawValue)
        let count = IOHIDManagerCopyDevices(manager).map(CFSetGetCount) ?? 0
        status("iohid.digitizer: nonexclusive input values for built-in Touch Screen (13/4), matched=\(count). Coordinates are device units.")
    }

    private func observeDigitizer(_ value: IOHIDValue) {
        let source = "iohid.digitizer"
        let element = IOHIDValueGetElement(value)
        let page = IOHIDElementGetUsagePage(element)
        let usage = IOHIDElementGetUsage(element)
        events[source, default: 0] += 1
        let length = IOHIDValueGetLength(value)
        // The built-in touchscreen can expose an opaque collection value rather than coordinate elements.
        let scalar = length <= MemoryLayout<CFIndex>.size && !(page == 13 && usage == 4)
            ? IOHIDValueGetIntegerValue(value) : nil
        let phase = page == 13 && usage == 0x42
            ? scalar.map { $0 != 0 ? "tipDown" : "tipUp" } ?? "n/a" : "n/a"
        let position = page == 1 && (usage == 0x30 || usage == 0x31)
            ? "device-\(usage == 0x30 ? "x" : "y")=\(scalar.map(String.init) ?? "n/a")" : "location=n/a"
        write("\(source) device=direct-screen type=usage/\(page)/\(usage) subtype=n/a phase=\(phase) " +
              "\(position) value=\(scalar.map(String.init) ?? "opaque") valueBytes=\(length) element=\(IOHIDElementGetCookie(element)) " +
              "hidTicks=\(IOHIDValueGetTimeStamp(value)) window=n/a ownerPID=n/a")
        if phase == "tipDown" { snapshotUnlocatedTouch(source) }
    }

    private func observe(_ event: CGEvent, type: CGEventType, source: String) {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            write("\(source) disabled type=\(type.rawValue); re-enabling the listen-only tap")
            if let tap = quartzTaps.first(where: { $0.context.name == source }) {
                CGEvent.tapEnable(tap: tap.port, enable: true)
            }
            return
        }
        let kind = UInt(type.rawValue)
        let mouse = mouseTypes.contains(kind)
        let subtype = mouse ? Int(event.getIntegerValueField(.mouseEventSubtype)) : nil
        let window = mouse ? Int(event.getIntegerValueField(.mouseEventWindowUnderMousePointerThatCanHandleThisEvent)) : 0
        let target = Int(event.getIntegerValueField(.eventTargetUnixProcessID))
        let sender = Int(event.getIntegerValueField(.eventSourceUnixProcessID))
        record(source, kind: kind, subtype: subtype, point: event.location,
               window: window, owner: owner(of: window) ?? (target > 0 ? target : nil),
               details: "eventNS=\(event.timestamp) targetPID=\(shown(target)) senderPID=\(shown(sender))" + touchSubtypeHint(kind, subtype),
               beginsTap: type == .leftMouseDown, accompaniesTap: type == .leftMouseUp)
    }

    private func observe(_ event: NSEvent, source: String) {
        let kind = event.type.rawValue
        let mouse = mouseTypes.contains(kind)
        let subtype = mouse || (13...15).contains(kind) ? Int(event.subtype.rawValue) : nil
        let window = event.window
        let number = event.windowNumber
        let cgEvent = event.cgEvent
        var position = cgEvent?.location
        if mouse, window != nil || position == nil {
            let raw = event.locationInWindow
            position = quartz(window?.convertPoint(toScreen: raw) ?? raw)
        }
        var details = "eventUptime=\(String(format: "%.6f", event.timestamp))"
        var directBegin = false
        var directEnd = false
        if event.type == .gesture || event.type == .directTouch {
            for touch in event.touches(matching: .any, in: nil) {
                let direct = touch.type == .direct
                details += " touch[device=\(direct ? "direct-screen" : "indirect") phase=\(touch.phase.rawValue) normalized=\(touch.normalizedPosition)]"
                if direct {
                    let root = touch.location(in: nil)
                    details += " rootTouch=\(root)"
                    if let window { position = quartz(window.convertPoint(toScreen: root)) }
                    directBegin = directBegin || touch.phase.contains(.began)
                    directEnd = directEnd || touch.phase.contains(.ended) || touch.phase.contains(.cancelled)
                }
            }
        }
        if event.type == .tabletProximity || (mouse && subtype == Int(NSEvent.EventSubtype.tabletProximity.rawValue)) {
            details += " pointingDeviceType=\(event.pointingDeviceType.rawValue)"
        }
        if directBegin && position == nil { snapshotUnlocatedTouch(source) }
        if mouse { details += touchSubtypeHint(kind, subtype) }
        record(source, kind: kind, subtype: subtype, point: position, window: number,
               owner: source == "appkit.local" || window != nil ? Int(getpid()) : owner(of: number), details: details,
               beginsTap: event.type == .leftMouseDown || directBegin,
               accompaniesTap: event.type == .leftMouseUp || directEnd)
    }

    private func touchSubtypeHint(_ kind: UInt, _ subtype: Int?) -> String {
        guard mouseTypes.contains(kind), subtype == Int(NSEvent.EventSubtype.touch.rawValue) else { return "" }
        let phase = switch kind {
        case 1, 3, 25: "down"
        case 2, 4, 26: "up"
        case 6, 7, 27: "drag"
        default: "n/a"
        }
        return " deviceHint=mouse-touch-subtype phase=\(phase)"
    }

    private func snapshotUnlocatedTouch(_ source: String) {
        unlocatedDirectBegins += 1
        let count = unlocatedDirectBegins
        DispatchQueue.main.async { [weak self] in
            self?.snapshotIsland(reason: "unlocated direct begin \(count) from \(source)")
        }
    }

    private func record(_ source: String, kind: UInt, subtype: Int?, point: CGPoint?, window: Int, owner: Int?,
                        details: String, beginsTap: Bool, accompaniesTap: Bool) {
        events[source, default: 0] += 1
        let type = "\(eventNames[kind] ?? "other")(\(kind))"
        let sub = subtype.map(String.init) ?? "n/a"
        write("\(source) type=\(type) subtype=\(sub) quartz=\(point.map { String(describing: $0) } ?? "n/a") " +
              "window=\(shown(window)) ownerPID=\(owner.map(String.init) ?? "n/a") \(details)")

        guard let point, region.contains(point), beginsTap || accompaniesTap else { return }
        let now = ProcessInfo.processInfo.systemUptime
        let signature = "\(source) \(type)/\(sub)"
        if let last = taps.indices.last,
           now - taps[last].time < (beginsTap ? 0.12 : 0.65),
           hypot(point.x - taps[last].point.x, point.y - taps[last].point.y) < 25 {
            taps[last].signatures.insert(signature)
            return
        }
        guard beginsTap, !stopping else { return }
        taps.append(Tap(time: now, point: point, signatures: [signature]))
        let number = taps.count
        DispatchQueue.main.async { [weak self] in self?.snapshotIsland(reason: "tap \(number)") }
        if number == limit {
            stopping = true
            DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(400)) { [weak self] in self?.finish("tap limit") }
        }
    }

    private func snapshotIsland(reason: String) {
        guard AXIsProcessTrusted() else { write("AX \(reason): unavailable (Accessibility missing)"); return }
        for agent in NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.MenuBarAgent") {
            let root = AXUIElementCreateApplication(agent.processIdentifier)
            AXUIElementSetMessagingTimeout(root, 0.1)
            for window in attribute(root, kAXWindowsAttribute) as? [AXUIElement] ?? [] {
                for item in attribute(window, kAXChildrenAttribute) as? [AXUIElement] ?? [] {
                    guard attribute(item, kAXRoleAttribute) as? String == kAXMenuBarItemRole else { continue }
                    var point = CGPoint.zero
                    var size = CGSize.zero
                    guard geometry(item, kAXPositionAttribute, .cgPoint, &point),
                          geometry(item, kAXSizeAttribute, .cgSize, &size) else { continue }
                    let bounds = CGRect(origin: point, size: size)
                    guard abs(bounds.midX - region.midX) < 35, bounds.intersects(region) else { continue }
                    let title = attribute(item, kAXTitleAttribute) as? String ?? ""
                    let description = attribute(item, kAXDescriptionAttribute) as? String ?? ""
                    write("AX \(reason): role=AXMenuBarItem ownerPID=\(agent.processIdentifier) frame=\(bounds) " +
                          "title=\(String(title.prefix(240)).debugDescription) description=\(String(description.prefix(240)).debugDescription)")
                    return
                }
            }
        }
        write("AX \(reason): centered MenuBarAgent item unavailable")
    }

    private func attribute(_ element: AXUIElement, _ name: String) -> CFTypeRef? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, name as CFString, &value) == .success else { return nil }
        return value
    }

    private func geometry(_ element: AXUIElement, _ name: String, _ type: AXValueType, _ output: UnsafeMutableRawPointer) -> Bool {
        guard let value = attribute(element, name), CFGetTypeID(value) == AXValueGetTypeID() else { return false }
        return AXValueGetValue(value as! AXValue, type, output)
    }

    private func owner(of window: Int) -> Int? {
        guard window > 0, let id = CGWindowID(exactly: window) else { return nil }
        if let owner = windowOwners[window] { return owner > 0 ? owner : nil }
        let info = CGWindowListCopyWindowInfo(.optionIncludingWindow, id) as? [[String: Any]]
        let owner = info?.first?[kCGWindowOwnerPID as String] as? Int
        windowOwners[window] = owner ?? 0
        return owner
    }

    private func quartz(_ point: CGPoint) -> CGPoint { CGPoint(x: point.x, y: cocoaTop - point.y) }
    private func shown(_ value: Int) -> String { value > 0 ? String(value) : "n/a" }
    private func write(_ message: String) {
        let time = Date().timeIntervalSince1970
        let elapsed = ProcessInfo.processInfo.systemUptime - started
        log.write(Data((String(format: "%.6f +%.3fs ", time, elapsed) + message + "\n").utf8))
    }
    private func status(_ message: String) { print(message); fflush(stdout); write(message) }

    private func finish(_ reason: String) {
        for monitor in monitors { NSEvent.removeMonitor(monitor) }
        for tap in quartzTaps {
            CGEvent.tapEnable(tap: tap.port, enable: false)
            CFRunLoopRemoveSource(CFRunLoopGetMain(), tap.source, .commonModes)
            CFMachPortInvalidate(tap.port)
        }
        if let digitizer {
            IOHIDManagerUnscheduleFromRunLoop(digitizer, CFRunLoopGetMain(), CFRunLoopMode.commonModes.rawValue)
            IOHIDManagerClose(digitizer, IOOptionBits(kIOHIDOptionsTypeNone))
        }
        status("Summary (\(reason)): \(taps.count) near-island tap candidates, Quartz screen coordinates")
        status("Event deliveries: " + ["appkit.global", "appkit.local", "quartz.hid", "quartz.session", "iohid.digitizer"]
            .map { "\($0)=\(events[$0, default: 0])" }.joined(separator: ", "))
        status("Direct-begin deliveries without screen coordinates: \(unlocatedDirectBegins). These do not increment --taps.")
        if taps.count > 6 { status("Showing last 6 tap candidates. Earlier events and AX snapshots are in the log.") }
        for index in taps.indices.suffix(6) {
            let tap = taps[index]
            status("Tap \(index + 1) at \(tap.point): " + tap.signatures.sorted().joined(separator: ", "))
        }
        status("Log: \(path)")
        log.closeFile()
        exit(EXIT_SUCCESS)
    }
}

@main
@MainActor
private enum TouchEventProbeCLI {
    static func main() {
        var seconds = 300
        var taps: Int?
        var path: String?
        let arguments = Array(CommandLine.arguments.dropFirst())
        if arguments == ["--help"] { usage(status: EXIT_SUCCESS) }
        guard arguments.count.isMultiple(of: 2) else { usage(status: 2) }
        for index in stride(from: 0, to: arguments.count, by: 2) {
            let value = arguments[index + 1]
            switch arguments[index] {
            case "--seconds":
                guard let parsed = Int(value), (1...86_400).contains(parsed) else { usage(status: 2) }
                seconds = parsed
            case "--taps":
                guard let parsed = Int(value), parsed > 0 else { usage(status: 2) }
                taps = parsed
            case "--log": path = value
            default: usage(status: 2)
            }
        }
        guard let path else { usage(status: 2) }
        guard let primary = NSScreen.screens.first,
              let screen = NSScreen.screens.first(where: { screen in
                  guard let id = displayID(screen) else { return false }
                  return CGDisplayIsBuiltin(id) != 0
              }), let id = displayID(screen) else {
            fail("Built-in display unavailable.")
        }
        let bounds = CGDisplayBounds(id)
        let region = CGRect(x: bounds.midX - 145, y: bounds.minY, width: 290, height: 90)
        do {
            let probe = try TouchEventProbe(path: path, limit: taps, region: region, cocoaTop: primary.frame.maxY)
            probe.run(seconds: seconds)
        } catch {
            fail("Could not create fresh log \(path): \(error.localizedDescription)")
        }
    }

    private static func displayID(_ screen: NSScreen) -> CGDirectDisplayID? {
        (screen.deviceDescription[.init("NSScreenNumber")] as? NSNumber)?.uint32Value
    }
    private static func usage(status: Int32) -> Never {
        print("Usage: touch-probe --log NEW_PATH [--seconds N] [--taps K]")
        print("Default duration 300 seconds. Stops after K near-island tap candidates if requested.")
        exit(status)
    }
    private static func fail(_ message: String) -> Never {
        FileHandle.standardError.write(Data((message + "\n").utf8))
        exit(EXIT_FAILURE)
    }
}
