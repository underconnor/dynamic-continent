import AppKit
import ApplicationServices
import ObjectiveC
import QuartzCore

@main
@MainActor
private enum NotchAccessibilityChecks {
    static var inspectMenu: ((NSMenu) -> Void)?

    static func main() {
        guard Bundle.main.bundleIdentifier == "kr.flyjung.DynamicContinent.QA.NotchAccessibility" else {
            fatalError("Run QA/check-notch-accessibility.sh with an evidence directory.")
        }
        let arguments = Array(CommandLine.arguments.dropFirst())
        if arguments == ["--ax-fixture"] {
            runNativeAXFixture()
            return
        }
        if arguments.first == "--ax-tree", arguments.count == 2, let pid = pid_t(arguments[1]) {
            checkNativeAXTree(pid)
            return
        }
        guard arguments.count == 1 else { fatalError("Expected an evidence directory.") }
        let output = URL(fileURLWithPath: arguments[0], isDirectory: true)
        UserDefaults.standard.set(DCLanguage.korean.rawValue, forKey: DCLanguage.defaultsKey)
        let app = NSApplication.shared
        app.setActivationPolicy(.prohibited)
        Task { @MainActor in
            do {
                try await check(output)
                exit(EXIT_SUCCESS)
            } catch {
                FileHandle.standardError.write(Data("Notch accessibility QA: \(error)\n".utf8))
                exit(EXIT_FAILURE)
            }
        }
        app.run()
    }

    private static func runNativeAXFixture() {
        UserDefaults.standard.setVolatileDomain([DCLanguage.defaultsKey: DCLanguage.english.rawValue],
                                                forName: UserDefaults.argumentDomain)
        let app = NSApplication.shared
        app.setActivationPolicy(.prohibited)
        let frame = NSRect(x: 0, y: 0, width: 430, height: 280)
        let canvas = NSView(frame: frame)
        let window = NotchPanel(content: canvas, level: .floating, acceptsKeyboard: true)
        let right = NSScreen.screens.map { $0.frame.maxX }.max() ?? 0
        window.setFrame(frame.offsetBy(dx: right + 1024, dy: 0), display: false)
        let shelf = NotchShelfView(onAction: { _ in }, onPage: { _ in })
        canvas.addSubview(shelf)
        shelf.frame = NSRect(x: 25, y: 12, width: NotchShelfView.panelSize.width, height: NotchShelfView.panelSize.height)
        var state = NotchShelfState(showsCodexUsage: true)
        state.favorites = [.calendar, .checklist, .quickNote]
        shelf.update(state: state, page: .tools, feedback: nil, animated: false)
        shelf.setExpanded(true, animated: false)
        canvas.layoutSubtreeIfNeeded()
        window.orderBack(nil)
        precondition(window.isVisible && NSScreen.screens.allSatisfy { !window.frame.intersects($0.frame) })
        Timer.scheduledTimer(withTimeInterval: 15, repeats: false) { _ in exit(EXIT_FAILURE) }
        withExtendedLifetime(window) { app.run() }
    }

    private static func checkNativeAXTree(_ pid: pid_t) {
        guard AXIsProcessTrusted() else {
            print("SKIP external AX traversal requires macOS Accessibility permission for the QA runner")
            exit(77)
        }
        guard let window = waitForNativeAXWindow(pid) else {
            preconditionFailure("Could not read the isolated fixture's offscreen AppKit window")
        }
        let nodes = axDescendants(window)
        let tabNames = ["Files", "AI Usage", "Tools"]
        for name in tabNames {
            let matches = nodes.filter { axLabels($0).contains(name) }
            precondition(matches.count == 1 && axValue(matches[0], kAXRoleAttribute) as? String == kAXRadioButtonRole,
                         "Unexpected number or kind of AX nodes for the tab \(name): \(matches.count)")
            precondition(axValue(matches[0], kAXPositionAttribute) != nil && axValue(matches[0], kAXSizeAttribute) != nil)
            precondition((axValue(matches[0], kAXValueAttribute) as? NSNumber)?.intValue == (name == "Tools" ? 1 : 0))
        }
        let menu = nodes.filter { axLabels($0).contains("All Tools") }
        precondition(menu.count == 1 && axValue(menu[0], kAXRoleAttribute) as? String == kAXMenuButtonRole)
        let favorites = ["Open Calendar", "Open Checklist", "Open Quick Note"]
        let favoriteNodes = nodes.filter { !axLabels($0).isDisjoint(with: favorites) }
        precondition(favoriteNodes.count == favorites.count)
        for (node, label) in zip(favoriteNodes, favorites) {
            precondition(axLabels(node).contains(label) && axValue(node, kAXRoleAttribute) as? String == kAXButtonRole)
        }
        print("PASS cross-process AppKit AX exposes each shelf tab, All Tools and each favorite once in display order")
    }

    private static func waitForNativeAXWindow(_ pid: pid_t) -> AXUIElement? {
        let app = AXUIElementCreateApplication(pid)
        for _ in 0..<40 {
            if let fixture = NSRunningApplication(processIdentifier: pid),
               fixture.bundleIdentifier == Bundle.main.bundleIdentifier,
               fixture.bundleURL?.resolvingSymlinksInPath() == Bundle.main.bundleURL.resolvingSymlinksInPath(),
               let windows = axValue(app, kAXWindowsAttribute) as? [AXUIElement], windows.count == 1 {
                return windows[0]
            }
            Thread.sleep(forTimeInterval: 0.05)
        }
        return nil
    }

    private static func axValue(_ element: AXUIElement, _ attribute: String) -> CFTypeRef? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attribute as CFString, &value) == .success else { return nil }
        return value
    }

    private static func axLabels(_ element: AXUIElement) -> Set<String> {
        Set([kAXTitleAttribute, kAXDescriptionAttribute, "AXLabel"].compactMap { axValue(element, $0) as? String })
    }

    private static func axDescendants(_ element: AXUIElement, depth: Int = 0) -> [AXUIElement] {
        guard depth < 12 else { return [] }
        let children = axValue(element, kAXChildrenAttribute) as? [AXUIElement] ?? []
        return [element] + children.flatMap { axDescendants($0, depth: depth + 1) }
    }

    private static func check(_ output: URL) async throws {
        let workspace = NSWorkspace.shared
        let motion = WorkspaceFlag(#selector(getter: NSWorkspace.accessibilityDisplayShouldReduceMotion))
        let contrast = WorkspaceFlag(#selector(getter: NSWorkspace.accessibilityDisplayShouldIncreaseContrast))
        let transparency = WorkspaceFlag(#selector(getter: NSWorkspace.accessibilityDisplayShouldReduceTransparency))
        defer { transparency.restore(); contrast.restore(); motion.restore() }
        motion.set(false)
        contrast.set(false)
        transparency.set(false)
        precondition(!workspace.accessibilityDisplayShouldReduceMotion && !workspace.accessibilityDisplayShouldIncreaseContrast)

        let frame = NSRect(x: 0, y: 0, width: 428, height: 456)
        let canvas = NSView(frame: frame)
        canvas.wantsLayer = true
        canvas.layer?.backgroundColor = NSColor(srgbRed: 0.24, green: 0.28, blue: 0.34, alpha: 1).cgColor
        var dismissed = false
        let window = NotchPanel(content: canvas, level: .floating, acceptsKeyboard: true, onEscape: {
            dismissed = true
            return true
        })
        let right = NSScreen.screens.map { $0.frame.maxX }.max() ?? 0
        window.setFrame(frame.offsetBy(dx: right + 1024, dy: 0), display: false)
        window.orderBack(nil)
        defer { window.orderOut(nil) }
        precondition(window.isVisible && NSScreen.screens.allSatisfy { !window.frame.intersects($0.frame) })

        let shelf = NotchShelfView(onAction: { _ in }, onPage: { _ in })
        let drop = NotchFileDropView(onDrop: { _, _, _ in false }, onDragFinished: {})
        canvas.addSubview(shelf)
        canvas.addSubview(drop)
        shelf.frame = NSRect(x: 24, y: 174, width: NotchShelfView.panelSize.width, height: NotchShelfView.panelSize.height)
        drop.frame = NSRect(x: (frame.width - 312) / 2, y: 24, width: 312, height: 126)
        shelf.update(state: NotchShelfState(trayCount: 2), page: .tools, feedback: nil, animated: false)
        shelf.setExpanded(true, animated: false)
        shelf.focusFirstControl()
        let focused = window.firstResponder as? NSView
        precondition(focused?.accessibilityLabel() == "도구")
        drop.setDestinationActive(true)
        canvas.layoutSubtreeIfNeeded()

        let shelfLayer = shelf.layer!
        let dropLayer = drop.subviews[0].layer!
        let shelfOutline = outline(in: shelfLayer)
        let dropOutline = outline(in: dropLayer)
        let fullShelf = shape(in: shelfLayer)
        let fullDrop = shape(in: dropLayer)
        let shelfAnchor = shelf.popoverAnchor
        precondition(fullShelf.size == shelf.bodySize && fullDrop.size == NSSize(width: 312, height: 90))
        precondition(shelfOutline.strokeColor?.alpha == 0.12 && dropOutline.strokeColor == nil)

        drop.setGuideVisible(true, animated: false)
        try capture(canvas, named: "notch-standard", in: output)
        drop.setGuideVisible(false, animated: false)
        drop.setGuideVisible(true)
        precondition(dropLayer.animation(forKey: "notchSize") is CASpringAnimation)
        var finished = false
        shelf.setExpanded(false, animated: true) { finished = true }
        precondition(Mirror(reflecting: shelf).children.first { $0.label == "displayLink" }?.value as? CADisplayLink != nil)

        motion.set(true)
        precondition(workspace.accessibilityDisplayShouldReduceMotion)
        shelf.updateAccessibilityAppearance()
        drop.updateAccessibilityAppearance()
        checkFade(on: shelfLayer, key: "reducedMotion", from: 1, to: 0)
        precondition(shape(in: shelfLayer) == fullShelf && shelf.popoverAnchor == shelfAnchor)
        precondition(dropLayer.animation(forKey: "notchSize") == nil && CATransform3DIsIdentity(dropLayer.transform))
        drop.setGuideVisible(false)
        checkFade(on: dropLayer, key: "notchOpacity", from: 1, to: 0)
        precondition(shape(in: dropLayer) == fullDrop && CATransform3DIsIdentity(dropLayer.transform))
        precondition(drop.hitTest(NSPoint(x: drop.frame.midX, y: drop.frame.minY + 45)) === drop)
        precondition(drop.hitTest(NSPoint(x: drop.frame.midX, y: drop.frame.minY + 94)) == nil)
        precondition(drop.hitTest(NSPoint(x: drop.frame.midX, y: drop.frame.minY + 112)) === drop)
        precondition(window.firstResponder === focused)
        print("PASS injecting Reduce Motion mid-transition removes transform animations, retains both full silhouettes, the shelf popover anchor and both drop targets")

        try await wait { finished }
        precondition(shape(in: shelfLayer).isEmpty)
        shelf.setExpanded(true, animated: true)
        checkFade(on: shelfLayer, key: "reducedMotion", from: 0, to: 1)
        precondition(shape(in: shelfLayer) == fullShelf && shelf.popoverAnchor == shelfAnchor)
        try await wait { shelfLayer.animation(forKey: "reducedMotion") == nil }

        contrast.set(true)
        precondition(workspace.accessibilityDisplayShouldIncreaseContrast)
        shelf.updateAccessibilityAppearance()
        drop.updateAccessibilityAppearance()
        drop.setGuideVisible(true)
        checkFade(on: dropLayer, key: "notchOpacity", from: 0, to: 1)
        precondition(shelfOutline.strokeColor?.alpha == 0.68 && (dropOutline.strokeColor?.alpha ?? 0) > 0.5)
        precondition(shape(in: shelfLayer) == fullShelf && shelf.popoverAnchor == shelfAnchor &&
                     shape(in: dropLayer) == fullDrop && CATransform3DIsIdentity(dropLayer.transform))
        precondition(window.firstResponder === focused)
        window.selectNextKeyView(nil)
        precondition((window.firstResponder as? NSView)?.accessibilityLabel() == "설정")
        window.selectPreviousKeyView(nil)
        precondition(window.firstResponder === focused)
        print("PASS Increase Contrast changes both outlines, retains geometry and current focus, and preserves forward and reverse keyboard navigation")

        drop.setGuideVisible(true, animated: false)
        try capture(canvas, named: "notch-increased-contrast", in: output)
        contrast.set(false)
        shelf.updateAccessibilityAppearance()
        drop.updateAccessibilityAppearance()
        precondition(shelfOutline.strokeColor?.alpha == 0.12 && dropOutline.strokeColor == nil)
        print("PASS restoring standard contrast returns both outlines to their original values")
        try checkShelfDestinations(on: canvas, replacing: shelf, in: output, transparency: transparency)
        window.sendEvent(keyEvent("\u{1B}", code: 53, window: window))
        precondition(dismissed)
        print("PASS shelf destinations route file/usage/tool actions, keep provider periods exact, preserve the top anchor through density changes, and handle arrow keys and Escape")
        try checkEnglishShelf(in: canvas, shelfFrame: shelf.frame, dropFrame: drop.frame, output: output)
    }

    private static func checkShelfDestinations(on canvas: NSView, replacing previousShelf: NotchShelfView,
                                               in output: URL, transparency: WorkspaceFlag) throws {
        let frame = previousShelf.frame
        previousShelf.removeFromSuperview()
        var selected = NotchShelfPage.tray
        var actions: [NotchShelfAction] = []
        let shelf = NotchShelfView(onAction: { actions.append($0) }, onPage: { selected = $0 })
        canvas.addSubview(shelf)
        shelf.frame = frame
        shelf.setExpanded(true, animated: false)
        let now = Date(timeIntervalSince1970: 1_795_478_400)
        var state = NotchShelfState(showsCodexUsage: true, showsClaude: true, showsAntigravity: true,
            codex: .ready(fiveHourRemaining: 59, weeklyRemaining: 27, observedAt: now, isStale: false),
            trayCount: 2, canStoreClipboardFiles: true)
        state.claude = .ready(limits: [NotchShelfLimit(period: "주간", remaining: 79)], isStale: false)
        state.antigravity = .ready(limits: [
            NotchShelfLimit(period: "5시간", remaining: 81, group: "Gemini 모델"),
            NotchShelfLimit(period: "주간", remaining: 33, group: "Claude 및 GPT 모델")
        ], isStale: true)

        shelf.update(state: state, page: .tray, feedback: nil, animated: false)
        shelf.focusFirstControl()
        guard let window = shelf.window else { preconditionFailure("Shelf lost its window") }
        let files = button("파일", in: shelf)
        precondition(window.firstResponder === files && (files.accessibilityValue() as? NSNumber)?.intValue == 1)
        files.keyDown(with: keyEvent("\u{F703}", code: 124, window: window))
        precondition(selected == .codex)
        button("보관함 열기", in: shelf).performClick(nil)
        button("파일 선택", in: shelf).performClick(nil)
        button("복사한 파일 담기", in: shelf).performClick(nil)
        precondition(actions == [.openTray, .chooseFiles, .storeClipboardFiles])
        let fileShape = shape(in: shelf.layer!)
        assertContinuousOutline(of: shelf)
        assertIslandBlack(in: try capture(canvas, named: "notch-v4-files", in: output), canvas: canvas, shelf: shelf)

        shelf.update(state: state, page: selected, feedback: nil, animated: false)
        shelf.focusFirstControl()
        let usage = button("AI 사용량", in: shelf)
        precondition(window.firstResponder === usage && (usage.accessibilityValue() as? NSNumber)?.intValue == 1)
        usage.keyDown(with: keyEvent("\u{F702}", code: 123, window: window))
        precondition(selected == .tray)
        usage.keyDown(with: keyEvent("\u{F703}", code: 124, window: window))
        precondition(selected == .tools)
        let gauges = visibleViews(in: shelf).filter { $0.accessibilityRole() == .progressIndicator }
        let metrics = Dictionary(uniqueKeysWithValues: gauges.compactMap { view -> (String, Int)? in
            guard let label = view.accessibilityLabel(), let value = view.accessibilityValue() as? NSNumber else { return nil }
            return (label, value.intValue)
        })
        precondition(metrics == [
            "Codex 5시간 남은 한도": 59, "Codex 주간 남은 한도": 27, "Claude 주간 남은 한도": 79,
            "이전 기록 · Antigravity 주간 · Claude 및 GPT 모델 가장 적게 남은 한도": 33
        ])
        button("AI 사용량 상세 보기", in: shelf).performClick(nil)
        precondition(actions.last == .openUsageDetails)
        let usageShape = shape(in: shelf.layer!)
        precondition(fileShape.maxY == usageShape.maxY && fileShape.midX == usageShape.midX)
        precondition(fileShape.height < usageShape.height && fileShape.width == usageShape.width)
        try capture(canvas, named: "notch-v4-usage", in: output)

        state.density = .compact
        state.favorites = [.unitConverter, .colorPicker]
        state.accent = .purple
        state.theme = .light
        shelf.update(state: state, page: selected, feedback: nil, animated: false)
        shelf.focusFirstControl()
        let tools = button("도구", in: shelf)
        precondition(window.firstResponder === tools && (tools.accessibilityValue() as? NSNumber)?.intValue == 1)
        let toolsMenu = button("모든 도구", in: shelf)
        precondition(toolsMenu.accessibilityRole() == .menuButton)
        checkToolMenu(toolsMenu, shelf: shelf)
        precondition(actions.last == .openClock)
        button("단위 변환 열기", in: shelf).performClick(nil)
        button("화면 색상 추출 열기", in: shelf).performClick(nil)
        precondition(actions.suffix(2) == [.convertUnits, .sampleColor])
        precondition(!visibleViews(in: shelf).contains { $0.accessibilityLabel() == "빠른 메모 열기" })
        precondition(NotchShelfPreferences.decodeFavorites("") == [])
        precondition(NotchShelfPreferences.decodeFavorites("mirror,invalid,mirror,clock,music,calendar") ==
            [.mirror, .clock, .music])
        precondition(NotchShelfPreferences.decodeFavorites(nil) == NotchShelfTool.defaultFavorites)
        let compact = shape(in: shelf.layer!)
        assertContinuousOutline(of: shelf)
        precondition(compact.maxY == usageShape.maxY && compact.midX == usageShape.midX && compact.width < usageShape.width)
        try capture(canvas, named: "notch-v4-tools-compact-light", in: output)

        transparency.set(true)
        shelf.updateAccessibilityAppearance()
        let material = visibleViews(in: shelf).filter { $0 is NSVisualEffectView }
        precondition(material.isEmpty && shape(in: shelf.layer!) == compact && window.firstResponder === tools)
        try capture(canvas, named: "notch-v4-reduced-transparency", in: output)
        transparency.set(false)

    }

    private static func checkToolMenu(_ button: NSButton, shelf: NotchShelfView) {
        let native = class_getInstanceMethod(NSMenu.self, #selector(NSMenu.popUp(positioning:at:in:)))!
        let fixture = class_getInstanceMethod(NSMenu.self, #selector(NSMenu.inspectNotchPopup(positioning:at:in:)))!
        method_exchangeImplementations(native, fixture)
        defer {
            method_exchangeImplementations(native, fixture)
            inspectMenu = nil
        }
        var inspected = false
        inspectMenu = { menu in
            precondition(shelf.tracksToolMenu)
            let actions = menu.items.filter { $0.action != nil }
            precondition(Set(actions.map(\.title)) == Set(NotchShelfTool.allCases.map(\.title)))
            precondition(menu.items.filter(\.isSectionHeader).map(\.title) == ["작성", "유틸리티", "일정 및 앱"])
            let clock = menu.indexOfItem(withTitle: "시계")
            precondition(clock >= 0)
            menu.performActionForItem(at: clock)
            inspected = true
        }
        precondition(button.accessibilityPerformPress())
        precondition(inspected && !shelf.tracksToolMenu)
    }

    private static func checkEnglishShelf(in canvas: NSView, shelfFrame: NSRect, dropFrame: NSRect,
                                          output: URL) throws {
        let defaults = UserDefaults.standard
        defaults.set(DCLanguage.english.rawValue, forKey: DCLanguage.defaultsKey)
        defer { defaults.removeObject(forKey: DCLanguage.defaultsKey) }
        for view in canvas.subviews { view.removeFromSuperview() }

        let shelf = NotchShelfView(onAction: { _ in }, onPage: { _ in })
        let drop = NotchFileDropView(onDrop: { _, _, _ in false }, onDragFinished: {})
        canvas.addSubview(shelf)
        canvas.addSubview(drop)
        shelf.frame = shelfFrame
        drop.frame = dropFrame
        drop.setDestinationActive(true)
        drop.setGuideVisible(true, animated: false)
        let state = NotchShelfState(showsCodexUsage: true, showsClaude: true, showsAntigravity: true,
                                    trayCount: 1, canStoreClipboardFiles: true)
        shelf.update(state: state, page: .tray, feedback: nil, animated: false)
        shelf.setExpanded(true, animated: false)
        precondition(button("Open File Tray", in: shelf).accessibilityValue() as? String == "1 file in tray")
        precondition(button("Files", in: shelf).title == "Files" && button("Choose Files", in: shelf).title == "Choose Files…")
        precondition(visibleViews(in: shelf).compactMap { ($0 as? NSTextField)?.stringValue }.contains("Tray"))
        precondition(visibleViews(in: drop).compactMap { ($0 as? NSTextField)?.stringValue }.contains("⌥ Add to File Tray"))
        drop.configure(stores: true)
        precondition(visibleViews(in: drop).compactMap { ($0 as? NSTextField)?.stringValue }.contains("Add to File Tray"))
        assertIslandBlack(in: try capture(canvas, named: "notch-v4-files-english", in: output), canvas: canvas, shelf: shelf)

        var limits = state
        limits.codex = .ready(fiveHourRemaining: 59, weeklyRemaining: 27, observedAt: .now, isStale: false)
        limits.claude = .ready(limits: [NotchShelfLimit(period: "주간 · 전체 모델", remaining: 79)], isStale: false)
        limits.antigravity = .status("사용량 데이터 없음")
        shelf.update(state: limits, page: .codex, feedback: nil, animated: false)
        _ = button("AI Usage Details", in: shelf)
        precondition(visibleViews(in: shelf).compactMap { ($0 as? NSTextField)?.stringValue }.contains("Remaining"))
        _ = button("Antigravity details · No usage data", in: shelf)
        let labels = visibleViews(in: shelf).compactMap { $0.accessibilityLabel() }
        precondition(labels.contains("Codex 5 hours remaining limit") && labels.contains("Codex Weekly remaining limit"))
        precondition(labels.contains("Claude Weekly · All models remaining limit"))
        try capture(canvas, named: "notch-v4-usage-english", in: output)
        limits.density = .compact
        shelf.update(state: limits, page: .codex, feedback: nil, animated: false)
        try capture(canvas, named: "notch-v4-usage-english-compact", in: output)
        let weekTitle = visibleViews(in: shelf).compactMap { $0 as? NSTextField }
            .first { $0.stringValue == "Weekly · All models" }
        precondition(weekTitle.map { $0.frame.width >= $0.intrinsicContentSize.width } == true)

        limits.antigravity = .ready(limits: [
            NotchShelfLimit(period: "5시간", remaining: 86, group: "Gemini 모델"),
            NotchShelfLimit(period: "주간", remaining: 33, group: "Claude 및 GPT 모델")
        ], isStale: true)
        shelf.update(state: limits, page: .codex, feedback: nil, animated: false)
        let lowest = visibleViews(in: shelf).first { $0.accessibilityLabel()?.hasPrefix("Previous reading · Lowest remaining limit · Antigravity") == true }
        precondition(lowest?.toolTip?.contains("33%") == true)
        try capture(canvas, named: "notch-v4-usage-english-lowest", in: output)

        shelf.update(state: state, page: .tools, feedback: nil, animated: false)
        _ = button("All Tools", in: shelf)
        _ = button("Open Quick Note", in: shelf)
        try capture(canvas, named: "notch-v4-tools-english", in: output)
        print("PASS English shelf and drop-guide text, VoiceOver labels, singular file count, and real usage periods")
    }

    private static func visibleViews(in view: NSView) -> [NSView] {
        guard !view.isHiddenOrHasHiddenAncestor else { return [] }
        return [view] + view.subviews.flatMap { visibleViews(in: $0) }
    }

    private static func button(_ label: String, in shelf: NotchShelfView) -> NSButton {
        let buttons = visibleViews(in: shelf).compactMap { $0 as? NSButton }.filter { $0.accessibilityLabel() == label }
        precondition(buttons.count == 1, "Unexpected buttons for \(label)")
        return buttons[0]
    }

    private static func keyEvent(_ characters: String, code: UInt16, window: NSWindow) -> NSEvent {
        NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
                         windowNumber: window.windowNumber, context: nil, characters: characters,
                         charactersIgnoringModifiers: characters, isARepeat: false, keyCode: code)!
    }

    private static func outline(in layer: CALayer) -> CAShapeLayer {
        layer.sublayers!.compactMap { $0 as? CAShapeLayer }.first { $0.lineWidth == 2 }!
    }

    private static func shape(in layer: CALayer) -> NSRect {
        (layer.mask as! CAShapeLayer).path!.boundingBoxOfPath
    }

    private static func checkFade(on layer: CALayer, key: String, from: Float, to: Float) {
        let animation = layer.animation(forKey: key) as? CABasicAnimation
        precondition(Set(layer.animationKeys() ?? []) == [key] && animation?.keyPath == "opacity")
        precondition(animation?.fromValue as? Float == from && animation?.toValue as? Float == to)
    }

    private static func wait(_ condition: () -> Bool) async throws {
        for _ in 0..<50 {
            if condition() { return }
            try await Task.sleep(for: .milliseconds(20))
        }
        preconditionFailure("Shelf fade did not settle")
    }

    private static func assertContinuousOutline(of shelf: NotchShelfView) {
        guard let layer = shelf.layer, let path = (layer.mask as? CAShapeLayer)?.path,
              let rim = outline(in: layer).path else { preconditionFailure("Missing shelf outline") }
        precondition(CFEqual(path, rim), "The rim must use the clipping path")
        let rect = path.boundingBoxOfPath
        let bounds = CGRect(origin: .zero, size: rect.size)
        let native = CALayer()
        native.frame = bounds
        native.backgroundColor = NSColor.white.cgColor
        native.cornerRadius = 34
        native.cornerCurve = .continuous

        var translation = CGAffineTransform(translationX: -rect.minX, y: -rect.minY)
        let clip = CAShapeLayer()
        clip.frame = bounds
        clip.fillColor = NSColor.white.cgColor
        clip.path = path.copy(using: &translation)
        let expected = cornerBitmap(native, size: rect.size)
        let actual = cornerBitmap(clip, size: rect.size)
        let cornerSize = 52
        for y in 0..<cornerSize {
            for x in 0..<cornerSize {
                let expectedInside = expected.colorAt(x: x, y: y)!.alphaComponent >= 0.5
                let actualInside = actual.colorAt(x: x, y: y)!.alphaComponent >= 0.5
                precondition(expectedInside == actualInside, "Shelf mask differs from the native continuous corner at 1×")
                let point = NSPoint(x: rect.minX + CGFloat(x) + 0.5, y: rect.maxY - CGFloat(y) - 0.5)
                precondition(path.contains(point) == shelf.containsPresentedPoint(shelf.convertFromLayer(point)),
                             "Shelf hit testing must use the clipping path")
            }
        }
    }

    private static func cornerBitmap(_ layer: CALayer, size: CGSize) -> NSBitmapImageRep {
        let context = CGContext(data: nil, width: Int(size.width), height: Int(size.height), bitsPerComponent: 8,
                                bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        layer.render(in: context)
        return NSBitmapImageRep(cgImage: context.makeImage()!)
    }

    private static func assertIslandBlack(in bitmap: NSBitmapImageRep, canvas: NSView, shelf: NotchShelfView) {
        let body = shape(in: shelf.layer!)
        let scaleX = CGFloat(bitmap.pixelsWide) / canvas.bounds.width
        let scaleY = CGFloat(bitmap.pixelsHigh) / canvas.bounds.height
        for y in [body.midY, body.midY + 12] {
            let point = shelf.convert(NSPoint(x: body.minX + 9, y: y), to: canvas)
            let pixelX = Int(point.x * scaleX)
            let pixelY = Int((canvas.bounds.maxY - point.y) * scaleY)
            let color = bitmap.colorAt(x: pixelX, y: pixelY)?.usingColorSpace(.sRGB)
            precondition(color?.redComponent == 0 && color?.greenComponent == 0 && color?.blueComponent == 0 &&
                         color?.alphaComponent == 1)
        }
    }

    @discardableResult
    private static func capture(_ view: NSView, named name: String, in output: URL) throws -> NSBitmapImageRep {
        view.layoutSubtreeIfNeeded()
        view.displayIfNeeded()
        CATransaction.flush()
        let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds)!
        view.cacheDisplay(in: view.bounds, to: bitmap)
        try bitmap.representation(using: .png, properties: [:])!.write(to: output.appendingPathComponent(name + ".png"))
        return bitmap
    }

    private final class WorkspaceFlag {
        private let method: Method
        private let original: IMP
        private var replacement: IMP?

        init(_ selector: Selector) {
            method = class_getInstanceMethod(NSWorkspace.self, selector)!
            original = method_getImplementation(method)
        }

        func set(_ flag: Bool) {
            let getter: @convention(block) (AnyObject) -> Bool = { _ in flag }
            let implementation = imp_implementationWithBlock(getter)
            method_setImplementation(method, implementation)
            if let replacement { imp_removeBlock(replacement) }
            replacement = implementation
        }

        func restore() {
            method_setImplementation(method, original)
            if let replacement { imp_removeBlock(replacement) }
            replacement = nil
        }
    }
}

@MainActor
private extension NSMenu {
    @objc func inspectNotchPopup(positioning item: NSMenuItem?, at point: NSPoint, in view: NSView?) -> Bool {
        NotchAccessibilityChecks.inspectMenu?(self)
        return true
    }
}
