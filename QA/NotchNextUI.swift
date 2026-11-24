import AppKit
import ApplicationServices
import CoreGraphics
import Darwin
import ScreenCaptureKit

@main
@MainActor
private enum NotchNextUI {
    private static let personalID = "kr.flyjung.DynamicContinent"
    private static let testID = personalID + ".QA.NotchMotion"
    private static let backID = personalID + ".QA.NotchBackdrop"
    private static let settingsTitle = "Dynamic Continent 설정"
    private static let focusFixtureTitle = "Notch QA focus fixture"
    private static let panes: Set<String> = ["일반", "노치 선반", "통합", "파일", "모양", "도구", "AI 사용량", "연결",
                                                    "General", "Appearance", "Tools", "AI Usage", "Connections", "Files"]
    private static let v4Labels: Set<String> = [
        "선반 보기", "보관함", "파일 선택", "파일 선택…", "모든 도구", "즐겨찾기", "빠른 메모 열기",
        "AI 사용량 상세 보기", "AI 사용량 보기", "AI 사용량 설정…", "AI 사용량 서비스",
        "전체", "Codex", "Claude", "Antigravity", "Codex 사용량 선반에 표시", "Claude 사용량 선반에 표시",
        "Antigravity 사용량 선반에 표시", "Claude 사용량 연결 및 조회", "Antigravity 사용량 연결 및 조회",
        "Claude 사용량 새로 고침", "Antigravity 사용량 새로 고침", "새로 고침", "연결 해제", "연결 및 조회",
        "크기", "색상 모드", "강조 색상", "촘촘하게", "여유롭게", "시스템 설정", "라이트", "다크", "파랑", "청록",
        "보라", "주황", "아일랜드 블랙", "선반을 여는 위치", "선반 열기 방식", "수동으로 열기", "아일랜드", "아일랜드와 바로 아래",
        "Open shelf", "Manually", "Island", "Island and below",
        "선반을 열 때 햅틱 피드백", "선반 및 파일 드래그 햅틱", "햅틱 테스트", "Haptics for shelf and file drags", "Test Haptics",
        "앞으로 이동", "뒤로 이동", "즐겨찾기에서 제거",
        "기본 즐겨찾기 복원", "도구 추가", "도구 선택", "프롬프터 즐겨찾기 옵션", "체크리스트 즐겨찾기 옵션",
        "빠른 메모 즐겨찾기 옵션", "단위 변환 즐겨찾기 옵션", "작성", "유틸리티", "일정 및 앱",
        "거울", "화면 색상 추출", "단위 변환", "단위 변환 열기", "변환할 값", "측정 종류", "원래 단위",
        "결과 단위", "결과 복사", "미터", "킬로미터", "길이", "질량", "온도", "캘린더", "미리 알림", "단축어",
        "시계", "음악", "파일 보관함", "노치에서 파일 받기", "종료", "보관함 (0)",
        "언어", "Language", "시스템 언어", "System Language", "한국어", "English", "Dynamic Continent Settings",
        "Settings", "Settings…", "Open Shelf", "Show AI Allowances", "Quit", "All Tools", "Quick Note", "Checklist",
        "Shelf Navigation", "도구 목록", "Tool List", "Open Quick Note", "Open Prompter", "Open Checklist", "Open Unit Converter",
        "AI Usage Details", "AirDrop and File Tray", "Accept file drops at the notch", "AirDrop 및 보관함", "Island Black",
        "Drop Finder files on the notch’s AirDrop target. Hold Option (⌥) while dropping to add them to the file tray.",
        "Finder 파일을 노치의 AirDrop 표시 위에 놓으세요. Option(⌥) 키를 누른 채 놓으면 보관함에 담습니다."
    ]
    private static let fixturePercents: Set<Int> = [27, 34, 41, 52, 68, 73, 89]
    private static let controls: Set<String> = [
        "선반 열기", "설정", "설정…", "Codex 사용량", "파일 보관함", "도구",
        "빠른 메모", "빠른 메모 열기", "메모 닫기", "프롬프터", "체크리스트", "보관함 열기",
        "Codex 사용량 새로 고침", "Codex 사용량 표시", "닫기", "파일 목록", settingsTitle,
        "읽기 시작", "대본 편집", "프롬프터 닫기", "일시 정지", "재생", "처음으로",
        "프롬프터 열기", "체크리스트 열기", "거울 열기", "복사한 파일 담기",
        "캘린더 열기", "미리 알림 열기", "시계 열기", "단축어 열기", "음악 열기"
    ]
    private static let readingFixture = [
        "01 안녕하세요. 프롬프터 동작을 확인합니다.",
        "02 오늘의 주제는 발표 리허설입니다.",
        "03 첫 번째 순서는 간단한 자기소개입니다.",
        "04 다음으로 발표 자료를 살펴봅니다.",
        "05 첫 화면에는 주제와 순서가 있습니다.",
        "06 두 번째 화면에는 작업 예시가 있습니다.",
        "07 중요한 내용은 천천히 읽습니다.",
        "08 문장이 바뀔 때 잠시 호흡합니다.",
        "09 시선을 화면 상단으로 돌립니다.",
        "10 이후에 질문을 받습니다.",
        "11 마지막 화면을 함께 확인합니다.",
        "12 발표를 마치겠습니다. 감사합니다."
    ].joined(separator: "\n")

    private enum Failure: Error { case arguments, identity, accessibility, match, action, focus, capture }

    private static func match(_ path: String, id: String) throws -> NSRunningApplication {
        let url = URL(fileURLWithPath: path).resolvingSymlinksInPath()
        let candidates = NSRunningApplication.runningApplications(withBundleIdentifier: id)
        guard Bundle(url: url)?.bundleIdentifier == id, candidates.count == 1,
              let app = candidates.first, app.bundleURL?.resolvingSymlinksInPath() == url else {
            throw Failure.identity
        }
        return app
    }

    private static func attr(_ item: AXUIElement, _ name: String) -> CFTypeRef? {
        var result: CFTypeRef?
        return AXUIElementCopyAttributeValue(item, name as CFString, &result) == .success ? result : nil
    }

    private static func element(_ value: CFTypeRef?) -> AXUIElement? {
        guard let value, CFGetTypeID(value) == AXUIElementGetTypeID() else { return nil }
        return unsafeDowncast(value, to: AXUIElement.self)
    }

    private static func nodes(_ root: AXUIElement, depth: Int = 0) -> [AXUIElement] {
        guard depth < 15 else { return [] }
        let children = attr(root, kAXChildrenAttribute) as? [AXUIElement] ?? []
        return [root] + children.flatMap { nodes($0, depth: depth + 1) }
    }

    private static func labels(_ item: AXUIElement) -> [String] {
        [kAXTitleAttribute, kAXDescriptionAttribute, "AXLabel", kAXValueAttribute].compactMap { attr(item, $0) as? String }
    }

    private static func pressable(_ item: AXUIElement) -> Bool {
        guard (attr(item, kAXEnabledAttribute) as? Bool) != false else { return false }
        var actions: CFArray?
        return AXUIElementCopyActionNames(item, &actions) == .success
            && (actions as? [String] ?? []).contains(kAXPressAction)
    }

    private static func press(_ target: AXUIElement) throws {
        let result = AXUIElementPerformAction(target, kAXPressAction as CFString)
        guard result == .success else { throw Failure.action }
    }

    private static func frame(_ target: AXUIElement) throws -> CGRect {
        guard let rawPoint = attr(target, kAXPositionAttribute),
              let rawSize = attr(target, kAXSizeAttribute),
              CFGetTypeID(rawPoint) == AXValueGetTypeID(), CFGetTypeID(rawSize) == AXValueGetTypeID() else {
            throw Failure.action
        }
        var point = CGPoint.zero
        var size = CGSize.zero
        guard AXValueGetValue(unsafeDowncast(rawPoint, to: AXValue.self), .cgPoint, &point),
              AXValueGetValue(unsafeDowncast(rawSize, to: AXValue.self), .cgSize, &size),
              size.width > 0, size.height > 0 else { throw Failure.action }
        return CGRect(origin: point, size: size)
    }

    private static func checkPointer(_ point: CGPoint, owner: pid_t) throws {
        var hit: AXUIElement?
        var pid: pid_t = 0
        guard CGPreflightPostEventAccess(),
              AXUIElementCopyElementAtPosition(AXUIElementCreateSystemWide(), Float(point.x), Float(point.y), &hit) == .success,
              let hit, AXUIElementGetPid(hit, &pid) == .success, pid == owner else { throw Failure.action }
    }

    private static func statusPoint(_ target: AXUIElement, owner: pid_t) {
        guard let bounds = try? frame(target) else {
            print("qa_status_rect=unavailable role=\(attr(target, kAXRoleAttribute) as? String ?? "<unknown>")")
            return
        }
        var hit: AXUIElement?
        var pid: pid_t = 0
        let result = AXUIElementCopyElementAtPosition(
            AXUIElementCreateSystemWide(), Float(bounds.midX), Float(bounds.midY), &hit
        )
        if let hit { AXUIElementGetPid(hit, &pid) }
        let knownOwner = pid == owner ? "qa_host" : pid == 0 ? "none"
            : NSRunningApplication(processIdentifier: pid)?.bundleIdentifier == "com.apple.controlcenter"
                ? "control_center" : "other"
        let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
            as? [[String: Any]] ?? []
        let matchingOwnerWindows = windows.filter { row in
            guard row[kCGWindowOwnerPID as String] as? pid_t == owner,
                  let dictionary = row[kCGWindowBounds as String] as? [String: CGFloat],
                  let x = dictionary["X"], let y = dictionary["Y"],
                  let width = dictionary["Width"], let height = dictionary["Height"] else { return false }
            return CGRect(x: x, y: y, width: width, height: height).contains(CGPoint(x: bounds.midX, y: bounds.midY))
        }
        print("qa_status_rect=\(bounds) ax_hit_owner=\(knownOwner) ax_hit_result=\(result.rawValue) qa_status_windows=\(matchingOwnerWindows.count)")
    }

    private static func finderFixtureOwner(_ path: String, besideHost hostPath: String, mustBeFront: Bool = true) -> pid_t? {
        let fixture = URL(fileURLWithPath: path).resolvingSymlinksInPath()
        let parent = URL(fileURLWithPath: hostPath).resolvingSymlinksInPath().deletingLastPathComponent()
        guard fixture.deletingLastPathComponent() == parent,
              fixture.lastPathComponent.hasPrefix("dynamic-continent-notch-qa."),
              FileManager.default.fileExists(atPath: fixture.appending(path: "01-anchor.txt").path),
              let finder = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.finder").first else {
            return nil
        }
        let isFront = NSWorkspace.shared.frontmostApplication?.processIdentifier == finder.processIdentifier
        guard isFront || !mustBeFront else { return nil }
        let root = AXUIElementCreateApplication(finder.processIdentifier)
        AXUIElementSetMessagingTimeout(root, 2)
        let window = element(attr(root, kAXFocusedWindowAttribute))
            ?? (mustBeFront ? nil : element(attr(root, kAXMainWindowAttribute)))
        guard let window, attr(window, kAXTitleAttribute) as? String == fixture.lastPathComponent else { return nil }
        return finder.processIdentifier
    }

    private static func click(_ target: AXUIElement, owner: pid_t) throws {
        let bounds = try frame(target)
        try click(CGPoint(x: bounds.midX, y: bounds.midY), owner: owner)
    }

    private static func click(_ center: CGPoint, owner: pid_t) throws {
        guard !CGEventSource.buttonState(.combinedSessionState, button: .left) else { throw Failure.action }
        try checkPointer(center, owner: owner)
        for type: CGEventType in [.leftMouseDown, .leftMouseUp] {
            guard let event = CGEvent(mouseEventSource: nil, mouseType: type, mouseCursorPosition: center,
                                      mouseButton: .left) else { throw Failure.action }
            event.setIntegerValueField(.mouseEventClickState, value: 1)
            event.post(tap: .cghidEventTap)
            if type == .leftMouseDown { Thread.sleep(forTimeInterval: 0.025) }
        }
    }

    private static func movePointer(to target: AXUIElement, owner: pid_t) throws {
        let bounds = try frame(target)
        let point = CGPoint(x: bounds.midX, y: bounds.midY)
        try checkPointer(point, owner: owner)
        guard let move = CGEvent(mouseEventSource: nil, mouseType: .mouseMoved,
                                 mouseCursorPosition: point, mouseButton: .left),
              CGWarpMouseCursorPosition(point) == .success else { throw Failure.action }
        move.post(tap: .cghidEventTap)
        Thread.sleep(forTimeInterval: 0.04)
    }

    private static func focusFixture(_ path: String) throws -> (NSRunningApplication, AXUIElement) {
        let fixture = try match(path, id: backID)
        let root = AXUIElementCreateApplication(fixture.processIdentifier)
        AXUIElementSetMessagingTimeout(root, 2)
        let windows = (attr(root, kAXWindowsAttribute) as? [AXUIElement] ?? []).filter {
            labels($0).contains(focusFixtureTitle)
        }
        guard windows.count == 1, let window = windows.first else { throw Failure.match }
        return (fixture, window)
    }

    private static func describeFocus(
        _ owner: pid_t, send key: CGKeyCode? = nil, backwards: Bool = false,
        targetProcess: Bool = false, guardedFinderFixture: Bool = false
    ) throws {
        func owned(_ candidate: AXUIElement?) -> AXUIElement? {
            guard let candidate else { return nil }
            var pid: pid_t = 0
            return AXUIElementGetPid(candidate, &pid) == .success && pid == owner ? candidate : nil
        }
        let global = owned(element(attr(AXUIElementCreateSystemWide(), kAXFocusedUIElementAttribute)))
        let frontmost = NSWorkspace.shared.frontmostApplication?.processIdentifier == owner
        let local = frontmost || guardedFinderFixture
            ? owned(element(attr(AXUIElementCreateApplication(owner), kAXFocusedUIElementAttribute))) : nil
        guard let focused = global ?? local else { throw Failure.focus }
        let selected = labels(focused).first(where: {
            controls.contains($0) || panes.contains($0) || v4Labels.contains($0)
        }) ?? "<unlabelled>"
        let origin = global != nil ? "global" : frontmost ? "active_app" : "qa_app_with_fixture_finder_front"
        print("qa_keyboard_focus=\(selected) role=\(attr(focused, kAXRoleAttribute) as? String ?? "<unknown>") source=\(origin)")
        if let key {
            guard CGPreflightPostEventAccess(), let source = CGEventSource(stateID: .hidSystemState) else {
                throw Failure.focus
            }
            for down in [true, false] {
                guard let event = CGEvent(keyboardEventSource: source, virtualKey: key, keyDown: down) else {
                    throw Failure.action
                }
                let characters: [CGKeyCode: UniChar] = [36: 13, 48: backwards ? 25 : 9, 49: 32, 53: 27,
                                                       123: 0xf702, 124: 0xf703, 125: 0xf701, 126: 0xf700]
                event.flags = backwards ? .maskShift : []
                if var character = characters[key] {
                    event.keyboardSetUnicodeString(stringLength: 1, unicodeString: &character)
                }
                if targetProcess { event.postToPid(owner) }
                else { event.post(tap: .cghidEventTap) }
                if down { Thread.sleep(forTimeInterval: 0.025) }
            }
        }
    }

    private static func escapeRace(owner: pid_t, finder: pid_t, leaveMS: UInt64, reenterMS: UInt64) throws {
        guard NSWorkspace.shared.frontmostApplication?.processIdentifier == owner,
              CGPreflightPostEventAccess(),
              !CGEventSource.buttonState(.combinedSessionState, button: .left),
              let source = CGEventSource(stateID: .hidSystemState),
              let screen = NSScreen.screens.first(where: {
                  guard let id = ($0.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value else {
                      return false
                  }
                  return CGDisplayIsBuiltin(id) != 0
              }), let id = (screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value,
              let left = screen.auxiliaryTopLeftArea, let right = screen.auxiliaryTopRightArea else {
            throw Failure.focus
        }
        try describeFocus(owner)
        let display = CGDisplayBounds(id)
        let x = (left.maxX + right.minX) / 2 - screen.frame.minX + display.minX
        let band = max(screen.safeAreaInsets.top, NSStatusBar.system.thickness)
        let trigger = CGPoint(x: x, y: display.minY + band + 9)
        let away = CGPoint(x: x, y: display.minY + 410)
        guard let current = CGEvent(source: nil)?.location, hypot(current.x - trigger.x, current.y - trigger.y) < 2,
              display.contains(away) else { throw Failure.action }
        var timebase = mach_timebase_info_data_t()
        guard mach_timebase_info(&timebase) == KERN_SUCCESS, timebase.numer > 0 else { throw Failure.action }
        func ticks(_ milliseconds: UInt64) -> UInt64 {
            milliseconds * 1_000_000 * UInt64(timebase.denom) / UInt64(timebase.numer)
        }
        func escape(_ down: Bool) throws -> CGEvent {
            guard let event = CGEvent(keyboardEventSource: source, virtualKey: 53, keyDown: down) else {
                throw Failure.action
            }
            var character: UniChar = 27
            event.flags = []
            event.keyboardSetUnicodeString(stringLength: 1, unicodeString: &character)
            return event
        }
        func move(_ to: CGPoint) throws {
            guard !CGEventSource.buttonState(.combinedSessionState, button: .left),
                  let event = CGEvent(mouseEventSource: source, mouseType: .mouseMoved, mouseCursorPosition: to, mouseButton: .left),
                  CGWarpMouseCursorPosition(to) == .success else { throw Failure.action }
            event.post(tap: .cghidEventTap)
        }
        var foreground = owner
        var samples = ["race_timebase=\(timebase.numer)/\(timebase.denom)", "race_mach_time,step,front"]
        func mark(_ step: String, at time: UInt64 = mach_absolute_time()) {
            samples.append("\(time),\(step),\(foreground == owner ? "qa_host" : "finder")")
        }
        func observe(until deadline: UInt64) throws {
            while true {
                guard let pid = NSWorkspace.shared.frontmostApplication?.processIdentifier, pid == owner || pid == finder else {
                    throw Failure.focus
                }
                if pid != foreground {
                    foreground = pid
                    mark("front_change")
                }
                let now = mach_absolute_time()
                if now >= deadline { return }
                let next = min(deadline, now + ticks(4))
                let seconds = Double(next - now) * Double(timebase.numer) / Double(timebase.denom) / 1_000_000_000
                // NSWorkspace updates foreground state on the run loop while the Mach clock schedules input.
                CFRunLoopRunInMode(.defaultMode, seconds, false)
                if mach_absolute_time() < next { mach_wait_until(next) }
            }
        }
        defer { for row in samples { print(row) } }
        let keyDown = try escape(true)
        let keyUp = try escape(false)
        var released = false
        defer { if !released { keyUp.post(tap: .cghidEventTap) } }
        func releaseEscape() {
            keyUp.post(tap: .cghidEventTap)
            released = true
            mark("escape_up")
        }
        let started = mach_absolute_time()
        keyDown.post(tap: .cghidEventTap)
        mark("escape_down", at: started)
        if leaveMS >= 25 {
            try observe(until: started + ticks(25))
            releaseEscape()
        }
        try observe(until: started + ticks(leaveMS))
        try move(away)
        mark("trigger_exit")
        if !released {
            try observe(until: started + ticks(25))
            releaseEscape()
        }
        try observe(until: started + ticks(reenterMS))
        try move(trigger)
        mark("trigger_reenter")
        try observe(until: started + ticks(750))
        mark("settled")
        guard foreground == finder else { throw Failure.focus }
    }

    private static func statusCommand(_ name: String, root: AXUIElement, owner: pid_t, physical: Bool) throws {
        guard ["선반 열기", "설정…", "AI 사용량 보기", "종료", "Open Shelf", "Settings…", "Show AI Allowances", "Quit"].contains(name),
              let statusBar = element(attr(root, "AXExtrasMenuBar")) else { throw Failure.match }
        let items = nodes(statusBar).filter { attr($0, kAXRoleAttribute) as? String == kAXMenuBarItemRole }
        guard items.count == 1, let statusItem = items.first else { throw Failure.match }
        func menuChoices() -> [AXUIElement] {
            nodes(statusItem).filter { labels($0).contains(name) && pressable($0) }
        }
        func positionedChoice(_ choices: [AXUIElement]) -> Bool {
            guard choices.count == 1, let choice = choices.first else { return false }
            return (try? frame(choice)) != nil
        }
        var choices = menuChoices()
        if choices.isEmpty || (physical && !positionedChoice(choices)) {
            if physical {
                statusPoint(statusItem, owner: owner)
                do {
                    try click(statusItem, owner: owner)
                    print("qa_status_item_input=mouse")
                } catch {
                    try press(statusItem)
                    print("qa_status_item_input=accessibility")
                }
            } else {
                let result = AXUIElementPerformAction(statusItem, kAXPressAction as CFString)
                if result != .success, menuChoices().isEmpty {
                    try click(statusItem, owner: owner)
                }
            }
            for _ in 0..<8 {
                Thread.sleep(forTimeInterval: 0.06)
                choices = menuChoices()
                if physical ? positionedChoice(choices) : !choices.isEmpty { break }
            }
        }
        guard choices.count == 1, let choice = choices.first else { throw Failure.match }
        if physical {
            statusPoint(choice, owner: owner)
            try click(choice, owner: owner)
            print("qa_status_command_input=mouse")
        } else {
            try press(choice)
            print("qa_status_command_input=accessibility")
        }
    }

    private static func png(_ image: CGImage, to path: String) throws {
        let url = URL(fileURLWithPath: path)
        guard url.pathExtension == "png", !FileManager.default.fileExists(atPath: url.path),
              let data = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]) else {
            throw Failure.capture
        }
        try data.write(to: url, options: .atomic)
        print("qa_capture_size=\(image.width)x\(image.height)")
    }

    private static func captureSettings(_ pid: pid_t, to path: String) throws {
        guard let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
                as? [[String: Any]] else { throw Failure.capture }
        let matches = windows.filter { window in
            guard window[kCGWindowOwnerPID as String] as? pid_t == pid,
                  window[kCGWindowLayer as String] as? Int == 0,
                  let bounds = window[kCGWindowBounds as String] as? [String: CGFloat],
                  (bounds["Width"] ?? 0) >= 640, (bounds["Height"] ?? 0) >= 460 else { return false }
            return true
        }
        guard matches.count == 1, let window = matches.first,
              let id = window[kCGWindowNumber as String] as? Int else { throw Failure.match }
        try captureWindow(id, to: path)
        print("qa_settings_window_captured=true")
    }

    private static func captureWindow(_ id: Int, to path: String) throws {
        guard CGPreflightScreenCaptureAccess(), URL(fileURLWithPath: path).pathExtension == "png",
              !FileManager.default.fileExists(atPath: path) else { throw Failure.capture }
        let child = Process()
        child.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
        child.arguments = ["-x", "-o", "-l", String(id), path]
        try child.run()
        child.waitUntilExit()
        guard child.terminationStatus == 0, FileManager.default.fileExists(atPath: path) else { throw Failure.capture }
    }

    private static func ownedMenus(_ root: AXUIElement, pid: pid_t) -> [(Int, AXUIElement)] {
        let rows = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
            as? [[String: Any]] ?? []
        let system = AXUIElementCreateSystemWide()
        let extras = element(attr(root, "AXExtrasMenuBar"))
        let fallback = ([root] + (extras.map { [$0] } ?? [])).flatMap { nodes($0) }.filter {
            attr($0, kAXRoleAttribute) as? String == kAXMenuRole && (try? frame($0)) != nil
        }
        return rows.compactMap { row in
            guard row[kCGWindowOwnerPID as String] as? pid_t == pid,
                  let id = row[kCGWindowNumber as String] as? Int,
                  let layer = row[kCGWindowLayer as String] as? Int, layer >= 20,
                  let bounds = row[kCGWindowBounds as String] as? [String: CGFloat],
                  let x = bounds["X"], let y = bounds["Y"], let w = bounds["Width"], let h = bounds["Height"],
                  w >= 85, h >= 40, w <= 450, h <= 740 else { return nil }
            let center = CGPoint(x: x + w / 2, y: y + h / 2)
            var hit: AXUIElement?
            AXUIElementCopyElementAtPosition(system, Float(center.x), Float(center.y), &hit)
            for _ in 0..<12 {
                guard let candidate = hit else { break }
                var owner: pid_t = 0
                guard AXUIElementGetPid(candidate, &owner) == .success, owner == pid else { break }
                if attr(candidate, kAXRoleAttribute) as? String == kAXMenuRole { return (id, candidate) }
                hit = element(attr(candidate, kAXParentAttribute))
            }
            guard let menu = fallback.first(where: { (try? frame($0).contains(center)) == true }) else { return nil }
            return (id, menu)
        }
    }

    private static func inspectV4(_ items: [AXUIElement]) {
        let allowed = controls.union(panes).union(v4Labels)
        for item in items {
            let role = attr(item, kAXRoleAttribute) as? String ?? "?"
            let names = labels(item)
            let bounds = try? frame(item)
            let position = bounds.map { " x=\(Int($0.midX)) y=\(Int($0.midY))" } ?? ""
            if role == kAXProgressIndicatorRole, let value = attr(item, kAXValueAttribute) as? NSNumber,
               fixturePercents.contains(value.intValue), let name = names.first(where: { $0.hasSuffix(" 남은 한도") }) {
                print("\(role) \(name) \(value.intValue)%\(position)")
            } else if let name = names.first(where: { allowed.contains($0) }) {
                var state = ""
                if let value = attr(item, kAXValueAttribute) as? NSNumber, (0...1).contains(value.intValue) {
                    state = " value=\(value.intValue)"
                } else if let value = attr(item, kAXValueAttribute) as? String, allowed.contains(value), value != name {
                    state = " value=\(value)"
                }
                print("\(role) \(name)\(state)\(position)")
            } else if names.contains("변환 결과 1") || names.contains("변환 결과 0.393700787") {
                print("\(role) \(names.first(where: { $0.hasPrefix("변환 결과 ") }) ?? "")\(position)")
            }
        }
    }

    private static func captureShelf(_ pid: pid_t, backdrop: pid_t, height: CGFloat, to path: String) async throws {
        guard CGPreflightScreenCaptureAccess(), (140...720).contains(height) else { throw Failure.capture }
        let content = try await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: false)
        let applications = content.applications.filter {
            ($0.processID == pid && $0.bundleIdentifier == testID)
                || ($0.processID == backdrop && $0.bundleIdentifier == backID)
        }
        guard applications.count == 2,
              let display = content.displays.first(where: { CGDisplayIsBuiltin($0.displayID) != 0 }),
              let screen = NSScreen.screens.first(where: {
                  let value = ($0.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value
                  return value == display.displayID
              }), let left = screen.auxiliaryTopLeftArea, let right = screen.auxiliaryTopRightArea else {
            throw Failure.capture
        }
        let width: CGFloat = 600
        let center = (left.maxX + right.minX) / 2 - screen.frame.minX
        let filter = SCContentFilter(display: display, including: applications, exceptingWindows: [])
        filter.includeMenuBar = false
        let config = SCStreamConfiguration()
        config.sourceRect = CGRect(x: center - width / 2, y: 0, width: width, height: height)
        config.width = Int(width * screen.backingScaleFactor)
        config.height = Int(height * screen.backingScaleFactor)
        config.showsCursor = false
        try png(try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config), to: path)
    }

    static func main() async {
        let args = Array(CommandLine.arguments.dropFirst())
        do {
            guard args.count >= 2, AXIsProcessTrusted() else { throw Failure.accessibility }
            guard NSRunningApplication.runningApplications(withBundleIdentifier: personalID).isEmpty else {
                throw Failure.identity
            }
            let app = try match(args[0], id: testID)
            let pid = app.processIdentifier
            let root = AXUIElementCreateApplication(pid)
            AXUIElementSetMessagingTimeout(root, 2)
            let windows = attr(root, kAXWindowsAttribute) as? [AXUIElement] ?? []
            let contents = windows.flatMap { nodes($0) }
            let settings = windows.filter { window in
                labels(window).contains(settingsTitle) || labels(window).contains("Dynamic Continent Settings")
                    || nodes(window).contains { item in labels(item).contains { ["설정 항목", "Settings categories"].contains($0) } }
            }
            switch (args[1], args.count) {
            case ("front", 2):
                switch NSWorkspace.shared.frontmostApplication?.bundleIdentifier {
                case "com.apple.finder": print("front=finder")
                case testID: print("front=qa_host")
                case backID: print("front=qa_fixture")
                default: print("front=other")
                }
            case ("fixture-activate", 3), ("fixture-toggle-fullscreen", 3), ("fixture-fullscreen-state", 3):
                let (fixture, window) = try focusFixture(args[2])
                if args[1] == "fixture-fullscreen-state" {
                    guard let fullscreen = attr(window, "AXFullScreen") as? NSNumber else { throw Failure.match }
                    print("qa_fixture_fullscreen=\(fullscreen.boolValue)")
                } else {
                    let front = NSWorkspace.shared.frontmostApplication?.bundleIdentifier
                    guard front == "com.apple.finder" || front == testID || front == backID else { throw Failure.focus }
                    let label = args[1] == "fixture-activate" ? "합성 전면 확인" : "합성 전체 화면 전환"
                    let controls = nodes(window).filter { labels($0).contains(label) }
                    guard controls.count == 1, let control = controls.first else { throw Failure.match }
                    if args[1] == "fixture-activate" {
                        let bounds = try frame(window)
                        let titleBar = CGPoint(x: bounds.midX, y: bounds.minY + 12)
                        do {
                            try click(titleBar, owner: fixture.processIdentifier)
                            print("qa_fixture_input=mouse")
                        } catch {
                            let raised = AXUIElementPerformAction(window, kAXRaiseAction as CFString)
                            let activated = fixture.activate()
                            guard raised == .success || activated else { throw Failure.action }
                            print("qa_fixture_input=ax_raise_and_app_activation")
                        }
                    } else {
                        try click(control, owner: fixture.processIdentifier)
                        print("qa_fixture_input=mouse")
                    }
                }
            case ("inspect", 2):
                print("qa_window_count=\(windows.count) qa_settings_count=\(settings.count)")
                let visible = Set(contents.flatMap(labels)).intersection(controls.union(panes))
                for label in visible.sorted() { print(label) }
                for item in contents where attr(item, kAXRoleAttribute) as? String == kAXProgressIndicatorRole {
                    if let name = labels(item).first(where: { ["주간 남은 한도", "5시간 남은 한도"].contains($0) }),
                       let value = attr(item, kAXValueAttribute) as? NSNumber, [59, 27].contains(value.intValue) {
                        print("\(name) \(value.intValue)%")
                    }
                }
            case ("v4-inspect", 2):
                print("qa_window_count=\(windows.count) qa_settings_count=\(settings.count)")
                inspectV4(contents)
            case ("v4-click", 3), ("v4-press", 3):
                guard controls.contains(args[2]) || panes.contains(args[2]) || v4Labels.contains(args[2]) else {
                    throw Failure.arguments
                }
                let allowedRoles: Set<String> = [kAXButtonRole, kAXMenuButtonRole, kAXPopUpButtonRole, kAXCheckBoxRole,
                                                 "AXSwitch", kAXRadioButtonRole, kAXTextFieldRole, kAXMenuItemRole]
                let candidates = contents.filter {
                    labels($0).contains(args[2]) && allowedRoles.contains(attr($0, kAXRoleAttribute) as? String ?? "")
                        && (try? frame($0)) != nil && (attr($0, kAXEnabledAttribute) as? Bool) != false
                }
                guard let control = candidates.first, let targetFrame = try? frame(control),
                      candidates.allSatisfy({ (try? frame($0)) == targetFrame }) else {
                    print("qa_control_candidates=\(candidates.count)")
                    throw Failure.match
                }
                if args[1] == "v4-press" { try press(control) }
                else {
                    try movePointer(to: control, owner: pid)
                    try click(control, owner: pid)
                }
            case ("v4-pick", 4):
                guard ["크기", "색상 모드", "강조 색상", "선반을 여는 위치", "선반 열기 방식", "Open shelf", "언어", "Language"].contains(args[2]),
                      v4Labels.contains(args[3]), settings.count == 1, let window = settings.first else {
                    throw Failure.match
                }
                let items = nodes(window)
                let titles = items.filter {
                    labels($0).contains(args[2]) && attr($0, kAXRoleAttribute) as? String == kAXStaticTextRole
                }
                guard titles.count == 1, let title = titles.first else { throw Failure.match }
                let row = try frame(title).midY
                let controls = items.filter {
                    attr($0, kAXRoleAttribute) as? String == kAXPopUpButtonRole
                        && (try? abs(frame($0).midY - row) <= 4) == true
                }
                guard controls.count == 1, let control = controls.first else { throw Failure.match }
                let result = AXUIElementPerformAction(control, kAXPressAction as CFString)
                try await Task.sleep(for: .milliseconds(180))
                let menus = nodes(control).filter { attr($0, kAXRoleAttribute) as? String == kAXMenuRole }
                    + ownedMenus(root, pid: pid).map(\.1)
                let liveWindows = attr(root, kAXWindowsAttribute) as? [AXUIElement] ?? []
                let choices = (menus + liveWindows).flatMap { nodes($0) }.filter {
                    labels($0).contains(args[3]) && attr($0, kAXRoleAttribute) as? String == kAXMenuItemRole
                        && (try? frame($0)) != nil
                }
                guard let choice = choices.first, let targetFrame = try? frame(choice),
                      choices.allSatisfy({ (try? frame($0)) == targetFrame }) else {
                    print("qa_picker_open=\(result.rawValue) qa_picker_menu_candidates=\(menus.count)")
                    throw Failure.match
                }
                try press(choice)
            case ("v4-option", 3):
                guard v4Labels.contains(args[2]) || controls.contains(args[2]) else { throw Failure.arguments }
                let visibleChoices = (contents + ownedMenus(root, pid: pid).flatMap { nodes($0.1) }).filter {
                    labels($0).contains(args[2]) && attr($0, kAXRoleAttribute) as? String == kAXMenuItemRole
                        && (try? frame($0)) != nil && pressable($0)
                }
                guard let choice = visibleChoices.first, let targetFrame = try? frame(choice),
                      visibleChoices.allSatisfy({ (try? frame($0)) == targetFrame }) else { throw Failure.match }
                try press(choice)
            case ("v4-place-settings", 2):
                guard settings.count == 1, let window = settings.first else { throw Failure.match }
                var point = CGPoint(x: 450, y: 210)
                guard let value = AXValueCreate(.cgPoint, &point),
                      AXUIElementSetAttributeValue(window, kAXPositionAttribute as CFString, value) == .success
                else { throw Failure.action }
            case ("v4-menu-inspect", 2), ("v4-menu-capture", 3):
                let menus = ownedMenus(root, pid: pid)
                guard menus.count == 1, let (id, menu) = menus.first else {
                    print("qa_menu_candidates=\(menus.count)")
                    throw Failure.match
                }
                if args[1] == "v4-menu-inspect" { inspectV4(nodes(menu)) }
                else { try captureWindow(id, to: args[2]) }
            case ("v4-key", 3):
                let keys: [String: CGKeyCode] = ["left": 123, "right": 124, "up": 126, "down": 125, "space": 49, "return": 36]
                guard let key = keys[args[2]] else { throw Failure.arguments }
                try describeFocus(pid, send: key)
            case ("v4-set-unit", 2):
                let fields = contents.filter {
                    labels($0).contains("변환할 값") && attr($0, kAXRoleAttribute) as? String == kAXTextFieldRole
                }
                guard fields.count == 1, let field = fields.first else { throw Failure.match }
                let value = AXUIElementSetAttributeValue(field, kAXValueAttribute as CFString, "2.54" as CFString)
                guard value == .success else { throw Failure.action }
            case ("geometry", 2):
                let rows = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
                    as? [[String: Any]] ?? []
                for row in rows where row[kCGWindowOwnerPID as String] as? pid_t == pid {
                    if let bounds = row[kCGWindowBounds as String] as? [String: CGFloat],
                       let x = bounds["X"], let y = bounds["Y"],
                       let width = bounds["Width"], let height = bounds["Height"],
                       (width >= 150 && height >= 35) || (width > 0 && width <= 6 && y < 80),
                       let layer = row[kCGWindowLayer as String] as? Int {
                        print("qa_window x=\(x) y=\(y) w=\(width) h=\(height) layer=\(layer)")
                    }
                }
            case ("designated-recipient", 2):
                let native = windows.filter { labels($0).contains("AirDrop") }
                guard native.count == 1, let picker = native.first else { throw Failure.match }
                let allowed: Set<String> = ["지원의 S26 Ultra", "지원 S26울트라"]
                let present = nodes(picker).contains { item in
                    labels(item).contains { label in
                        let normalized = label.precomposedStringWithCanonicalMapping
                            .split(whereSeparator: \.isWhitespace).joined(separator: " ")
                        return allowed.contains(normalized)
                    }
                }
                print("designated_recipient_visible=\(present)")
            case ("press", 3):
                guard controls.contains(args[2]) else { throw Failure.arguments }
                let matches = contents.filter { labels($0).contains(args[2]) && pressable($0) }
                guard matches.count == 1, let control = matches.first else { throw Failure.match }
                try press(control)
            case ("click-prompter", 3):
                guard ["프롬프터", "프롬프터 열기", "읽기 시작", "대본 편집", "프롬프터 닫기", "일시 정지"].contains(args[2])
                else { throw Failure.arguments }
                let matches = contents.filter { labels($0).contains(args[2]) && pressable($0) }
                guard matches.count == 1, let control = matches.first else { throw Failure.match }
                try click(control, owner: pid)
                print("qa_prompter_input=mouse")
            case ("click-shelf-tab", 3):
                guard ["파일 보관함", "도구"].contains(args[2]) else { throw Failure.arguments }
                let matches = contents.filter { labels($0).contains(args[2]) && pressable($0) }
                guard matches.count == 1, let control = matches.first else { throw Failure.match }
                try click(control, owner: pid)
            case ("gated-press", 4):
                guard ["거울", "캘린더", "미리 알림"].contains(args[2]) else { throw Failure.arguments }
                let probe = try String(contentsOfFile: args[3], encoding: .utf8)
                let prefix = "QA_PERMISSION pid=\(pid) "
                guard let line = probe.split(whereSeparator: \.isNewline).last(where: { $0.hasPrefix(prefix) }) else {
                    throw Failure.identity
                }
                let values = Dictionary(uniqueKeysWithValues: line.split(separator: " ").dropFirst().compactMap {
                    field -> (String, String)? in
                    let pair = field.split(separator: "=", maxSplits: 1)
                    guard pair.count == 2 else { return nil }
                    return (String(pair[0]), String(pair[1]))
                })
                if args[2] == "거울" {
                    guard ["0", "1", "2"].contains(values["camera"]) else { throw Failure.identity }
                } else {
                    let scope = args[2] == "캘린더" ? "calendar" : "reminders"
                    guard ["0", "1", "2"].contains(values[scope]), values[scope + "Enabled"] == "false" else {
                        throw Failure.identity
                    }
                }
                let matches = contents.filter { labels($0).contains(args[2]) && pressable($0) }
                guard matches.count == 1, let control = matches.first else { throw Failure.match }
                try press(control)
            case ("write-fixture", 3), ("verify-fixture", 3),
                ("write-reading-fixture", 3), ("verify-reading-fixture", 3):
                guard ["메모 내용", "프롬프터 대본"].contains(args[2]) else { throw Failure.arguments }
                let reading = args[1].contains("reading")
                guard !reading || args[2] == "프롬프터 대본" else { throw Failure.arguments }
                let matches = contents.filter { labels($0).contains(args[2]) }
                guard matches.count == 1, let editor = matches.first else { throw Failure.match }
                let fixture = reading ? readingFixture : "QA 합성 입력 — 파일 및 도구 검증"
                if args[1].hasPrefix("write-") {
                    let result = AXUIElementSetAttributeValue(editor, kAXValueAttribute as CFString, fixture as CFString)
                    guard result == .success else { throw Failure.action }
                } else {
                    guard attr(editor, kAXValueAttribute) as? String == fixture else { throw Failure.match }
                    print("qa_fixture_text_verified=true")
                }
            case ("reading-offset", 2):
                let scrollAreas = contents.filter {
                    attr($0, kAXRoleAttribute) as? String == kAXScrollAreaRole
                        && nodes($0).contains { labels($0).contains("프롬프터 대본") }
                }
                guard scrollAreas.count == 1, let area = scrollAreas.first,
                      let scroller = element(attr(area, kAXVerticalScrollBarAttribute)),
                      let value = attr(scroller, kAXValueAttribute) as? NSNumber else { throw Failure.match }
                print("qa_reading_offset=\(value.doubleValue)")
            case ("menu", 3), ("menu-click", 3):
                try statusCommand(args[2], root: root, owner: pid, physical: args[1] == "menu-click")
            case ("codex-toggle-state", 2), ("codex-turn-off", 2):
                guard settings.count == 1, let settingsWindow = settings.first else { throw Failure.match }
                let toggles = nodes(settingsWindow).filter {
                    labels($0).contains("Codex 사용량 표시") && attr($0, kAXValueAttribute) is NSNumber
                }
                guard toggles.count == 1, let toggle = toggles.first,
                      let current = attr(toggle, kAXValueAttribute) as? NSNumber else { throw Failure.match }
                print(current.boolValue ? "on" : "off")
                if args[1] == "codex-turn-off", current.boolValue {
                    if pressable(toggle) { try press(toggle) }
                    else { try click(toggle, owner: pid) }
                }
            case ("pane", 3), ("v4-pane", 3):
                guard panes.contains(args[2]), settings.count == 1, let window = settings.first else { throw Failure.match }
                let rows = nodes(window).filter { item in
                    attr(item, kAXRoleAttribute) as? String == kAXRowRole
                        && nodes(item).contains(where: { labels($0).contains(args[2]) })
                }
                guard rows.count == 1, let row = rows.first else { throw Failure.match }
                if args[1] == "v4-pane" {
                    let result = AXUIElementSetAttributeValue(row, kAXSelectedAttribute as CFString, kCFBooleanTrue)
                    if result != .success && pressable(row) { try press(row) }
                    else if result != .success {
                        try movePointer(to: row, owner: pid)
                        try click(row, owner: pid)
                    }
                } else {
                    try click(row, owner: pid)
                }
            case ("shelf-hover-setting", 2):
                guard settings.count == 1, let window = settings.first else { throw Failure.match }
                let pickers = nodes(window).filter { item in
                    attr(item, kAXRoleAttribute) as? String == kAXPopUpButtonRole
                }
                let selected = pickers.filter { item in
                    attr(item, kAXValueAttribute) as? String == "아일랜드와 바로 아래"
                }
                print("qa_default_island_and_below_selected=\(selected.count == 1)")
            case ("close-settings", 2):
                guard settings.count == 1, let window = settings.first,
                      let button = element(attr(window, kAXCloseButtonAttribute)) else { throw Failure.match }
                try press(button)
            case ("settings-bottom", 2):
                guard settings.count == 1, let window = settings.first else { throw Failure.match }
                let bounds = try frame(window)
                let point = CGPoint(x: bounds.minX + bounds.width * 0.77, y: bounds.midY)
                try checkPointer(point, owner: pid)
                guard let scroll = CGEvent(scrollWheelEvent2Source: nil, units: .pixel,
                                           wheelCount: 1, wheel1: -1500, wheel2: 0, wheel3: 0) else {
                    throw Failure.action
                }
                scroll.location = point
                scroll.post(tap: .cghidEventTap)
            case ("focus", 2):
                let ownWindow = element(attr(root, kAXFocusedWindowAttribute)) != nil
                let ownElement = element(attr(root, kAXFocusedUIElementAttribute)) != nil
                print("qa_application_active=\(app.isActive) qa_ax_focused_window=\(ownWindow) qa_ax_focused_element=\(ownElement)")
                try describeFocus(pid)
            case ("activate", 2):
                guard app.activate(options: []) else { throw Failure.focus }
            case ("escape", 2): try describeFocus(pid, send: 53)
            case ("tab", 2): try describeFocus(pid, send: 48)
            case ("shift-tab", 2): try describeFocus(pid, send: 48, backwards: true)
            case ("fixture-focus", 3), ("fixture-escape", 3), ("fixture-tab", 3), ("fixture-shift-tab", 3):
                let fixtureFront = finderFixtureOwner(args[2], besideHost: args[0]) != nil
                guard fixtureFront || NSWorkspace.shared.frontmostApplication?.processIdentifier == pid else {
                    throw Failure.focus
                }
                let key: CGKeyCode? = args[1] == "fixture-focus" ? nil : args[1] == "fixture-escape" ? 53 : 48
                try describeFocus(pid, send: key, backwards: args[1] == "fixture-shift-tab", guardedFinderFixture: fixtureFront)
            case ("fixture-escape-race", 5):
                guard let finder = finderFixtureOwner(args[2], besideHost: args[0], mustBeFront: false),
                      let leave = UInt64(args[3]), let reenter = UInt64(args[4]),
                      (19...80).contains(leave), (40...160).contains(reenter), reenter >= leave + 35 else {
                    throw Failure.arguments
                }
                try escapeRace(owner: pid, finder: finder, leaveMS: leave, reenterMS: reenter)
            case ("escape-targeted", 2): try describeFocus(pid, send: 53, targetProcess: true)
            case ("tab-targeted", 2): try describeFocus(pid, send: 48, targetProcess: true)
            case ("capture-settings", 3): try captureSettings(pid, to: args[2])
            case ("capture-shelf", 4), ("capture-shelf", 5):
                let backdrop = try match(args[2], id: backID)
                let height = args.count == 5 ? Double(args[4]).map { CGFloat($0) } : 448
                guard let height else { throw Failure.arguments }
                try await captureShelf(pid, backdrop: backdrop.processIdentifier, height: height, to: args[3])
            default: throw Failure.arguments
            }
        } catch {
            fputs("Notch QA UI: \(error)\n", stderr)
            exit(2)
        }
    }
}
