import AppKit
import ApplicationServices
import ObjectiveC
import QuartzCore

@main
@MainActor
private enum NotchAccessibilityChecks {
    static var inspectMenu: ((NSMenu) -> Void)?
    private static let completeToolList = Array(NotchShelfTool.allCases.reversed())
    private static let sampleColor = "#3A74D8"
    private static let finderFixtureTools: [NotchShelfTool] = [.calendar, .checklist, .quickNote, .clock, .aiUsage]

    private enum NativeAXScenario: String {
        case tools, dashboard, allTools, finderOffThree, finderOffFour
        var page: NotchShelfPage { self == .dashboard ? .dashboard : .tools }
        var hidesFinder: Bool { self == .finderOffThree || self == .finderOffFour }
    }

    static func main() {
        guard Bundle.main.bundleIdentifier == "kr.flyjung.DynamicContinent.QA.NotchAccessibility" else {
            fatalError("Run QA/check-notch-accessibility.sh with an evidence directory.")
        }
        let arguments = Array(CommandLine.arguments.dropFirst())
        if arguments.count == 3, arguments.first == "--read-tool-order" {
            let defaults = UserDefaults(suiteName: arguments[1])!
            let reopened = NotchShelfPreferences.tools(in: defaults).map(\.rawValue).joined(separator: ",")
            precondition(reopened == arguments[2], "Fresh process restored \(reopened)")
            return
        }
        if arguments.count == 2, arguments.first == "--read-finder-preference" {
            let defaults = UserDefaults(suiteName: arguments[1])!
            precondition(!finderFixtureState(in: defaults).showsToolFinder, "Fresh process did not restore the hidden entry")
            return
        }
        if arguments.first == "--ax-fixture", arguments.count == 2,
           let scenario = NativeAXScenario(rawValue: arguments[1]) {
            runNativeAXFixture(scenario)
            return
        }
        if arguments.first == "--ax-tree", arguments.count == 3,
           let scenario = NativeAXScenario(rawValue: arguments[1]), let pid = pid_t(arguments[2]) {
            checkNativeAXTree(pid, scenario: scenario)
            return
        }
        guard arguments.count == 1 else { fatalError("Expected an evidence directory.") }
        let output = URL(fileURLWithPath: arguments[0], isDirectory: true)
        setFixtureLanguage(.korean)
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

    private static func runNativeAXFixture(_ scenario: NativeAXScenario) {
        setFixtureLanguage(.english)
        let pane = scenario.page
        let app = NSApplication.shared
        app.setActivationPolicy(.prohibited)
        let frame = NSRect(x: 0, y: 0, width: NotchShelfView.panelSize.width + 50, height: NotchShelfView.panelSize.height + 24)
        let canvas = NotchShelfPanelRoot(frame: frame)
        let window = NotchPanel(content: canvas, level: .floating, acceptsKeyboard: true)
        let right = NSScreen.screens.map { $0.frame.maxX }.max() ?? 0
        window.setFrame(frame.offsetBy(dx: right + 1024, dy: 0), display: false)
        weak var shelfTarget: NotchShelfView?
        var pinned = false
        var state = NotchShelfState(showsCodexUsage: true)
        state.tools = [.calendar, .checklist, .quickNote]
        if scenario.hidesFinder {
            state.tools = finderFixtureTools
            state.showsToolFinder = false
            state.toolColumns = scenario == .finderOffFour ? .four : .three
        }
        if scenario == .allTools {
            state.tools = completeToolList
            state.showsPackingList = true
            state.showsMap = true
            state.showsAskAI = true
            state.lastSampledColor = sampleColor
        }
        state.widgetContent[.agenda] = calendarFixture(.event(title: "Sample event", timing: "2:00 PM"))
        let shelf = NotchShelfView(onAction: { action in
            guard case let .setTools(tools) = action else { return }
            state.tools = tools
            shelfTarget?.update(state: state, page: pane, feedback: nil, animated: false)
        }, onPage: { _ in }, onTogglePin: {
            pinned.toggle()
            shelfTarget?.setPinned(pinned)
        })
        shelfTarget = shelf
        canvas.addSubview(shelf)
        shelf.frame = NSRect(x: 25, y: 12, width: NotchShelfView.panelSize.width, height: NotchShelfView.panelSize.height)
        shelf.update(state: state, page: pane, feedback: nil, animated: false)
        shelf.setExpanded(true, animated: false)
        canvas.layoutSubtreeIfNeeded()
        window.orderBack(nil)
        precondition(window.isVisible && NSScreen.screens.allSatisfy { !window.frame.intersects($0.frame) })
        Timer.scheduledTimer(withTimeInterval: 15, repeats: false) { _ in exit(EXIT_FAILURE) }
        withExtendedLifetime(window) { app.run() }
    }

    private static func checkNativeAXTree(_ pid: pid_t, scenario: NativeAXScenario) {
        guard AXIsProcessTrusted() else {
            print("SKIP external AX traversal requires macOS Accessibility permission for the QA runner")
            exit(77)
        }
        guard let nodes = waitForNativeAXTree(pid) else {
            preconditionFailure("Could not read the isolated fixture's offscreen AppKit window")
        }
        let tabNames = ["Home", "Files", "AI Usage", "Tools"]
        for name in tabNames {
            let matches = nodes.filter { axLabels($0).contains(name) }
            precondition(matches.count == 1 && axValue(matches[0], kAXRoleAttribute) as? String == kAXRadioButtonRole,
                         "Unexpected AX nodes for \(name): \(matches.count), labels: \(nodes.flatMap { axLabels($0) }.sorted())")
            precondition(axValue(matches[0], kAXPositionAttribute) != nil && axValue(matches[0], kAXSizeAttribute) != nil)
            let selected = scenario == .dashboard ? "Home" : "Tools"
            precondition((axValue(matches[0], kAXValueAttribute) as? NSNumber)?.intValue == (name == selected ? 1 : 0))
        }
        let pins = nodes.filter { axLabels($0).contains("Keep Shelf Open") }
        precondition(pins.count == 1 && axValue(pins[0], kAXRoleAttribute) as? String == kAXCheckBoxRole)
        let pin = pins[0]
        precondition((axValue(pin, kAXValueAttribute) as? NSNumber)?.intValue == 0)
        for value in [1, 0] {
            precondition(AXUIElementPerformAction(pin, kAXPressAction as CFString) == .success)
            precondition((axValue(pin, kAXValueAttribute) as? NSNumber)?.intValue == value)
        }
        print("PASS cross-process AX can toggle the labeled shelf pin on and off")
        if scenario == .dashboard {
            for title in ["Calendar Widget", "Tray Widget", "Quick Note Widget", "Reminders Widget", "Edit Widgets"] {
                let items = nodes.filter { axLabels($0).contains(title) }
                precondition(items.count == 1 && axValue(items[0], kAXRoleAttribute) as? String == kAXButtonRole)
                if title == "Calendar Widget" {
                    precondition(axValue(items[0], kAXValueAttribute) as? String == "Tuesday, November 24 · Sample event · 2:00 PM")
                }
            }
            print("PASS cross-process AppKit AX exposes Home and each dashboard widget once with its real content")
            return
        }
        if scenario == .allTools {
            setFixtureLanguage(.english)
            let expected = ["Find a Tool"] + completeToolList.map(toolActionLabel) + ["Edit Tools"]
            let expectedLabels = Set(expected)
            let controls = nodes.filter { !axLabels($0).isDisjoint(with: expectedLabels) }
            precondition(controls.count == expected.count)
            for (control, label) in zip(controls, expected) {
                precondition(axLabels(control).contains(label) && axValue(control, kAXRoleAttribute) as? String == kAXButtonRole)
                precondition(axValue(control, kAXPositionAttribute) != nil && axValue(control, kAXSizeAttribute) != nil)
            }
            print("PASS cross-process AX exposes all \(completeToolList.count) controls once in saved order")
            return
        }
        if scenario.hidesFinder {
            let expected = ["Open Calendar", "Open Checklist", "Open Quick Note", "Open Clock", "Open AI Usage", "Edit Tools"]
            let tracked = Set(expected + ["Find a Tool"])
            let controls = nodes.filter { !axLabels($0).isDisjoint(with: tracked) }
            precondition(controls.count == expected.count)
            for (control, label) in zip(controls, expected) {
                precondition(axLabels(control).contains(label) && axValue(control, kAXRoleAttribute) as? String == kAXButtonRole)
            }
            print("PASS cross-process AX omits Find a Tool and preserves saved order in \(scenario == .finderOffFour ? 4 : 3) columns")
            return
        }
        for title in ["Open Prompter", "Open Reminders", "Open Clock", "Open Unit Converter", "Remove Checklist"] {
            precondition(!nodes.contains { axLabels($0).contains(title) })
        }
        let configured = ["Find a Tool", "Open Calendar", "Open Checklist", "Open Quick Note", "Edit Tools"]
        let controls = nodes.filter { !axLabels($0).isDisjoint(with: configured) }
        precondition(controls.count == configured.count)
        for (node, label) in zip(controls, configured) {
            precondition(axLabels(node).contains(label) && axValue(node, kAXRoleAttribute) as? String == kAXButtonRole)
        }
        print("PASS cross-process AX exposes only configured tools and the edit action in board order")
        precondition(AXUIElementPerformAction(controls.last!, kAXPressAction as CFString) == .success)
        let editTitle = "Finish Editing Tools"
        guard let editing = waitForNativeAXTree(pid, containing: editTitle) else {
            preconditionFailure("VoiceOver could not enter Tools editing")
        }
        for title in ["Edit Calendar", "Edit Checklist", "Edit Quick Note"] {
            let menus = editing.filter { axLabels($0).contains(title) }
            precondition(menus.count == 1 && axValue(menus[0], kAXRoleAttribute) as? String == kAXMenuButtonRole)
        }
        let add = editing.filter { axLabels($0).contains("Add Tool") }
        precondition(add.count == 1 && axValue(add[0], kAXRoleAttribute) as? String == kAXButtonRole)
        let remove = editing.filter { axLabels($0).contains("Remove Checklist") }
        precondition(remove.count == 1 && axValue(remove[0], kAXRoleAttribute) as? String == kAXButtonRole)
        precondition(AXUIElementPerformAction(remove[0], kAXPressAction as CFString) == .success)
        guard let afterRemoval = waitForNativeAXTree(pid, containing: editTitle, excluding: "Edit Checklist") else {
            preconditionFailure("VoiceOver could not remove the selected tool")
        }
        precondition(afterRemoval.contains { axLabels($0).contains("Edit Calendar") })
        precondition(afterRemoval.contains { axLabels($0).contains("Edit Quick Note") })
        precondition(!afterRemoval.contains { axLabels($0).contains("Remove Checklist") })
        print("PASS cross-process AX enters Tools editing, finds each menu and directly removes only the selected tool")
    }

    private static func setFixtureLanguage(_ language: DCLanguage) {
        UserDefaults.standard.setVolatileDomain([DCLanguage.defaultsKey: language.rawValue],
                                                forName: UserDefaults.argumentDomain)
    }

    private static func toolActionLabel(_ tool: NotchShelfTool) -> String {
        tool == .copyLastColor ? DCText("최근 색상 %@ 복사", sampleColor) : DCText("%@ 열기", tool.title)
    }

    private static func waitForNativeAXTree(_ pid: pid_t, containing label: String = "Home",
                                            excluding excluded: String? = nil) -> [AXUIElement]? {
        let app = AXUIElementCreateApplication(pid)
        for _ in 0..<40 {
            if let fixture = NSRunningApplication(processIdentifier: pid),
               fixture.bundleIdentifier == Bundle.main.bundleIdentifier,
               fixture.bundleURL?.resolvingSymlinksInPath() == Bundle.main.bundleURL.resolvingSymlinksInPath(),
               let windows = axValue(app, kAXWindowsAttribute) as? [AXUIElement], windows.count == 1 {
                let nodes = axDescendants(windows[0])
                let labels = Set(nodes.flatMap { axLabels($0) })
                if labels.contains(label), excluded.map({ !labels.contains($0) }) ?? true { return nodes }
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

        let frame = NSRect(x: 0, y: 0, width: NotchShelfView.panelSize.width + 48, height: NotchShelfView.panelSize.height + 200)
        let canvas = NotchShelfPanelRoot(frame: frame)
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
        precondition(shape(in: shelfLayer) == fullShelf)
        precondition(dropLayer.animation(forKey: "notchSize") == nil && CATransform3DIsIdentity(dropLayer.transform))
        drop.setGuideVisible(false)
        checkFade(on: dropLayer, key: "notchOpacity", from: 1, to: 0)
        precondition(shape(in: dropLayer) == fullDrop && CATransform3DIsIdentity(dropLayer.transform))
        precondition(drop.hitTest(NSPoint(x: drop.frame.midX, y: drop.frame.minY + 45)) === drop)
        precondition(drop.hitTest(NSPoint(x: drop.frame.midX, y: drop.frame.minY + 94)) == nil)
        precondition(drop.hitTest(NSPoint(x: drop.frame.midX, y: drop.frame.minY + 112)) === drop)
        precondition(window.firstResponder === focused)
        print("PASS injecting Reduce Motion mid-transition removes transform animations and retains both full silhouettes and both drop targets")

        try await wait { finished }
        precondition(shape(in: shelfLayer).isEmpty)
        shelf.setExpanded(true, animated: true)
        checkFade(on: shelfLayer, key: "reducedMotion", from: 0, to: 1)
        precondition(shape(in: shelfLayer) == fullShelf)
        try await wait { shelfLayer.animation(forKey: "reducedMotion") == nil }

        contrast.set(true)
        precondition(workspace.accessibilityDisplayShouldIncreaseContrast)
        shelf.updateAccessibilityAppearance()
        drop.updateAccessibilityAppearance()
        drop.setGuideVisible(true)
        checkFade(on: dropLayer, key: "notchOpacity", from: 0, to: 1)
        precondition(shelfOutline.strokeColor?.alpha == 0.68 && (dropOutline.strokeColor?.alpha ?? 0) > 0.5)
        precondition(shape(in: shelfLayer) == fullShelf &&
                     shape(in: dropLayer) == fullDrop && CATransform3DIsIdentity(dropLayer.transform))
        precondition(window.firstResponder === focused)
        window.selectNextKeyView(nil)
        precondition((window.firstResponder as? NSView)?.accessibilityLabel() == "선반 고정")
        window.selectNextKeyView(nil)
        precondition((window.firstResponder as? NSView)?.accessibilityLabel() == "설정")
        window.selectPreviousKeyView(nil)
        precondition((window.firstResponder as? NSView)?.accessibilityLabel() == "선반 고정")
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
        try checkWidgets(in: canvas, frame: shelf.frame, output: output)
        try checkToolsBoard(in: canvas, frame: shelf.frame, output: output)
        try checkFinderVisibility(in: canvas, frame: shelf.frame)
        try checkEnglishShelf(in: canvas, shelfFrame: shelf.frame, dropFrame: drop.frame, output: output)
    }

    private static func finderFixtureState(in defaults: UserDefaults) -> NotchShelfState {
        var state = NotchShelfState(showsCodexUsage: true)
        state.tools = finderFixtureTools
        state.showsToolFinder = NotchShelfPreferences.showsToolFinder(in: defaults)
        return state
    }

    private static func checkFinderVisibility(in canvas: NSView, frame: NSRect) throws {
        let key = ProcessInfo.processInfo.environment["DC_QA_TOOL_FINDER_SUITE"]!
        let defaults = UserDefaults(suiteName: key)!
        defer { defaults.removePersistentDomain(forName: key) }
        for view in canvas.subviews where view is NotchShelfView { view.removeFromSuperview() }
        let shelf = NotchShelfView(onAction: { _ in }, onPage: { _ in })
        var catalog: ShelfCatalogKind?
        shelf.onShowCatalog = { catalog = $0 }
        canvas.addSubview(shelf)
        shelf.frame = frame
        let window = shelf.window!
        let tileLabels = finderFixtureTools.map(toolActionLabel)
        for columns in NotchShelfToolColumns.allCases {
            defaults.removeObject(forKey: NotchShelfPreferences.showsToolFinderKey)
            var state = finderFixtureState(in: defaults)
            state.toolColumns = columns
            shelf.update(state: state, page: .tools, feedback: nil, animated: false)
            shelf.setExpanded(true, animated: false)
            let finder = button("도구 찾기", in: shelf)
            let withFinder = shelf.bodySize
            let originalFrames = tileLabels.map { shelf.convert(button($0, in: shelf).bounds, from: button($0, in: shelf)) }
            let settings = button("설정", in: shelf)
            window.makeFirstResponder(settings)
            window.selectNextKeyView(nil)
            precondition(window.firstResponder === finder)
            assertToolAccessibilityOrder(["도구 찾기"] + tileLabels + ["도구 편집"], in: shelf)
            assertKeyOrder(tileLabels + ["도구 편집"], after: finder, in: shelf)

            defaults.set(false, forKey: NotchShelfPreferences.showsToolFinderKey)
            state = finderFixtureState(in: defaults)
            state.toolColumns = columns
            window.makeFirstResponder(finder)
            shelf.update(state: state, page: .tools, feedback: nil, animated: false)
            precondition(!visibleViews(in: shelf).contains { $0.accessibilityLabel() == "도구 찾기" })
            precondition(window.firstResponder === button("도구", in: shelf))
            precondition(shelf.bodySize == NSSize(width: withFinder.width, height: withFinder.height - 37))
            let tiles = tileLabels.map { button($0, in: shelf) }
            let frames = tiles.map { shelf.convert($0.bounds, from: $0) }
            precondition(zip(originalFrames, frames).allSatisfy { $0.offsetBy(dx: 0, dy: 37) == $1 })
            precondition(frames[columns.rawValue - 1].minY == frames[0].minY &&
                         frames[columns.rawValue].maxY < frames[0].minY)
            assertToolAccessibilityOrder(tileLabels + ["도구 편집"], in: shelf)
            assertKeyOrder(tileLabels + ["도구 편집"], after: settings, in: shelf)
            print("PASS Find a Tool defaults on, reflows the \(columns.rawValue)-column board by 37 points when hidden, and preserves accessibility and forward and reverse Tab order")
        }
        precondition(defaults.synchronize())
        let restart = Process()
        restart.executableURL = Bundle.main.executableURL
        restart.arguments = ["--read-finder-preference", key]
        try restart.run()
        restart.waitUntilExit()
        precondition(restart.terminationStatus == 0)
        var empty = finderFixtureState(in: defaults)
        empty.tools = []
        shelf.update(state: empty, page: .tools, feedback: nil, animated: false)
        let add = button("도구 추가", in: shelf)
        assertToolAccessibilityOrder(["도구 추가"], in: shelf)
        assertKeyOrder(["도구 추가"], after: button("설정", in: shelf), in: shelf)
        add.performClick(nil)
        precondition(catalog == .tools)
        print("PASS a fresh process restores the hidden finder and the empty board opens the Add Tool catalog")
    }

    private static func assertToolAccessibilityOrder(_ expected: [String], in shelf: NotchShelfView) {
        let board = visibleViews(in: shelf).compactMap { $0 as? NotchShelfTools }.first!
        let controls = board.subviews.compactMap { $0 as? ShelfControl }.filter { !$0.isHiddenOrHasHiddenAncestor }
        let labels = controls.compactMap { $0.accessibilityLabel() }
        precondition(labels == expected, "Unexpected Tools accessibility order: \(labels), expected \(expected)")
    }

    private static func assertKeyOrder(_ labels: [String], after start: NSButton, in shelf: NotchShelfView) {
        let window = shelf.window!
        window.makeFirstResponder(start)
        for label in labels {
            window.selectNextKeyView(nil)
            precondition(window.firstResponder === button(label, in: shelf))
        }
        for label in labels.dropLast().reversed() {
            window.selectPreviousKeyView(nil)
            precondition(window.firstResponder === button(label, in: shelf))
        }
        window.selectPreviousKeyView(nil)
        precondition(window.firstResponder === start)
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
        precondition(actions.last == .openUsageDetails([.codex, .claude, .antigravity]))
        let usageShape = shape(in: shelf.layer!)
        precondition(fileShape.maxY == usageShape.maxY && fileShape.midX == usageShape.midX)
        precondition(fileShape.height < usageShape.height && fileShape.width == usageShape.width)
        try capture(canvas, named: "notch-v4-usage", in: output)

        state.density = .compact
        state.tools = [.unitConverter, .colorPicker]
        state.accent = .purple
        state.theme = .light
        shelf.update(state: state, page: selected, feedback: nil, animated: false)
        shelf.focusFirstControl()
        let tools = button("도구", in: shelf)
        precondition(window.firstResponder === tools && (tools.accessibilityValue() as? NSNumber)?.intValue == 1)
        button("단위 변환 열기", in: shelf).performClick(nil)
        button("화면 색상 추출 열기", in: shelf).performClick(nil)
        precondition(actions.suffix(2) == [.convertUnits, .sampleColor])
        precondition(button("화면 색상 추출 열기", in: shelf).frame.minX > button("단위 변환 열기", in: shelf).frame.minX)
        precondition(!visibleViews(in: shelf).contains { $0.accessibilityLabel() == "빠른 메모 열기" })
        precondition(!visibleViews(in: shelf).contains { $0.accessibilityLabel() == "보관함 체크리스트 열기" })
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

    private static func chooseMenuItem(_ title: String, of button: NSButton, shelf: NotchShelfView) {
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
            let item = menu.indexOfItem(withTitle: title)
            precondition(item >= 0)
            menu.performActionForItem(at: item)
            inspected = true
        }
        button.performClick(nil)
        precondition(inspected && !shelf.tracksToolMenu)
    }

    private static func checkWidgets(in canvas: NSView, frame: NSRect, output: URL) throws {
        for view in canvas.subviews where view is NotchShelfView { view.removeFromSuperview() }
        var actions: [NotchShelfAction] = []
        let shelf = NotchShelfView(onAction: { actions.append($0) }, onPage: { _ in })
        var requestedCatalog: ShelfCatalogKind?
        shelf.onShowCatalog = { requestedCatalog = $0 }
        canvas.addSubview(shelf)
        shelf.frame = frame
        var state = NotchShelfState(showsClaude: true, trayCount: 2)
        var standalone = NotchShelfState()
        standalone.connectedProviders = [.claude]
        standalone.claude = .ready(limits: [.init(period: "주간", remaining: 79)], isStale: false)
        standalone.widgets = [.aiUsage]
        standalone.tools = [.aiUsage]
        for override in [nil, false, true] as [Bool?] {
            standalone.usageTabOverride = override
            precondition(standalone.pages.contains(.codex) == (override == true))
            precondition(standalone.visibleWidgets == [.aiUsage] && standalone.visibleTools == [.aiUsage])
            precondition(standalone.usageWidgetSummary.title.contains("79") && standalone.usageWidgetSummary.subtitle == "Claude · 주간")
        }
        standalone.usageTabOverride = false
        standalone.showsClaude = true
        standalone.widgetContent[.aiUsage] = standalone.usageWidgetSummary
        let newYork = ShelfWorldClock(zoneIdentifier: "America/New_York")!
        let seoulClock = ShelfWorldClock(zoneIdentifier: "Asia/Seoul")!
        let instant = ISO8601DateFormatter().date(from: "2026-11-24T18:30:00Z")!
        var fixtureCalendar = Calendar(identifier: .gregorian)
        fixtureCalendar.timeZone = seoulClock.timeZone
        standalone.widgets = [.weather, .aiUsage, .worldClock(seoulClock), .worldClock(newYork)]
        standalone.widgetContent[.weather] = .init(title: "12°C", subtitle: "구름 조금", caption: "내 위치", symbol: "cloud.sun")
        for clock in [seoulClock, newYork] {
            standalone.widgetContent[.worldClock(clock)] = .worldClock(clock, now: instant, calendar: fixtureCalendar)
        }
        shelf.update(state: standalone, page: .dashboard, feedback: nil, animated: false)
        shelf.setExpanded(true, animated: false)
        let content = shelf.bodySize
        let crop = NSRect(x: shelf.bounds.midX - content.width / 2, y: shelf.bounds.maxY - content.height,
                          width: content.width, height: content.height)
        try capture(shelf, named: "home-independent-widgets-ko", in: output, rect: crop)
        button("AI 사용량 위젯", in: shelf).performClick(nil)
        precondition(actions.last == .openUsageSummary)
        shelf.update(state: standalone, page: .tools, feedback: nil, animated: false)
        button("AI 사용량 열기", in: shelf).performClick(nil)
        precondition(actions.suffix(2) == [.openUsageSummary, .openUsageSummary] && !standalone.pages.contains(.codex))
        standalone.connectedProviders = []
        precondition(standalone.availableWidgets.contains(.aiUsage) && standalone.usageWidgetSummary.title == "서비스 연결")
        standalone.usageTabOverride = nil
        precondition(standalone.pages.contains(.codex))
        actions.removeAll()
        state.widgets.insert(.packingList, at: 1) // Hidden experiment keeps its saved position.
        var seoul = Calendar(identifier: .gregorian)
        seoul.timeZone = TimeZone(identifier: "Asia/Seoul")!
        let sampleDate = seoul.date(from: DateComponents(year: 2026, month: 11, day: 24, hour: 13, minute: 43))!
        let eventTime = "오후 2:00"
        state.widgetContent[.agenda] = .calendar(now: sampleDate, summary: .event(title: "프로젝트 합성 일정", timing: eventTime),
                                                 calendar: seoul)
        state.widgetContent[.date] = .date(now: sampleDate, calendar: seoul)
        state.widgetContent[.clock] = .clock(now: sampleDate, calendar: seoul, hourCycle: .zeroToEleven)
        state.widgetContent[.quickNote] = .init(title: "합성 메모")
        state.widgetContent[.reminders] = .init(title: "미완료 2개", subtitle: "합성 알림")
        shelf.update(state: state, page: .dashboard, feedback: nil, animated: false)
        shelf.setExpanded(true, animated: false)
        shelf.focusFirstControl()
        guard let window = shelf.window else { preconditionFailure("Missing dashboard window") }
        precondition((window.firstResponder as? NSButton)?.accessibilityLabel() == "홈")
        precondition(!state.visibleWidgets.contains(.packingList))
        let calendar = button("캘린더 위젯", in: shelf)
        let tray = button("보관함 위젯", in: shelf)
        let note = button("빠른 메모 위젯", in: shelf)
        checkCalendarTile(calendar, weekday: "화요일", event: "프로젝트 합성 일정", timing: "오후 2:00")
        precondition(calendar.accessibilityValue() as? String == "11월 24일 화요일 · 프로젝트 합성 일정 · 오후 2:00")
        precondition(calendar.frame.minX < tray.frame.minX && calendar.frame.maxY == tray.frame.maxY)
        precondition(note.frame.minX == calendar.frame.minX && note.frame.maxY < calendar.frame.maxY)
        calendar.performClick(nil)
        tray.performClick(nil)
        precondition(actions == [.openCalendar, .openTray])
        try capture(canvas, named: "notch-dashboard-korean", in: output)

        let calendarFrame = calendar.frame
        button("위젯 편집", in: shelf).performClick(nil)
        precondition(calendar.accessibilityRole() == .menuButton && calendar.frame == calendarFrame)
        calendar.keyDown(with: keyEvent("\u{F703}", code: 124, window: window))
        let reordered: [NotchShelfWidget] = [.tray, .packingList, .agenda, .quickNote, .reminders]
        precondition(actions.last == .setWidgets(reordered))
        state.widgets = reordered
        shelf.update(state: state, page: .dashboard, feedback: nil, animated: false)
        dragTile(tray, to: windowCenter(of: note), in: window) {
            precondition(shelf.tracksToolMenu && note.layer?.borderWidth == 2)
        }
        let dragged: [NotchShelfWidget] = [.agenda, .packingList, .quickNote, .tray, .reminders]
        precondition(actions.last == .setWidgets(dragged))
        state.widgets = dragged
        shelf.update(state: state, page: .dashboard, feedback: nil, animated: false)
        try capture(canvas, named: "notch-dashboard-add-korean", in: output)
        button("위젯 추가", in: shelf).performClick(nil)
        precondition(requestedCatalog == .widgets)
        chooseMenuItem("위젯 제거", of: calendar, shelf: shelf)
        precondition(actions.last == .setWidgets(dragged.filter { $0 != .agenda }))
        let directRemove = button("빠른 메모 위젯 제거", in: shelf)
        window.makeFirstResponder(directRemove)
        directRemove.performClick(nil)
        precondition(actions.last == .setWidgets(dragged.filter { $0 != .quickNote }) && window.firstResponder === tray)
        precondition(NotchShelfPreferences.decodeWidgets("") == [])
        precondition(NotchShelfPreferences.decodeWidgets("tray,bogus,tray,agenda") == [.tray, .agenda])
        precondition(NotchShelfPreferences.decodeWidgets(nil) == NotchShelfWidget.defaultWidgets)
        state.showsPackingList = true
        state.widgets = NotchShelfWidget.allCases
        shelf.update(state: state, page: .dashboard, feedback: nil, animated: false)
        precondition(shelf.bodySize.height <= NotchShelfView.panelSize.height - NotchDropGeometry.shelfFeedbackHeight)
        try capture(canvas, named: "notch-dashboard-edit-korean", in: output)
        state.widgets = [.agenda, .tray, .quickNote, .reminders, .weather, .date, .clock]
        shelf.update(state: state, page: .dashboard, feedback: nil, animated: false)
        let twoColumns = shelf.bodySize
        state.homeColumns = .three
        shelf.update(state: state, page: .dashboard, feedback: nil, animated: false)
        precondition(shelf.bodySize.width == 480 && shelf.bodySize.height < twoColumns.height)
        precondition(calendar.frame.maxY == note.frame.maxY && note.frame.minX > tray.frame.minX)
        let clock = button("시계 위젯", in: shelf)
        calendar.keyDown(with: keyEvent("\u{F701}", code: 125, window: window))
        precondition(actions.last == .setWidgets([.tray, .quickNote, .reminders, .agenda, .weather, .date, .clock]))
        let emptySlot = clock.superview!.convert(NSPoint(x: note.frame.midX, y: clock.frame.midY), to: nil)
        dragTile(calendar, to: emptySlot, in: window) { precondition(clock.layer?.borderWidth == 2) }
        precondition(actions.last == .setWidgets([.tray, .quickNote, .reminders, .weather, .date, .clock, .agenda]))
        let date = button("날짜 위젯", in: shelf)
        precondition((calendar.accessibilityValue() as? String)?.contains("11월 24일 화요일") == true)
        precondition((date.accessibilityValue() as? String)?.contains("11월 24일 · 화요일") == true)
        let calendarLabels = calendar.subviews.compactMap { $0 as? NSTextField }
        let dateAndTime = [eventTime, "화요일", "24"].map { title in calendarLabels.first { $0.stringValue == title }! }
        for density in NotchShelfDensity.allCases {
            state.density = density
            shelf.update(state: state, page: .dashboard, feedback: nil, animated: false)
            canvas.layoutSubtreeIfNeeded()
            for label in dateAndTime {
                precondition(label.frame.width >= label.fittingSize.width,
                             "\(label.stringValue) needs \(label.fittingSize.width) pt, has \(label.frame.width) in \(density).")
            }
            let suffix = density == .compact ? "-compact" : ""
            try capture(canvas, named: "notch-dashboard-three-columns\(suffix)-ko", in: output)
        }
        print("PASS dashboard uses real widget text, add/remove, local widget drag, keyboard reorder and hidden widget placement")
    }

    private static func checkToolsBoard(in canvas: NSView, frame: NSRect, output: URL) throws {
        let key = ProcessInfo.processInfo.environment["DC_QA_TOOL_BOARD_SUITE"]!
        let defaults = UserDefaults(suiteName: key)!
        defer { defaults.removePersistentDomain(forName: key) }
        precondition(NotchShelfPreferences.tools(in: defaults) == NotchShelfTool.defaultTools)
        defaults.set("quickNote,packingList,prompter,unknown,quickNote", forKey: NotchShelfPreferences.favoritesKey)
        precondition(NotchShelfPreferences.tools(in: defaults) == [.quickNote, .packingList, .prompter])
        defaults.set("", forKey: NotchShelfPreferences.toolsKey)
        precondition(NotchShelfPreferences.tools(in: defaults).isEmpty)
        defaults.removeObject(forKey: NotchShelfPreferences.toolsKey)
        precondition(NotchShelfPreferences.homeColumns(in: defaults) == .two)
        precondition(NotchShelfPreferences.toolColumns(in: defaults) == .three)
        defaults.set(3, forKey: NotchShelfPreferences.homeColumnsKey)
        defaults.set(4, forKey: NotchShelfPreferences.toolColumnsKey)
        precondition(NotchShelfPreferences.homeColumns(in: defaults) == .three)
        precondition(NotchShelfPreferences.toolColumns(in: defaults) == .four)
        defaults.set(99, forKey: NotchShelfPreferences.homeColumnsKey)
        defaults.set(-1, forKey: NotchShelfPreferences.toolColumnsKey)
        precondition(NotchShelfPreferences.homeColumns(in: defaults) == .two)
        precondition(NotchShelfPreferences.toolColumns(in: defaults) == .three)

        for view in canvas.subviews where view is NotchShelfView { view.removeFromSuperview() }
        var actions: [NotchShelfAction] = []
        let shelf = NotchShelfView(onAction: { actions.append($0) }, onPage: { _ in })
        var requestedCatalog: ShelfCatalogKind?
        shelf.onShowCatalog = { requestedCatalog = $0 }
        canvas.addSubview(shelf)
        shelf.frame = frame
        var state = NotchShelfState(showsCodexUsage: true)
        shelf.update(state: state, page: .tools, feedback: nil, animated: false)
        shelf.setExpanded(true, animated: false)
        let first = button("빠른 메모 열기", in: shelf)
        let second = button("프롬프터 열기", in: shelf)
        let third = button("체크리스트 열기", in: shelf)
        precondition(first.frame.minY == second.frame.minY && second.frame.minY == third.frame.minY)
        precondition(first.frame.maxX < second.frame.minX && second.frame.maxX < third.frame.minX)
        precondition(first.frame.size == second.frame.size && second.frame.size == third.frame.size)
        precondition(!visibleViews(in: shelf).contains { $0.accessibilityLabel() == "시계 열기" })
        let finder = button("도구 찾기", in: shelf)
        precondition(finder.frame.minY > first.frame.maxY && finder.frame.maxX == third.frame.maxX)
        finder.performClick(nil)
        precondition(requestedCatalog == .toolFinder && actions.isEmpty)
        precondition(shelf.bodySize == NSSize(width: 380, height: 197))
        try capture(canvas, named: "notch-tools-board-korean", in: output)

        state.tools += [.map]
        precondition(!state.availableTools.contains(.map) && !state.visibleTools.contains(.map))
        state.showsMap = true
        shelf.update(state: state, page: .tools, feedback: nil, animated: false)
        button("지도 열기", in: shelf).performClick(nil)
        precondition(actions.last == .openShelfMap)
        state.showsMap = false

        state.tools = NotchShelfPreferences.tools(in: defaults)
        shelf.update(state: state, page: .tools, feedback: nil, animated: false)
        button("도구 편집", in: shelf).performClick(nil)
        guard let window = shelf.window else { preconditionFailure("Missing tools fixture window") }
        let note = button("빠른 메모 편집", in: shelf)
        precondition(note.accessibilityRole() == .menuButton)
        note.keyDown(with: keyEvent("\u{F703}", code: 124, window: window))
        let reordered: [NotchShelfTool] = [.prompter, .packingList, .quickNote]
        precondition(actions.last == .setTools(reordered))
        defaults.set(NotchShelfPreferences.encodeTools(reordered), forKey: NotchShelfPreferences.toolsKey)
        state.tools = NotchShelfPreferences.tools(in: defaults)
        shelf.update(state: state, page: .tools, feedback: nil, animated: false)
        button("도구 추가", in: shelf).performClick(nil)
        precondition(requestedCatalog == .tools)
        state.tools = reordered + [.clock]
        shelf.update(state: state, page: .tools, feedback: nil, animated: false)
        try capture(canvas, named: "notch-tools-board-edit-korean", in: output)

        let board = visibleViews(in: shelf).compactMap { $0 as? NotchShelfTools }.first!
        let clock = button("시계 편집", in: shelf)
        dragTile(clock, to: windowCenter(of: note), in: window) {
            precondition(shelf.tracksToolMenu && note.layer?.borderWidth == 2)
        }
        let dragged: [NotchShelfTool] = [.prompter, .packingList, .clock, .quickNote]
        precondition(actions.last == .setTools(dragged))
        state.tools = dragged
        shelf.update(state: state, page: .tools, feedback: nil, animated: false)
        chooseMenuItem("도구 제거", of: note, shelf: shelf)
        precondition(actions.last == .setTools(reordered.filter { $0 != .quickNote } + [.clock]))
        let remove = button("시계 도구 제거", in: shelf)
        let hitPoint = remove.convert(NSPoint(x: remove.bounds.midX, y: remove.bounds.midY), to: board.superview)
        precondition(board.hitTest(hitPoint) === remove)
        window.makeFirstResponder(remove)
        remove.performClick(nil)
        precondition(actions.last == .setTools(dragged.filter { $0 != .clock }))
        precondition(window.firstResponder === note)

        state.tools = [.quickNote, .prompter, .checklist, .clock, .calendar, .colorPicker]
        shelf.update(state: state, page: .tools, feedback: nil, animated: false)
        let last = button("화면 색상 추출 편집", in: shelf)
        precondition(last.frame.minX == third.frame.minX && last.frame.maxY < third.frame.minY)
        precondition(last.frame.size == third.frame.size && last.frame.minY == button("시계 편집", in: shelf).frame.minY)
        precondition(shelf.bodySize == NSSize(width: 380, height: 272))
        note.keyDown(with: keyEvent("\u{F701}", code: 125, window: window))
        precondition(actions.last == .setTools([.prompter, .checklist, .clock, .quickNote, .calendar, .colorPicker]))
        try capture(canvas, named: "notch-tools-board-six-edit-korean", in: output)
        state.density = .compact
        shelf.update(state: state, page: .tools, feedback: nil, animated: false)
        precondition(shelf.bodySize == NSSize(width: 350, height: 257))
        try capture(canvas, named: "notch-tools-board-six-compact-edit-korean", in: output)

        state.density = .comfortable
        let sevenTools = state.tools + [.mirror]
        state.tools = sevenTools
        shelf.update(state: state, page: .tools, feedback: nil, animated: false)
        let seventh = button("거울 편집", in: shelf)
        precondition(seventh.frame.minX == note.frame.minX && seventh.frame.maxY < last.frame.minY)
        let prompter = button("프롬프터 편집", in: shelf)
        let beforeOutsideDrop = actions.count
        dragTile(note, to: .zero, in: window) { precondition(shelf.tracksToolMenu) }
        precondition(actions.count == beforeOutsideDrop && !shelf.tracksToolMenu)
        dragTile(note, to: windowCenter(of: prompter), in: window) {
            precondition(shelf.tracksToolMenu && prompter.layer?.borderWidth == 2)
        }
        var expected: [NotchShelfTool] = [.prompter, .quickNote, .checklist, .clock, .calendar, .colorPicker, .mirror]
        precondition(actions.last == .setTools(expected))
        state.tools = expected
        shelf.update(state: state, page: .tools, feedback: nil, animated: false)
        let lastSlot = board.convert(NSPoint(x: board.bounds.midX, y: seventh.frame.midY), to: nil)
        dragTile(prompter, to: lastSlot, in: window) {
            precondition(shelf.tracksToolMenu && seventh.layer?.borderWidth == 2)
        }
        expected = Array(expected.dropFirst()) + expected.prefix(1)
        precondition(actions.last == .setTools(expected) && !shelf.tracksToolMenu)
        defaults.set(NotchShelfPreferences.encodeTools(expected), forKey: NotchShelfPreferences.toolsKey)
        precondition(defaults.synchronize())
        let restart = Process()
        restart.executableURL = Bundle.main.executableURL
        restart.arguments = ["--read-tool-order", key, expected.map(\.rawValue).joined(separator: ",")]
        try restart.run()
        restart.waitUntilExit()
        precondition(restart.terminationStatus == 0)
        state.tools = NotchShelfPreferences.tools(in: defaults)
        shelf.update(state: state, page: .tools, feedback: nil, animated: false)
        window.makeFirstResponder(button("설정", in: shelf))
        window.selectNextKeyView(nil)
        precondition(window.firstResponder === finder)
        for tool in expected {
            window.selectNextKeyView(nil)
            precondition((window.firstResponder as? NSView)?.accessibilityLabel() == DCText("%@ 편집", tool.title))
            window.selectNextKeyView(nil)
            precondition((window.firstResponder as? NSView)?.accessibilityLabel() == DCText("%@ 도구 제거", tool.title))
        }
        print("PASS offscreen NSWindow pointer drag reorders adjacent and last slots, cancels outside the board, and restores the saved order in a fresh process")

        let threeColumns = shelf.bodySize
        state.toolColumns = .four
        shelf.update(state: state, page: .tools, feedback: nil, animated: false)
        precondition(shelf.bodySize.width == 440 && shelf.bodySize.height < threeColumns.height)
        let fourth = button(DCText("%@ 편집", expected[3].title), in: shelf)
        let fifth = button(DCText("%@ 편집", expected[4].title), in: shelf)
        let firstWide = button(DCText("%@ 편집", expected[0].title), in: shelf)
        precondition(fourth.frame.maxY == firstWide.frame.maxY && fifth.frame.minX == firstWide.frame.minX)
        firstWide.keyDown(with: keyEvent("\u{F701}", code: 125, window: window))
        precondition(actions.last == .setTools(Array(expected[1...4]) + [expected[0]] + expected.dropFirst(5)))
        let lastWide = button(DCText("%@ 편집", expected.last!.title), in: shelf)
        let emptyWideSlot = board.convert(NSPoint(x: fourth.frame.midX, y: lastWide.frame.midY), to: nil)
        dragTile(firstWide, to: emptyWideSlot, in: window) { precondition(lastWide.layer?.borderWidth == 2) }
        precondition(actions.last == .setTools(Array(expected.dropFirst()) + expected.prefix(1)))
        try capture(canvas, named: "notch-tools-four-columns-ko", in: output)
        state.toolColumns = .three

        defaults.set(NotchShelfPreferences.encodeTools(completeToolList + [.calendar]), forKey: NotchShelfPreferences.toolsKey)
        state.tools = NotchShelfPreferences.tools(in: defaults)
        state.showsPackingList = true
        state.showsMap = true
        state.showsAskAI = true
        state.lastSampledColor = sampleColor
        precondition(state.tools == completeToolList && state.visibleTools == completeToolList)
        shelf.update(state: state, page: .tools, feedback: nil, animated: false)
        _ = button("도구 추가", in: shelf)
        button("도구 편집 완료", in: shelf).performClick(nil)
        let geometry = NotchDropGeometry.current()!
        for density in NotchShelfDensity.allCases {
            state.density = density
            shelf.update(state: state, page: .tools, feedback: "샘플", animated: false)
            let frame = geometry.shelfFrame(showsFeedback: true, size: shelf.bodySize)
            precondition(frame.maxY == geometry.shelfTop && geometry.fitsShelf(frame))
            precondition(frame.height <= NotchShelfView.panelSize.height)
            for tool in completeToolList {
                let tile = button(toolActionLabel(tool), in: shelf)
                let center = tile.convert(NSPoint(x: tile.bounds.midX, y: tile.bounds.midY), to: shelf)
                precondition(shelf.containsPresentedPoint(center))
            }
        }
        state.density = .comfortable
        shelf.update(state: state, page: .tools, feedback: nil, animated: false)
        window.makeFirstResponder(button("설정", in: shelf))
        for title in ["도구 찾기"] + completeToolList.map(toolActionLabel) + ["도구 편집", "홈"] {
            window.selectNextKeyView(nil)
            precondition((window.firstResponder as? NSView)?.accessibilityLabel() == title)
        }
        try capture(canvas, named: "notch-tools-board-all-korean", in: output)
        print("PASS the seventh tool can be added, all \(completeToolList.count) persist, and both densities retain screen clearance, hit targets and keyboard order")

        button("도구 편집", in: shelf).performClick(nil)
        state.tools = []
        shelf.update(state: state, page: .tools, feedback: nil, animated: false)
        button("도구 편집 완료", in: shelf).performClick(nil)
        precondition(visibleViews(in: shelf).compactMap { ($0 as? NSTextField)?.stringValue }.contains("표시할 도구가 없습니다."))
        button("도구 찾기", in: shelf).performClick(nil)
        precondition(requestedCatalog == .toolFinder)
        _ = button("도구 추가", in: shelf)
        precondition(!visibleViews(in: shelf).contains { $0.accessibilityLabel() == "도구 편집" })
        try capture(canvas, named: "notch-tools-board-empty-korean", in: output)
        print("PASS compact tool board migrates legacy order, persists explicit empty, and supports keyboard/menu/drag editing")
    }

    private static func checkEnglishShelf(in canvas: NSView, shelfFrame: NSRect, dropFrame: NSRect,
                                          output: URL) throws {
        setFixtureLanguage(.english)
        defer { setFixtureLanguage(.korean) }
        for view in canvas.subviews { view.removeFromSuperview() }

        var chosenAction: NotchShelfAction?
        let shelf = NotchShelfView(onAction: { chosenAction = $0 }, onPage: { _ in })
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
        var music = state
        music.tools = [.music]
        shelf.update(state: music, page: .tools, feedback: nil, animated: false)
        button("Edit Tools", in: shelf).performClick(nil)
        let finishTools = button("Finish Editing Tools", in: shelf)
        precondition(visibleViews(in: finishTools).compactMap { ($0 as? NSTextField)?.stringValue }.contains("Done"))
        for player in ShelfMusicPlayer.allCases {
            chooseMenuItem(player.title, of: button("Edit Music", in: shelf), shelf: shelf)
            precondition(chosenAction == .setMusicPlayer(player))
            music.musicPlayer = player
            shelf.update(state: music, page: .tools, feedback: nil, animated: false)
            precondition(button("Edit Music", in: shelf).accessibilityValue() as? String == player.title)
        }
        finishTools.performClick(nil)
        button("Open Music", in: shelf).performClick(nil)
        precondition(chosenAction == .openMusic)
        shelf.update(state: state, page: .dashboard, feedback: nil, animated: false)
        button("Edit Widgets", in: shelf).performClick(nil)
        let finishWidgets = button("Finish Editing Widgets", in: shelf)
        precondition(visibleViews(in: finishWidgets).compactMap { ($0 as? NSTextField)?.stringValue }.contains("Done"))
        finishWidgets.performClick(nil)
        shelf.update(state: state, page: .tray, feedback: nil, animated: false)
        print("PASS English Done in both editors and checked Music provider selection")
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
        let usageTab = button("AI Usage", in: shelf)
        let pin = button("Keep Shelf Open", in: shelf)
        let settings = button("Settings", in: shelf)
        precondition(usageTab.frame.width >= usageTab.attributedTitle.size().width + 6)
        precondition(pin.frame.width >= 27 && settings.frame.width >= 27 &&
                     pin.frame.maxX < settings.frame.minX)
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
        _ = button("Open Quick Note", in: shelf)
        _ = button("Edit Tools", in: shelf)
        precondition(!visibleViews(in: shelf).contains { $0.accessibilityLabel() == "Open Clock" })
        try capture(canvas, named: "notch-v4-tools-english", in: output)
        var compactTools = state
        compactTools.density = .compact
        compactTools.theme = .light
        compactTools.showsPackingList = true
        compactTools.tools = [.quickNote, .unitConverter, .packingList, .prompter, .mirror, .checklist]
        shelf.update(state: compactTools, page: .tools, feedback: nil, animated: false)
        try capture(canvas, named: "notch-tools-board-compact-light-english", in: output)
        limits.widgets = [.agenda, .tray, .quickNote, .reminders]
        limits.theme = .light
        limits.widgetContent[.agenda] = calendarFixture(.event(title: "Sample planning session", timing: "2:00 PM"))
        limits.widgetContent[.quickNote] = .init(title: "Heading for the next draft")
        limits.widgetContent[.reminders] = .init(title: "2 incomplete", subtitle: "Sample reminder")
        shelf.update(state: limits, page: .dashboard, feedback: nil, animated: false)
        _ = button("Home", in: shelf)
        let calendar = button("Calendar Widget", in: shelf)
        checkCalendarTile(calendar, weekday: "TUE", event: "Sample planning session", timing: "2:00 PM")
        precondition(calendar.accessibilityValue() as? String == "Tuesday, November 24 · Sample planning session · 2:00 PM")
        try capture(canvas, named: "notch-dashboard-english", in: output)
        shelf.setPinned(true)
        precondition((pin.accessibilityValue() as? NSNumber)?.intValue == 1)
        try capture(canvas, named: "notch-dashboard-pinned-english", in: output)
        for (summary, text): (NotchShelfWidgetContent.CalendarSummary, String) in [
            (.notConnected, "Not connected"),
            (.needsPermission, "Access needed"),
            (.restricted, "Access restricted"),
            (.checking, "Checking events…"),
            (.failed, "Couldn’t load events"),
            (.finished, "No more events today"),
            (.noEvents, "No events today"),
        ] {
            limits.widgetContent[.agenda] = calendarFixture(summary)
            shelf.update(state: limits, page: .dashboard, feedback: nil, animated: false)
            checkCalendarTile(calendar, weekday: "TUE", event: text, timing: nil)
            precondition(calendar.accessibilityValue() as? String == "Tuesday, November 24 · \(text)")
        }
        try capture(canvas, named: "notch-dashboard-calendar-empty-english", in: output)
        print("PASS Calendar tile keeps its date and native control when switching between event, access, and empty states")
        print("PASS compact English header fits four tabs, the pin and Settings")
        print("PASS English shelf and drop-guide text, VoiceOver labels, singular file count, and real usage periods")
    }

    private static func calendarFixture(_ summary: NotchShelfWidgetContent.CalendarSummary) -> NotchShelfWidgetContent {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Seoul")!
        let date = calendar.date(from: DateComponents(year: 2026, month: 11, day: 24, hour: 13))!
        let locale = Locale(identifier: DCLanguage.current.languageCode == "ko" ? "ko_KR" : "en_US")
        return .calendar(now: date, summary: summary, locale: locale, calendar: calendar)
    }

    private static func checkCalendarTile(_ tile: NSButton, weekday: String, event: String, timing: String?) {
        tile.layoutSubtreeIfNeeded()
        let labels = tile.subviews.compactMap { $0 as? NSTextField }.filter { !$0.isHidden }
        guard let weekdayLabel = labels.first(where: { $0.stringValue == weekday }),
              let dayLabel = labels.first(where: { $0.stringValue == "24" }),
              let eventLabel = labels.first(where: { $0.stringValue == event }) else {
            preconditionFailure("Calendar labels did not show the synthetic date and summary")
        }
        precondition(dayLabel.font?.pointSize == 28 && dayLabel.frame.maxX < eventLabel.frame.minX)
        precondition(dayLabel.frame.width >= dayLabel.fittingSize.width && dayLabel.frame.height >= dayLabel.fittingSize.height)
        precondition(tile.isFlipped ? weekdayLabel.frame.midY < dayLabel.frame.midY : weekdayLabel.frame.midY > dayLabel.frame.midY)
        precondition(labels.allSatisfy { tile.bounds.contains($0.frame) && !$0.isAccessibilityElement() })
        precondition(labels.count == (timing == nil ? 3 : 4) && eventLabel.maximumNumberOfLines == 2)
        if let timing { precondition(labels.contains { $0.stringValue == timing }) }
        tile.effectiveAppearance.performAsCurrentDrawingAppearance {
            guard let ink = weekdayLabel.textColor?.usingColorSpace(.sRGB) else { preconditionFailure("Missing date color") }
            precondition(ink.redComponent > 1.5 * max(ink.greenComponent, ink.blueComponent))
        }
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

    private static func windowCenter(of view: NSView) -> NSPoint {
        view.convert(NSPoint(x: view.bounds.midX, y: view.bounds.midY), to: nil)
    }

    private static func dragTile(_ tile: NSButton, to finish: NSPoint, in window: NSWindow, duringDrag: () -> Void) {
        let start = windowCenter(of: tile)
        let root = window.contentView!
        precondition(root.hitTest(root.convert(start, from: nil)) === tile, "Edit hit-testing must route to the actual tile")
        let steps: [(NSEvent.EventType, NSPoint)] = [(.leftMouseDown, start), (.leftMouseDragged, finish), (.leftMouseUp, finish)]
        for (type, position) in steps {
            let event = NSEvent.mouseEvent(with: type, location: position, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                           windowNumber: window.windowNumber, context: nil, eventNumber: 1, clickCount: 1,
                                           pressure: type == .leftMouseUp ? 0 : 1)!
            window.sendEvent(event)
            if type == .leftMouseDragged {
                precondition(tile.layer?.opacity == 0.66, "The pressed tile must follow the pointer before the drop")
                duringDrag()
            }
        }
        precondition(tile.layer?.opacity == 1)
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
    private static func capture(_ view: NSView, named name: String, in output: URL, rect: NSRect? = nil) throws -> NSBitmapImageRep {
        view.layoutSubtreeIfNeeded()
        view.displayIfNeeded()
        CATransaction.flush()
        let bounds = rect ?? view.bounds
        let bitmap = view.bitmapImageRepForCachingDisplay(in: bounds)!
        view.cacheDisplay(in: bounds, to: bitmap)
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
