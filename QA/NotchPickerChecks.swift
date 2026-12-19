import AppKit
import ObjectiveC
import QuartzCore
import SwiftUI

@MainActor
private final class MountResizeView: NSView {
    var onAttach: (() -> Void)?

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window != nil { onAttach?() }
    }
}

private struct SeededReminders: ShelfAgendaSource {
    let items: [ShelfAgendaReminder]

    func permission(for kind: AgendaKind) -> ShelfAgendaPermission { .granted }
    func requestFullAccess(for kind: AgendaKind) async throws -> Bool { true }
    func events(in interval: DateInterval) async throws -> [ShelfAgendaEvent] { [] }
    func incompleteReminders(calendar: Calendar) async throws -> [ShelfAgendaReminder] { items }
    func completeReminder(_ id: String) throws { preconditionFailure("Sizing must not edit reminders") }
}

@main
@MainActor
enum NotchPickerChecks {
    static let initialSizesOnly = CommandLine.arguments.contains("--initial-sizes")
    static var expandedSystemSurface = false
    static var systemIndicatorVisible = false
    static var fixtureNativeIslandControl = false
    static var reducesMotion = false
    static var inlineClockOverride: TimeInterval?
    static func inlineClock() -> TimeInterval { inlineClockOverride ?? CACurrentMediaTime() }
    static var keyboardAppIsActive = true
    private static var defersActivationForHaptics = false
    static var fixtureMouse = NSPoint.zero
    static var fixtureLeft = false
    static var fixtureOption = false
    static var fixtureScreenRemoved = false
    static var fixtureNotchless = false
    static var fixtureScreenOffset: CGFloat = 10_000
    static var frontmostApplication: NSRunningApplication?
    static var keyWindow: NSWindow?
    private static var activationRequests = 0
    private static var restorationRequests = 0
    private static var restoredApplication: NSRunningApplication?

    static func requestActivation() {
        activationRequests += 1
        guard !defersActivationForHaptics else { return }
        frontmostApplication = .current
        keyboardAppIsActive = true
    }

    static func restoreApplication(_ previous: NSRunningApplication) {
        restorationRequests += 1
        restoredApplication = previous
        frontmostApplication = previous
        keyboardAppIsActive = false
    }

    static func main() {
        let prefix = "kr.flyjung.DynamicContinent.QA.NotchPicker."
        guard let bundleID = Bundle.main.bundleIdentifier, bundleID.hasPrefix(prefix),
              UUID(uuidString: String(bundleID.dropFirst(prefix.count))) != nil else {
            fatalError("Run QA/check-notch-picker.sh.")
        }
        UserDefaults.standard.set(DCLanguage.korean.rawValue, forKey: DCLanguage.defaultsKey)
        let app = NSApplication.shared
        app.setActivationPolicy(.prohibited)
        Task { @MainActor in
            await run()
            UserDefaults.standard.removePersistentDomain(forName: bundleID)
            exit(EXIT_SUCCESS)
        }
        app.run()
    }

    private static func run() async {
        let geometry = NotchDropGeometry.current()!
        if CommandLine.arguments.contains("--reopening") {
            await checkReopeningAndFeedback(geometry)
            return
        }
        if CommandLine.arguments.contains("--usage-tool") {
            checkUsageTool()
            checkEmptyUsageCaptions()
            return
        }
        if CommandLine.arguments.contains("--touch-click") {
            await checkTouchClickCoordinates(geometry)
            return
        }
        if CommandLine.arguments.contains("--wide-island") {
            await checkWideIslandZone(geometry)
            return
        }
        if CommandLine.arguments.contains("--wide-island-localization") {
            checkWideIslandLocalization()
            return
        }
        if CommandLine.arguments.contains("--advanced") {
            await checkOpeningHaptics(geometry)
            checkAdvancedInteraction(geometry)
            await checkNativeHapticDriver(geometry)
            return
        }
        if let index = CommandLine.arguments.firstIndex(of: "--catalog-evidence"),
           CommandLine.arguments.indices.contains(index + 1) {
            let output = URL(fileURLWithPath: CommandLine.arguments[index + 1], isDirectory: true)
            try! checkCatalogs(output: output)
            return
        }
        if initialSizesOnly {
            await checkColdInlineSizes(geometry)
            return
        }
        let size = NSSize(width: 492, height: 412)
        let frame = geometry.shelfFrame(showsFeedback: false, size: size)
        check(frame.maxY == geometry.shelfTop && frame.midX == geometry.dropFrame.midX,
              "the inline destination is centered and anchored below the notch")
        check(geometry.inlineDetailSize(size) == size &&
              geometry.inlineDetailSize(NSSize(width: 10_000, height: 10_000)).map {
                  geometry.fitsShelf(geometry.shelfFrame(showsFeedback: false, size: $0))
              } == true, "oversized inline details are constrained to the display")
        check(NSScreen.screens.allSatisfy { !frame.intersects($0.frame) }, "test geometry is offscreen")
        checkHoverGeometry(geometry)
        fixtureNotchless = true
        let fallback = NotchDropGeometry.current()!
        fixtureNotchless = false
        check(fallback.topGuideWidth == 54 && !fallback.allowsIslandClick(at: NSPoint(x: fallback.hoverFrame.midX, y: fallback.hoverFrame.midY)),
              "notchless display keeps fallback hover without treating its menu bar as a physical island")
        checkHoverGeometry(fallback)

        await checkDefaultHoverEntry(geometry)
        await checkOpeningHaptics(geometry)
        checkAdvancedInteraction(geometry)
        await checkIndependentHoverPolling(geometry)
        await checkIslandClick(geometry)
        await checkTouchClickCoordinates(geometry)
        await checkWideIslandZone(geometry)
        checkWideIslandLocalization()
        await checkReopeningAndFeedback(geometry)
        await checkInlineDetails(geometry)
        checkShelfFocusModality()
        checkDetailSizeFloor(geometry)
        try! checkCatalogs()
        checkUsageTool()
        checkEmptyUsageCaptions()
        await checkNativeHapticDriver(geometry)
        await checkKeyboardShelf()
        checkNativeToolFocus(geometry)
        checkFirstDropTheme(geometry)
        checkReadingPrompter(geometry)
        await runPickerChecks(geometry)
    }

    private static func checkEmptyUsageCaptions() {
        let defaults = UserDefaults.standard
        let previousLanguage = defaults.object(forKey: DCLanguage.defaultsKey)
        let previousPage = defaults.object(forKey: "lastNotchShelfPage")
        let priorMotion = reducesMotion
        reducesMotion = true
        defer {
            defaults.set(previousLanguage, forKey: DCLanguage.defaultsKey)
            defaults.set(previousPage, forKey: "lastNotchShelfPage")
            reducesMotion = priorMotion
        }
        func caption(named title: String, in view: NSView) -> NSTextField? {
            guard !view.isHiddenOrHasHiddenAncestor else { return nil }
            if let field = view as? NSTextField, field.stringValue == title { return field }
            return view.subviews.lazy.compactMap { caption(named: title, in: $0) }.first
        }
        for language in [DCLanguage.korean, .english] {
            defaults.set(language.rawValue, forKey: DCLanguage.defaultsKey)
            for density in NotchShelfDensity.allCases {
                for connected in [false, true] {
                    var state = NotchShelfState(density: density, tools: [.aiUsage])
                    state.usageTabOverride = true
                    state.connectedProviders = connected ? [.codex] : []
                    let fixture = state
                    let controller = NotchDropController(onDrop: { _, _ in nil }, onStore: { _ in nil },
                                                         shelfState: { fixture }, onShelfAction: { _ in })
                    defer { controller.dismissForSettings() }
                    controller.refresh()
                    let root = controller.shelfWindowForCheck.contentView!
                    let title = DCText(connected ? "표시할 서비스를 선택하세요." : "AI 사용량 설정에서 서비스를 연결하세요.")
                    let condition = connected ? "nothing selected" : "nothing connected"
                    for page in [NotchShelfPage.codex, .tools] {
                        controller.openPassiveShelfForCheck(page: page)
                        controller.settleForCheck()
                        if page == .tools {
                            button(in: root, labeled: DCText("%@ 열기", NotchShelfTool.aiUsage.title))!.performClick(nil)
                            precondition(controller.isInlineDetailVisible)
                        }
                        root.layoutSubtreeIfNeeded()
                        guard let field = caption(named: title, in: root), let cell = field.cell else {
                            preconditionFailure("Missing \(language.rawValue) \(density.rawValue) \(page) empty caption")
                        }
                        let required = cell.cellSize(forBounds: NSRect(x: 0, y: 0, width: 10_000, height: field.bounds.height)).width
                        let available = field.bounds.width
                        check(required > 0 && required <= available,
                              "\(language.rawValue) \(density.rawValue) \(page) empty caption fits with \(condition) " +
                              "(needs \(String(format: "%.1f", required))pt, has \(available)pt)")
                    }
                }
            }
        }
    }

    private static func checkUsageTool() {
        let defaults = UserDefaults.standard
        let savedOpening = defaults.object(forKey: ShelfOpeningScreen.defaultsKey)
        let savedPage = defaults.object(forKey: "lastNotchShelfPage")
        let priorMotion = reducesMotion
        defaults.set(ShelfOpeningScreen.last.rawValue, forKey: ShelfOpeningScreen.defaultsKey)
        reducesMotion = true
        defer {
            defaults.set(savedOpening, forKey: ShelfOpeningScreen.defaultsKey)
            defaults.set(savedPage, forKey: "lastNotchShelfPage")
            reducesMotion = priorMotion
        }
        var state = NotchShelfState()
        state.tools = [.aiUsage]
        state.showsCodexUsage = true
        state.showsClaude = true
        state.showsAntigravity = true
        state.connectedProviders = [.claude]
        state.codex = .ready(fiveHourRemaining: 0, weeklyRemaining: 72, observedAt: .now, isStale: false)
        state.claude = .ready(limits: [NotchShelfLimit(period: "주간", remaining: 49)], isStale: true)
        state.antigravity = .status("사용량 조회 불가")
        var actions: [NotchShelfAction] = []
        let controller = NotchDropController(onDrop: { _, _ in nil }, onStore: { _ in nil },
                                             shelfState: { state }, onShelfAction: { actions.append($0) })
        defer { controller.dismissForSettings() }
        controller.refresh()
        let root = controller.shelfWindowForCheck.contentView!

        func visibleViews(in view: NSView) -> [NSView] {
            guard !view.isHiddenOrHasHiddenAncestor else { return [] }
            return [view] + view.subviews.flatMap { visibleViews(in: $0) }
        }
        func visibleButton(_ label: String) -> NSButton? {
            visibleViews(in: root).compactMap { $0 as? NSButton }.first { $0.accessibilityLabel() == label }
        }
        func metrics() -> [String] {
            visibleViews(in: root).filter { $0.accessibilityRole() == .progressIndicator }.compactMap { view in
                guard let label = view.accessibilityLabel(), let value = view.accessibilityValue() as? NSNumber else { return nil }
                return "\(label): \(value)"
            }
        }
        func hasCaption(_ label: String = "남은 한도") -> Bool {
            visibleViews(in: root).compactMap { $0 as? NSTextField }.contains { $0.stringValue == DCText(label) }
        }
        let usageTile = DCText("%@ 열기", NotchShelfTool.aiUsage.title)
        let details = DCText("AI 사용량 상세 보기")
        let unavailable = DCText("%@ 상세 보기 · %@", "Antigravity", DCText("사용량 조회 불가"))
        controller.openPassiveShelfForCheck(page: .codex)
        controller.settleForCheck()
        let tabMetrics = metrics()
        check(tabMetrics.count == 3 && hasCaption() && visibleButton(unavailable) != nil,
              "the usage tab fixture includes zero, weekly, stale and unavailable data")
        visibleButton(details)!.performClick(nil)
        let tabDetailsAction = actions.last
        visibleButton(NotchShelfPage.tools.title)!.performClick(nil)
        controller.settleForCheck()
        let tool = visibleButton(usageTile)!
        tool.performClick(nil)
        check(controller.isInlineDetailVisible && hasCaption() && metrics() == tabMetrics && visibleButton(unavailable) != nil,
              "the Tools usage tile opens the usage tab layout with matching states and values")
        visibleButton(details)!.performClick(nil)
        check(actions.last == tabDetailsAction && actions.count == 2, "usage summary routes Details with the same provider selection as the tab")
        visibleButton(DCText("뒤로"))!.performClick(nil)
        check(!controller.isInlineDetailVisible && visibleButton(usageTile) === tool, "usage summary Back restores the Tools board")
        tool.performClick(nil)
        controller.dismissForSettings()
        controller.showShelf()
        controller.settleForCheck()
        check(!controller.isInlineDetailVisible && visibleButton(usageTile) === tool, "Last Tab reopens Tools without restoring the usage summary")

        state.usageTabOverride = false
        controller.refresh()
        controller.settleForCheck()
        tool.performClick(nil)
        check(controller.isInlineDetailVisible && hasCaption() && metrics() == [tabMetrics[2]] &&
              visibleButton(unavailable) == nil && visibleButton(details) != nil,
              "with its tab hidden, the usage tool shows only connected providers")
        state.claude = .ready(limits: [NotchShelfLimit(period: "주간", remaining: 12)], isStale: false)
        controller.refresh()
        check(metrics().count == 1 && metrics().first?.hasSuffix(": 12") == true, "inline usage updates as quotas refresh")
        visibleButton(DCText("뒤로"))!.performClick(nil)

        state = NotchShelfState(tools: [.aiUsage])
        let settings = DCText("AI 사용량 설정…")
        let connect = "AI 사용량 설정에서 서비스를 연결하세요."
        for (override, connected, caption, name): (Bool?, [ShelfProvider], String, String) in [
            (nil, [], connect, "fresh install without connected services"),
            (true, [.codex], "표시할 서비스를 선택하세요.", "forced tab with a connection and nothing selected"),
            (false, [], connect, "hidden tab without connected services")
        ] {
            state.usageTabOverride = override
            state.connectedProviders = connected
            controller.refresh()
            controller.settleForCheck()
            visibleButton(usageTile)!.performClick(nil)
            check(controller.isInlineDetailVisible && controller.shelfWindowForCheck.frame.height >= 96 &&
                  hasCaption(caption) && metrics().isEmpty && visibleButton(settings) != nil,
                  "the Tools usage tile shows a sized empty summary for \(name)")
            visibleButton(settings)!.performClick(nil)
            check(actions.last == .openUsageDetails([]), "the empty usage summary opens AI Usage settings for \(name)")
            visibleButton(DCText("뒤로"))!.performClick(nil)
        }

        visibleButton(DCText("도구 찾기"))!.performClick(nil)
        visibleButton(usageTile)!.performClick(nil)
        check(controller.isInlineDetailVisible && hasCaption(connect) && visibleButton(settings) != nil,
              "Find a Tool opens the empty usage summary")
        visibleButton(DCText("뒤로"))!.performClick(nil)
        check(visibleViews(in: root).contains { $0 is ShelfCatalogView }, "usage Back restores Find a Tool")

        state.widgets = [.aiUsage]
        state.widgetContent[.aiUsage] = state.usageWidgetSummary
        controller.refresh()
        controller.showShelf(page: .dashboard)
        controller.settleForCheck()
        let widget = visibleButton(DCText("AI 사용량 위젯"))!
        widget.performClick(nil)
        check(controller.isInlineDetailVisible && hasCaption(connect) && visibleButton(settings) != nil,
              "the Home widget opens the same usage summary")
        visibleButton(DCText("뒤로"))!.performClick(nil)
        check(!controller.isInlineDetailVisible && visibleButton(DCText("AI 사용량 위젯")) === widget,
              "usage Back restores the Home widget")

        state.usageTabOverride = true
        state.showsCodexUsage = true
        for (density, width, bottom): (NotchShelfDensity, CGFloat, CGFloat) in [(.comfortable, 338, 16), (.compact, 316, 12)] {
            state.density = density
            controller.showShelf(page: .codex)
            controller.settleForCheck()
            let tab = visibleViews(in: root).compactMap { $0 as? ShelfUsageSummary }.first!
            let tabSize = tab.bounds.size
            visibleButton(NotchShelfPage.tools.title)!.performClick(nil)
            controller.settleForCheck()
            visibleButton(usageTile)!.performClick(nil)
            let summary = visibleViews(in: root).compactMap { $0 as? ShelfUsageSummary }.first!
            let inline = visibleViews(in: root).compactMap { $0 as? NotchInlineDetailView }.first!
            let frame = inline.convert(summary.bounds, from: summary)
            check(frame.size == tabSize && frame.width == width && frame.minY == bottom,
                  "the inline usage summary matches the tab content width and bottom inset in \(density.rawValue) mode " +
                  "(inline \(frame), tab \(tabSize))")
        }

        let inline = visibleViews(in: root).compactMap { $0 as? NotchInlineDetailView }.first!
        let detailsControl = visibleButton(details)!
        detailsControl.highlight(true)
        inline.appearance = NSAppearance(named: .aqua)
        let lightFill = detailsControl.layer?.backgroundColor
        inline.appearance = NSAppearance(named: .darkAqua)
        let darkFill = detailsControl.layer?.backgroundColor
        detailsControl.highlight(false)
        check(lightFill != nil && darkFill != nil && lightFill != darkFill,
              "the open summary repaints its highlighted Details link when the effective appearance changes")
    }

    private static func checkCatalogs(output: URL? = nil) throws {
        reducesMotion = true
        defer { reducesMotion = false }
        let defaults = UserDefaults.standard
        let previousLanguage = defaults.string(forKey: DCLanguage.defaultsKey)
        defaults.set(DCLanguage.korean.rawValue, forKey: DCLanguage.defaultsKey)
        defer { defaults.set(previousLanguage, forKey: DCLanguage.defaultsKey) }

        var state = NotchShelfState()
        state.toolColumns = .four
        state.homeColumns = .three
        state.showsAskAI = true
        var actions: [NotchShelfAction] = []
        weak var activeController: NotchDropController?
        func makeController() -> NotchDropController {
            let controller = NotchDropController(onDrop: { _, _ in nil }, onStore: { _ in nil },
                                                 shelfState: { state }, onShelfAction: { action in
                actions.append(action)
                switch action {
                case .setTools(let tools): state.tools = tools
                case .setWidgets(let widgets): state.widgets = widgets
                case .convertUnits:
                    activeController?.showInlineDetail(NSView(), title: NotchShelfTool.unitConverter.title,
                                                       symbol: "ruler", size: NSSize(width: 350, height: 124))
                default: break
                }
                activeController?.refresh()
            })
            activeController = controller
            controller.refresh()
            return controller
        }
        var controller = makeController()
        defer { controller.dismissForSettings() }

        func descendants(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(descendants) }

        func search(_ query: String, field: NSSearchField) {
            field.stringValue = query
            field.sendAction(field.action, to: field.target)
            field.window?.contentView?.layoutSubtreeIfNeeded()
        }

        func hasSearchFocus(_ field: NSSearchField, in window: NSWindow) -> Bool {
            (window.firstResponder as? NSTextView)?.delegate === field || window.firstResponder === field
        }

        func capture(_ root: NSView, name: String) throws {
            guard let output else { return }
            try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
            root.layoutSubtreeIfNeeded()
            root.displayIfNeeded()
            let image = root.bitmapImageRepForCachingDisplay(in: root.bounds)!
            root.cacheDisplay(in: root.bounds, to: image)
            try image.representation(using: .png, properties: [:])!.write(to: output.appendingPathComponent(name + ".png"))
        }

        controller.openPassiveShelfForCheck(page: .tools)
        controller.settleForCheck()
        let window = controller.shelfWindowForCheck
        let root = window.contentView!
        let find = button(in: root, labeled: "도구 찾기")!
        find.performClick(nil)
        let finder = descendants(root).compactMap { $0 as? ShelfCatalogView }.first!
        let query = descendants(finder).compactMap { $0 as? NSSearchField }.first!
        check(finder.kind == .toolFinder && hasSearchFocus(query, in: window) &&
              button(in: finder, labeled: "빠른 메모 열기")?.isEnabled == true &&
              button(in: finder, labeled: "거울 열기")?.isEnabled == true &&
              button(in: finder, labeled: "지도 열기") == nil && button(in: finder, labeled: "색상 복사 열기") == nil,
              "Find a Tool focuses search and lists pinned and unpinned available tools without opening them")
        try capture(root, name: "tool-finder-browse-ko")
        for blank in ["", "  "] {
            search(blank, field: query)
            window.sendEvent(key("\r", code: 36, to: window))
            check(actions.isEmpty && hasSearchFocus(query, in: window),
                  "Return on a blank finder leaves the search field focused")
        }
        search("화면", field: query)
        window.sendEvent(key("\r", code: 36, to: window))
        check(actions.isEmpty && window.firstResponder === button(in: finder, labeled: "화면 색상 추출 열기"),
              "Return with several matches selects the first row before executing it")
        window.makeFirstResponder(query)
        search("", field: query)
        let input = window.firstResponder as! NSTextView
        let insertion = NSRange(location: NSNotFound, length: 0)
        input.setMarkedText("변환", selectedRange: NSRange(location: 2, length: 0), replacementRange: insertion)
        check(input.hasMarkedText() &&
              !finder.control(query, textView: input, doCommandBy: #selector(NSResponder.insertNewline(_:))) &&
              actions.isEmpty, "Return during Korean IME composition belongs to the input method")
        input.insertText("변환", replacementRange: insertion)
        check(!input.hasMarkedText() && query.stringValue == "변환" && actions.isEmpty,
              "committing Korean finder text leaves the tool unopened")
        try capture(root, name: "tool-finder-search-ko")
        window.sendEvent(key("\r", code: 36, to: window))
        check(actions == [.convertUnits], "Return after Korean composition opens the matching tool exactly once")
        window.sendEvent(key("\u{1B}", code: 53, to: window))
        actions.removeAll()
        search("convert", field: query)
        window.sendEvent(key("\r", code: 36, to: window))
        check(actions == [.convertUnits] && state.tools == NotchShelfTool.defaultTools && !controller.isCurrentInlineDetail(finder),
              "Return opens an unpinned result exactly once without modifying the board")
        window.sendEvent(key("\u{1B}", code: 53, to: window))
        check(controller.isCurrentInlineDetail(finder) && query.stringValue == "convert" && hasSearchFocus(query, in: window),
              "Back from a tool restores its search, results, and keyboard focus")
        search("Ask AI", field: query)
        let disabledDuringSearch = button(in: finder, labeled: "AI에게 묻기 열기")!
        state.showsAskAI = false
        disabledDuringSearch.performClick(nil)
        controller.refresh()
        check(actions == [.convertUnits] && button(in: finder, labeled: "AI에게 묻기 열기") == nil,
              "a tool disabled after search cannot launch from a stale result")
        state.showsAskAI = true
        window.sendEvent(key("\u{1B}", code: 53, to: window))
        check(!controller.isInlineDetailVisible && window.firstResponder === find,
              "a second Back returns to the finder entry on Tools")
        actions.removeAll()
        button(in: root, labeled: "도구 편집")!.performClick(nil)
        let addTool = button(in: root, labeled: "도구 추가")!
        addTool.performClick(nil)
        let tools = descendants(root).compactMap { $0 as? ShelfCatalogView }.first!
        let toolSearch = descendants(tools).compactMap { $0 as? NSSearchField }.first!
        check(controller.isCurrentInlineDetail(tools) && window.frame.width == 440 && window.frame.height == 388,
              "the Tools button opens the native inline catalog at the island's reading size")
        check(hasSearchFocus(toolSearch, in: window),
              "opening the catalog from a passive shelf moves keyboard focus to its search field")
        check(button(in: tools, labeled: "빠른 메모")?.isEnabled == false &&
              button(in: tools, labeled: "빠른 메모")?.accessibilityValue() as? String == "추가됨",
              "already added tools present a disabled row with a spoken status")
        if let editor = window.firstResponder as? NSTextView {
            editor.setMarkedText("ㅎ", selectedRange: NSRange(location: 1, length: 0),
                                 replacementRange: NSRange(location: NSNotFound, length: 0))
            check(editor.hasMarkedText() &&
                  !tools.control(toolSearch, textView: editor, doCommandBy: #selector(NSResponder.moveDown(_:))) &&
                  !tools.control(toolSearch, textView: editor, doCommandBy: #selector(NSResponder.insertNewline(_:))) &&
                  hasSearchFocus(toolSearch, in: window), "catalog navigation leaves marked Hangul text with the input method")
            window.sendEvent(key("\u{1B}", code: 53, to: window))
            check(controller.isCurrentInlineDetail(tools) && hasSearchFocus(toolSearch, in: window),
                  "Escape during Hangul composition stays in the search field")
            editor.unmarkText()
        }
        let top = window.frame.maxY
        search("Screen Capture", field: toolSearch)
        check(button(in: tools, labeled: "화면 캡처 추가")?.isEnabled == true && button(in: tools, labeled: "캘린더 추가") == nil,
              "search filters grouped tools across the active display language")
        search("화면", field: toolSearch)
        let filteredHeight = window.frame.height
        check(filteredHeight < 388 && window.frame.maxY == top && hasSearchFocus(toolSearch, in: window),
              "short search results shrink the catalog without moving the anchor or dropping search focus")
        try capture(root, name: "notch-add-tools-ko")
        let originalTools = state.tools
        window.sendEvent(key("\u{F701}", code: 125, to: window))
        check(window.firstResponder === button(in: tools, labeled: "화면 색상 추출 추가"),
              "Down moves from search to the first addable result")
        window.sendEvent(key("\u{F700}", code: 126, to: window))
        check(hasSearchFocus(toolSearch, in: window), "Up on the first addable result returns to search")
        window.sendEvent(key("\u{F701}", code: 125, to: window))
        window.sendEvent(key("\u{F701}", code: 125, to: window))
        check(window.firstResponder === button(in: tools, labeled: "화면 캡처 추가"), "Down advances to the next addable result")
        window.sendEvent(key("\r", code: 36, to: window))
        check(controller.isCurrentInlineDetail(tools) && state.tools == originalTools + [.screenCapture] &&
              button(in: tools, labeled: "화면 캡처")?.isEnabled == false && toolSearch.stringValue == "화면" &&
              actions.count == 1 && window.frame.height == filteredHeight,
              "Return adds the unified tool once and preserves the catalog, search and size")
        search("recording", field: toolSearch)
        check(button(in: tools, labeled: "화면 캡처")?.isEnabled == false,
              "recording also locates the already added native capture tool")
        search("queryinvalid123", field: toolSearch)
        check(descendants(tools).compactMap { $0 as? NSTextField }.contains {
            !$0.isHiddenOrHasHiddenAncestor && $0.stringValue == "일치하는 항목이 없습니다."
        }, "an empty search reports no matches")
        window.sendEvent(key("\r", code: 36, to: window))
        let origin = NotchShelfView.bodySize(for: NotchShelfState(toolColumns: .four), page: .tools)
        check(window.frame.height == origin.height && hasSearchFocus(toolSearch, in: window),
              "an empty result list keeps the departure height and Return keeps focus in search")
        try capture(root, name: "notch-add-tools-no-results-ko")
        window.sendEvent(key("\u{1B}", code: 53, to: window))
        check(!controller.isInlineDetailVisible && window.firstResponder === addTool &&
              button(in: root, labeled: "화면 캡처 편집") != nil, "Escape returns to the edited board and restores the Add Tool control")

        controller.dismissForSettings()
        controller = makeController()
        controller.showShelf(page: .dashboard)
        controller.settleForCheck()
        let koreanWidgetRoot = controller.shelfWindowForCheck.contentView!
        button(in: koreanWidgetRoot, labeled: "위젯 편집")!.performClick(nil)
        button(in: koreanWidgetRoot, labeled: "위젯 추가")!.performClick(nil)
        let koreanCatalog = descendants(koreanWidgetRoot).compactMap { $0 as? ShelfCatalogView }.first!
        button(in: koreanCatalog, labeled: "세계 시계 추가")!.performClick(nil)
        let koreanPicker = descendants(koreanWidgetRoot).compactMap { $0 as? ShelfWorldClockPicker }.first!
        let koreanTable = descendants(koreanPicker).compactMap { $0 as? NSTableView }.first!
        let koreanSearch = descendants(koreanPicker).compactMap { $0 as? NSSearchField }.first!
        let koreanConfirm = descendants(koreanPicker).compactMap { $0 as? NSButton }
            .first { $0.accessibilityIdentifier() == "ShelfWorldClockConfirm" }!
        check(koreanTable.numberOfRows >= 400 && koreanConfirm.isEnabled,
              "the Korean island picker shows the full city list with an enabled add action")
        try capture(koreanWidgetRoot, name: "notch-world-clock-cities-ko")
        check(koreanTable.rows(in: koreanTable.visibleRect).length >= 3,
              "multiple Korean city rows fit within the actual picker viewport")
        search("뉴욕", field: koreanSearch)
        check(koreanTable.numberOfRows == 1 && koreanConfirm.isEnabled,
              "the Korean island picker filters to New York with the enabled add action")
        try capture(koreanWidgetRoot, name: "notch-world-clock-city-ko")

        controller.dismissForSettings()
        defaults.set(DCLanguage.english.rawValue, forKey: DCLanguage.defaultsKey)
        controller = makeController()
        let pinnedTools = state.tools
        state.tools = []
        controller.showShelf(page: .tools)
        controller.settleForCheck()
        let englishWindow = controller.shelfWindowForCheck
        let englishRoot = englishWindow.contentView!
        button(in: englishRoot, labeled: "Find a Tool")!.performClick(nil)
        let englishFinder = descendants(englishRoot).compactMap { $0 as? ShelfCatalogView }.first!
        let englishQuery = descendants(englishFinder).compactMap { $0 as? NSSearchField }.first!
        try capture(englishRoot, name: "tool-finder-browse-en")
        search("convert", field: englishQuery)
        (englishQuery.currentEditor() as? NSTextView)?.setSelectedRange(NSRange(location: 7, length: 0))
        try capture(englishRoot, name: "tool-finder-search-en")
        search("단위", field: englishQuery)
        button(in: englishFinder, labeled: "Open Unit Converter")!.performClick(nil)
        check(actions.last == .convertUnits && state.tools.isEmpty && !controller.isCurrentInlineDetail(englishFinder),
              "an English Tools board with zero pins opens a tool found by its Korean name")
        controller.dismissForSettings()
        state.tools = pinnedTools
        controller.showShelf(page: .dashboard)
        controller.settleForCheck()
        let widgetWindow = controller.shelfWindowForCheck
        let widgetRoot = widgetWindow.contentView!
        button(in: widgetRoot, labeled: "Edit Widgets")!.performClick(nil)
        let addWidget = button(in: widgetRoot, labeled: "Add Widget")!
        addWidget.performClick(nil)
        let widgets = descendants(widgetRoot).compactMap { $0 as? ShelfCatalogView }.first!
        let widgetSearch = descendants(widgets).compactMap { $0 as? NSSearchField }.first!
        check(widgetWindow.frame.width == 480 && button(in: widgets, labeled: "Add Weather")?.isEnabled == true &&
              button(in: widgets, labeled: "Add AI Usage")?.isEnabled == true, "Home catalog offers AI Usage even with no tab or configured service")
        try capture(widgetRoot, name: "notch-add-widgets-en")
        search("기온", field: widgetSearch)
        widgetWindow.sendEvent(key("\r", code: 36, to: widgetWindow))
        check(widgetWindow.firstResponder === button(in: widgets, labeled: "Add Weather"),
              "Return moves from search to the matching addable widget")
        widgetWindow.sendEvent(key("\r", code: 36, to: widgetWindow))
        check(hasSearchFocus(widgetSearch, in: widgetWindow), "adding the final matching widget returns keyboard focus to search")
        button(in: widgetRoot, labeled: "Back")!.performClick(nil)
        check(state.widgets == NotchShelfWidget.defaultWidgets + [.weather] && !controller.isInlineDetailVisible &&
              button(in: widgetRoot, labeled: "Weather Widget") != nil && widgetWindow.firstResponder === addWidget,
              "the widget catalog supports cross-language search, adds the widget, and Back restores the origin")

        addWidget.performClick(nil)
        let worldCatalog = descendants(widgetRoot).compactMap { $0 as? ShelfCatalogView }.first!
        let worldCatalogSearch = descendants(worldCatalog).compactMap { $0 as? NSSearchField }.first!
        search("세계시각", field: worldCatalogSearch)
        for index in 0..<2 {
            let addClock = button(in: worldCatalog, labeled: "Add World Clock")!
            check(addClock.isEnabled, "World Clock stays available after a city has been added")
            addClock.performClick(nil)
            let picker = descendants(widgetRoot).compactMap { $0 as? ShelfWorldClockPicker }.first!
            let pickerSearch = descendants(picker).compactMap { $0 as? NSSearchField }.first!
            check(controller.isCurrentInlineDetail(picker) && hasSearchFocus(pickerSearch, in: widgetWindow),
                  "Home pushes the native world-clock picker and focuses city search")
            if index == 0 { try capture(widgetRoot, name: "notch-world-clock-cities-en") }
            search("부산", field: pickerSearch)
            let table = descendants(picker).compactMap { $0 as? NSTableView }.first!
            let confirm = descendants(picker).compactMap { $0 as? NSButton }
                .first { $0.accessibilityIdentifier() == "ShelfWorldClockConfirm" }!
            check(table.numberOfRows == 1 && confirm.isEnabled, "cross-language search leaves one city and an enabled add action")
            try capture(widgetRoot, name: "notch-world-clock-city-en")
            widgetWindow.sendEvent(key("\r", code: 36, to: widgetWindow))
            check(controller.isCurrentInlineDetail(worldCatalog) && worldCatalogSearch.stringValue == "세계시각",
                  "saving a city returns to the original widget search for another clock")
        }
        let clocks = state.widgets.compactMap(\.worldClock)
        check(clocks.count == 2 && clocks[0].id != clocks[1].id && clocks.allSatisfy { $0.cityName == "Busan" },
              "Home appends two independent clocks for the same city")
        button(in: widgetRoot, labeled: "Back")!.performClick(nil)
        button(in: widgetRoot, labeled: "Finish Editing Widgets")!.performClick(nil)
        let savedTile = descendants(widgetRoot).compactMap { $0 as? NSButton }
            .first { $0.accessibilityIdentifier() == NotchShelfWidget.worldClock(clocks[0]).id }!
        savedTile.performClick(nil)
        let editClock = descendants(widgetRoot).compactMap { $0 as? ShelfWorldClockPicker }.first!
        let editSearch = descendants(editClock).compactMap { $0 as? NSSearchField }.first!
        search("Beijing", field: editSearch)
        widgetWindow.sendEvent(key("\r", code: 36, to: widgetWindow))
        let edited = state.widgets.compactMap(\.worldClock)
        check(!controller.isInlineDetailVisible && edited[0].id == clocks[0].id && edited[0].cityName == "Beijing"
              && edited[1] == clocks[1], "editing a clock retains its identity, placement, and other clocks")

        state.showsPhotoWidgets = true
        controller.refresh()
        button(in: widgetRoot, labeled: "Edit Widgets")!.performClick(nil)
        addWidget.performClick(nil)
        let photoCatalog = descendants(widgetRoot).compactMap { $0 as? ShelfCatalogView }.first!
        let photoButton = button(in: photoCatalog, labeled: "Add Photo")!
        photoButton.performClick(nil)
        let beforeCancel = state.widgets
        check(actions.last == .chooseWidgetPhoto(nil) && controller.beginNativeTool(returningToShelf: true),
              "Labs enables a repeatable Photo entry that requests the native picker")
        let photoPanel = NSOpenPanel()
        keyWindow = photoPanel
        controller.endNativeTool(closingWindow: photoPanel)
        keyWindow = nil
        controller.settleForCheck()
        check(button(in: widgetRoot, labeled: "Finish Editing Widgets") != nil &&
              widgetWindow.firstResponder === addWidget && state.widgets == beforeCancel,
              "canceling from the Photo picker restores the Home edit controls with unchanged widgets")
    }

    private static func checkColdInlineSizes(_ geometry: NotchDropGeometry) async {
        let controller = NotchDropController(onDrop: { _, _ in nil }, onStore: { _ in nil },
                                             shelfState: { NotchShelfState() }, onShelfAction: { _ in }, performHaptic: { _ in })
        controller.refresh()
        controller.openPassiveShelfForCheck(page: .tools)
        controller.settleForCheck()
        let window = controller.shelfWindowForCheck
        check(!window.isKeyWindow && NSScreen.screens.allSatisfy { !$0.frame.intersects(window.frame) },
              "initial sizing checks use an unkeyed panel outside every screen")

        let resizing = MountResizeView()
        var didResizeOnAttach = false
        resizing.onAttach = { [weak resizing] in
            guard let resizing else { return }
            didResizeOnAttach = true
            controller.resizeInlineDetail(resizing, to: NSSize(width: 436, height: 275))
        }
        check(controller.showInlineDetail(resizing, title: "Resize during mount", symbol: "square", size: NSSize(width: 436, height: 160)),
              "the mount-time resizing fixture opens")
        check(didResizeOnAttach && controller.inlineTargetForCheck.size == NSSize(width: 436, height: 275) &&
              resizing.frame.height == 221, "a synchronous mount resize wins for the first target and viewport")
        controller.sampleInlineMotionForCheck(after: 0.26)
        check(window.frame.height == 275 && resizing.frame.height == 221, "the mount callback also wins at steady state")
        controller.hideInlineDetail()
        controller.sampleInlineMotionForCheck(after: 0.26)

        func verify<Body: View>(_ body: Body, session: ShelfToolSession, title: String, height: CGFloat,
                                expected: CGFloat) async {
            let host = NSHostingView(rootView: body)
            let wanted = NSSize(width: 436, height: expected)
            check(session.present(host, title: title, symbol: "checklist", size: NSSize(width: 436, height: height)),
                  "\(title) opens once without keyboard input")
            check(controller.inlineTargetForCheck.size == wanted && host.frame.height == expected - 54,
                  "\(title) has the full \(Int(expected)) pt target and \(Int(expected - 54)) pt viewport on mount")
            controller.sampleInlineMotionForCheck(after: 0.08)
            check(controller.inlineTargetForCheck.size == wanted && host.frame.height == expected - 54 &&
                  window.frame.maxY == geometry.shelfTop, "\(title) keeps its reading viewport during expansion")
            controller.sampleInlineMotionForCheck(after: 0.26)
            try? await Task.sleep(for: .milliseconds(70))
            check(window.frame.size == wanted && host.frame.height == expected - 54 && controller.isCurrentInlineDetail(host),
                  "\(title) settles to the full viewport without editing a row")
            controller.hideInlineDetail()
            controller.sampleInlineMotionForCheck(after: 0.26)
        }

        let suite = "kr.flyjung.DynamicContinent.QA.Checklist.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite); controller.dismissForSettings() }
        let rows: [[String: Any]] = (1...5).map { ["id": UUID().uuidString, "title": "Fixture checklist \($0)", "done": false] }
        defaults.set(try! JSONSerialization.data(withJSONObject: rows), forKey: "shelfChecklist")
        let checklist = ShelfToolSession(shelf: controller, previousApplication: nil, panelWidth: 436)
        var reportedChecklistHeight: CGFloat?
        await verify(ShelfChecklist(resize: { height in
            reportedChecklistHeight = height
            checklist.resize(toContentHeight: height)
        }).defaultAppStorage(defaults),
                     session: checklist, title: "Five checklist rows", height: 54 + ShelfChecklist.initialContentHeight(in: defaults),
                     expected: 250)
        check(reportedChecklistHeight == 196, "the mounted checklist measures the five real hosted rows")

        controller.openPassiveShelfForCheck(page: .dashboard)
        controller.settleForCheck()
        let source = SeededReminders(items: (1...4).map {
            ShelfAgendaReminder(id: String($0), title: "Fixture reminder \($0)", list: nil, due: nil, canComplete: true)
        })
        let agenda = ShelfAgendaStore(source: source)
        await agenda.enableFromSettings(.reminders)
        await agenda.refresh(.reminders)
        let reminders = ShelfToolSession(shelf: controller, previousApplication: nil, panelWidth: 436)
        var reportedRemindersHeight: CGFloat?
        await verify(ShelfAgendaView(store: agenda, kind: .reminders, embedded: true, onContentHeightChange: { height in
            reportedRemindersHeight = height
            reminders.resize(toContentHeight: height)
        }),
                     session: reminders, title: "Four reminder rows",
                     height: 54 + ShelfAgendaView.embeddedContentHeight(for: .reminders, store: agenda), expected: 275)
        check(reportedRemindersHeight == 221, "the mounted reminders view measures the four real hosted rows")
    }

    private static func checkFirstDropTheme(_ geometry: NotchDropGeometry) {
        let defaults = UserDefaults.standard
        let themeKey = NotchShelfPreferences.themeKey
        let originalTheme = defaults.object(forKey: themeKey)
        defer { defaults.set(originalTheme, forKey: themeKey) }
        defaults.set(NotchShelfTheme.dark.rawValue, forKey: themeKey)
        let controller = NotchDropController(onDrop: { _, _ in nil }, onStore: { _ in nil },
                                              shelfState: { NotchShelfState() }, onShelfAction: { _ in }, performHaptic: { _ in })
        controller.refresh()
        let file = URL(fileURLWithPath: "/tmp/dc-theme-test.txt")
        let target = NSPoint(x: geometry.dropFrame.midX, y: geometry.dropFrame.minY + 40)
        defaults.set(NotchShelfTheme.light.rawValue, forKey: themeKey)
        controller.beginSyntheticDrop(file, at: target)
        check(controller.dropWindowForCheck.isVisible &&
              controller.destinationForCheck.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .aqua,
              "first visible drop guide uses the saved light theme before a shelf refresh")
        controller.resetDragForCheck()
        defaults.set(NotchShelfTheme.island.rawValue, forKey: themeKey)
        controller.beginSyntheticDrop(file, at: target)
        let fill = controller.destinationForCheck.subviews.first?.layer?.backgroundColor
        check(controller.destinationForCheck.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua &&
              fill == NSColor.black.cgColor, "island-black drop guide stays pure black")
        controller.resetDragForCheck()
    }

    private static func checkNativeToolFocus(_ geometry: NotchDropGeometry) {
        guard let priorApp = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.finder").first else {
            fatalError("This focus check requires Finder.")
        }
        let savedForeground = frontmostApplication
        let savedActive = keyboardAppIsActive
        defer { frontmostApplication = savedForeground; keyboardAppIsActive = savedActive; keyWindow = nil }
        var actions: [NotchShelfAction] = []
        let controller = NotchDropController(onDrop: { _, _ in nil }, onStore: { _ in nil },
                                              shelfState: { NotchShelfState() }, onShelfAction: { actions.append($0) })
        controller.refresh()
        for action in [NotchShelfAction.chooseFiles, .sampleColor] {
            frontmostApplication = priorApp
            controller.showShelf(page: .tray)
            controller.settleForCheck()
            let shelf = controller.shelfWindowForCheck
            shelf.selectNextKeyView(nil)
            let focused = shelf.firstResponder
            check(focused is NSView && controller.applicationBeforeKeyboardShelf === priorApp,
                  "keyboard shelf records a control and prior application before the native tool")
            controller.performShelfActionForCheck(action)
            check(actions.last == action && controller.isKeyboardSession,
                  "dispatching a native tool does not destroy the originating keyboard session")
            check(controller.beginNativeTool() && !controller.isShelfVisible && !controller.beginNativeTool(),
                  "native tool suspends the shelf and prevents a second native tool from opening")
            let closingPanel = action == .chooseFiles ? NSOpenPanel() : nil
            keyWindow = closingPanel
            let restorations = restorationRequests
            controller.endNativeTool(closingWindow: closingPanel)
            check(controller.isKeyboardSession && shelf.firstResponder === focused && restorationRequests == restorations,
                  "native completion returns to the same shelf control while the host still owns focus")
            check(controller.applicationBeforeKeyboardShelf === priorApp,
                  "the prior app is retained for Escape after returning to the shelf")
            keyWindow = nil
            controller.dismissForSettings()
        }

        frontmostApplication = priorApp
        keyboardAppIsActive = false
        controller.openPassiveShelfForCheck()
        check(controller.beginNativeTool(), "passive shelf can start a native tool")
        frontmostApplication = .current
        keyboardAppIsActive = true
        let restorations = restorationRequests
        controller.endNativeTool()
        check(!controller.isShelfVisible && restoredApplication === priorApp && restorationRequests == restorations + 1,
              "completing a passive shelf tool restores the prior app instead of opening a keyboard shelf")

        frontmostApplication = priorApp
        controller.showShelf(page: .tray)
        check(controller.beginNativeTool(), "keyboard shelf starts a second native tool")
        keyWindow = makeFixtureWindow(geometry.dropFrame)
        controller.endNativeTool()
        check(!controller.isShelfVisible && restorationRequests == restorations + 1,
              "native completion cannot displace another key window of the host")
        keyWindow = nil

        frontmostApplication = priorApp
        controller.showShelf(page: .tray)
        check(controller.beginNativeTool(), "keyboard shelf starts a native tool before foreground changes")
        frontmostApplication = priorApp
        keyboardAppIsActive = false
        controller.endNativeTool()
        check(!controller.isShelfVisible && restorationRequests == restorations + 1,
              "late native completion does not take focus from an app the user switched to")

        frontmostApplication = priorApp
        controller.showShelf(page: .tray)
        reducesMotion = true
        let detail = NSView()
        check(controller.showInlineDetail(detail, title: "Fixture", symbol: "square", size: NSSize(width: 430, height: 240)),
              "keyboard shelf opens an inline tool before another host window takes focus")
        keyWindow = makeFixtureWindow(geometry.dropFrame)
        controller.hideInlineDetail()
        check(!controller.isKeyboardSession && controller.applicationBeforeKeyboardShelf == nil &&
              restorationRequests == restorations + 1,
              "back relinquishes the keyboard session if another host window owns focus")
        reducesMotion = false
    }

    private static func checkHoverGeometry(_ geometry: NotchDropGeometry) {
        let island = geometry.hoverFrame
        let strip = geometry.belowMenuBarHoverFrame
        let nativeWidth = geometry.topGuideWidth
        let inset = min(8, floor(nativeWidth / 8))
        let center = NSPoint(x: island.midX, y: island.midY)
        let physical = geometry.allowsIslandClick(at: center)
        check(island.midX == geometry.dropFrame.midX && strip.midX == island.midX &&
              strip.size == NSSize(width: 94, height: 12),
              "opening regions stay centered and the optional below-menu lane retains its size")
        if physical {
            check(island.width == nativeWidth && island.height > 0 && island.height <= geometry.systemBandHeight,
                  "the primary opening range uses the full physical camera gap")
            for point in [NSPoint(x: island.minX, y: island.maxY),
                          NSPoint(x: island.maxX - 0.25, y: island.minY + 0.25),
                          NSPoint(x: island.minX + 0.25, y: island.midY),
                          NSPoint(x: island.maxX - 0.25, y: island.midY)] {
                check(geometry.allowsHover(at: point, placement: .notch) && geometry.allowsIslandClick(at: point),
                      "each physical edge accepts hover and click")
            }
            for point in [NSPoint(x: island.minX - 0.25, y: island.midY),
                          NSPoint(x: island.maxX, y: island.midY),
                          NSPoint(x: island.midX, y: island.minY),
                          NSPoint(x: island.midX, y: island.maxY + 0.25)] {
                check(!geometry.allowsHover(at: point, placement: .notch) && !geometry.allowsIslandClick(at: point),
                      "each point just outside the physical notch remains inert")
            }
        } else {
            check(island.width == nativeWidth - 2 * inset && island.height == geometry.systemBandHeight + 3 &&
                  island.minY == strip.maxY, "the notchless display keeps its existing fallback target")
        }
        let islandRim = physical ? NSPoint(x: island.midX, y: island.minY - 1)
            : NSPoint(x: island.maxX + 2, y: island.midY)
        let tabShoulder = NSPoint(x: strip.maxX + 3, y: strip.midY)
        let tabRow = NSPoint(x: strip.midX, y: strip.minY - 2)
        check(geometry.allowsHover(at: NSPoint(x: island.midX, y: island.midY), placement: .notch),
              "the physical or fallback island center remains an opening target")
        check(!geometry.allowsHover(at: islandRim, placement: .notch)
              && geometry.allowsHover(at: islandRim, placement: .notch, continuing: true),
              "the trimmed island shoulder still retains an already-open shelf")
        for point in [tabShoulder, tabRow] {
            check(!geometry.allowsHover(at: point, placement: .belowMenuBar)
                  && geometry.allowsHover(at: point, placement: .belowMenuBar, continuing: true)
                  && geometry.approachFrame.contains(point),
                  "trimmed tab-area points keep the old continuation and drag targets")
        }
        check(!geometry.allowsHover(at: NSPoint(x: island.midX, y: island.midY), placement: .manual),
              "manual placement remains inert")
        print("HOVER physical=\(physical) system band=\(geometry.systemBandHeight) opening=\(island.width)×\(island.height) below=94×12")
    }

    private static func checkNativeHapticDriver(_ geometry: NotchDropGeometry) async {
        typealias Pattern = NSHapticFeedbackManager.FeedbackPattern
        typealias Time = NSHapticFeedbackManager.PerformanceTime

        // Observe messages to the real AppKit performer without driving physical hardware.
        let selector = #selector(NSHapticFeedbackPerformer.perform(_:performanceTime:))
        let performer = NSHapticFeedbackManager.defaultPerformer
        guard let performerClass = object_getClass(performer),
              let method = class_getInstanceMethod(performerClass, selector) else {
            fatalError("AppKit haptic performer is unavailable for observation.")
        }
        let implementation = method_getImplementation(method)
        var patterns: [Pattern] = []
        var times: [Time] = []
        var active: [Bool] = []
        let capture: @convention(block) (AnyObject, Pattern.RawValue, Time.RawValue) -> Void = { _, pattern, time in
            MainActor.assumeIsolated {
                if let pattern = Pattern(rawValue: pattern), let time = Time(rawValue: time) {
                    patterns.append(pattern)
                    times.append(time)
                    active.append(keyboardAppIsActive)
                }
            }
        }
        let proxy = imp_implementationWithBlock(capture)
        method_setImplementation(method, proxy)

        let defaults = UserDefaults.standard
        let haptics = NotchShelfPreferences.openingHapticsKey
        let response = "shelfHapticPattern"
        let opening = ShelfHapticFeedback.opening.defaultsKey
        let dragging = ShelfHapticFeedback.dragTarget.defaultsKey
        let previousActive = keyboardAppIsActive
        let preferenceKeys = [haptics, response, opening, dragging]
        for key in preferenceKeys { defaults.removeObject(forKey: key) }
        defer {
            method_setImplementation(method, implementation)
            imp_removeBlock(proxy)
            for key in preferenceKeys { defaults.removeObject(forKey: key) }
            keyboardAppIsActive = previousActive
            defersActivationForHaptics = false
            fixtureMouse = .zero
        }
        let controller = NotchDropController(onDrop: { _, _ in nil }, onStore: { _ in nil },
                                             shelfState: { NotchShelfState() }, onShelfAction: { _ in })
        controller.refresh()
        let hover = NSPoint(x: geometry.hoverFrame.midX, y: geometry.hoverFrame.maxY - 10)
        let drag = NSPoint(x: geometry.dropFrame.midX, y: geometry.dropFrame.midY)
        let file = URL(fileURLWithPath: "/tmp/dc-haptic-fixture.txt")

        keyboardAppIsActive = false
        fixtureMouse = hover
        controller.recheckForCheck()
        try? await Task.sleep(for: .milliseconds(95))
        controller.recheckForCheck()
        controller.recheckForCheck()
        check(patterns == [.levelChange] && active == [false] && controller.isShelfVisible,
              "inactive hover reaches the real AppKit performer exactly once")
        controller.dismissForSettings()

        try? await Task.sleep(for: .milliseconds(160))
        defersActivationForHaptics = true
        controller.showShelf()
        check(patterns == [.levelChange], "manual opening waits for activation before requesting the haptic")
        keyboardAppIsActive = true
        controller.focusKeyboardShelfForCheck()
        controller.focusKeyboardShelfForCheck()
        controller.showShelf()
        check(patterns == [.levelChange, .levelChange] && active == [false, true],
              "keyboard opening reaches the AppKit performer once after activation")
        controller.dismissForSettings()
        defersActivationForHaptics = false
        keyboardAppIsActive = false

        controller.beginSyntheticTextDragForCheck(at: drag)
        controller.resetDragForCheck()
        check(patterns.count == 2, "text drag produces no haptic")
        controller.beginSyntheticDrop(file, at: drag)
        controller.sampleDropForCheck(at: drag)
        controller.resetDragForCheck()
        check(patterns == [.levelChange, .levelChange, .levelChange] && active == [false, true, false],
              "visible file guide reaches the strongest AppKit pattern once")

        var confirmations = 0
        ShelfHapticFeedback.playPreview { confirmations += 1 }
        check(patterns.last == .levelChange && patterns.count == 4 && confirmations == 1,
              "one preview uses the native opening pattern when both events are enabled")

        defaults.set(false, forKey: opening)
        ShelfHapticFeedback.opening.play()
        controller.beginSyntheticDrop(file, at: drag)
        controller.resetDragForCheck()
        ShelfHapticFeedback.playPreview { confirmations += 1 }
        check(patterns.count == 6 && Array(patterns.suffix(2)) == [.levelChange, .levelChange] && confirmations == 2,
              "disabling opening preserves file feedback and the single preview uses the remaining event")

        defaults.set(false, forKey: dragging)
        controller.beginSyntheticDrop(file, at: drag)
        controller.resetDragForCheck()
        ShelfHapticFeedback.playPreview { confirmations += 1 }
        check(patterns.count == 6 && confirmations == 2, "both events off suppress their feedback and the preview")

        defaults.set(true, forKey: opening)
        ShelfHapticFeedback.opening.play()
        controller.beginSyntheticDrop(file, at: drag)
        controller.resetDragForCheck()
        check(patterns.count == 7 && patterns.last == .levelChange, "disabling file feedback leaves opening feedback enabled")

        defaults.set(true, forKey: dragging)
        defaults.set(false, forKey: haptics)
        ShelfHapticFeedback.opening.play()
        controller.beginSyntheticDrop(file, at: drag)
        controller.resetDragForCheck()
        ShelfHapticFeedback.playPreview { confirmations += 1 }
        check(patterns.count == 7 && confirmations == 2 && times.allSatisfy { $0 == .now },
              "the master off state suppresses events and previews, and enabled requests use immediate timing")

        defaults.set(true, forKey: haptics)
        defaults.set("doublePulse", forKey: "shelfHapticResponse")
        defer { defaults.removeObject(forKey: "shelfHapticResponse") }
        ShelfHapticFeedback.opening.play()
        try? await Task.sleep(for: .milliseconds(150))
        check(patterns.count == 8 && patterns.last == .levelChange, "legacy repeat settings produce a single native haptic")
        defaults.set("standard", forKey: response)
        ShelfHapticFeedback.playPreview { confirmations += 1 }
        ShelfHapticFeedback.dragTarget.play()
        try? await Task.sleep(for: .milliseconds(150))
        check(confirmations == 3 && patterns.count == 10 && Array(patterns.suffix(2)) == [.levelChange, .levelChange],
              "a stored legacy standard pattern uses the stronger preview and file feedback")
        defaults.set(false, forKey: haptics)
        ShelfHapticFeedback.playPreview { confirmations += 1 }
        check(confirmations == 3 && patterns.count == 10, "disabled haptics suppress the preview and its confirmation")

    }

    private static func checkAdvancedInteraction(_ geometry: NotchDropGeometry) {
        let defaults = UserDefaults.standard
        let placementKey = ShelfHoverPlacement.defaultsKey
        let hapticsKey = NotchShelfPreferences.openingHapticsKey
        let opening = ShelfHapticFeedback.opening.defaultsKey
        let dragging = ShelfHapticFeedback.dragTarget.defaultsKey
        let previousPlacement = defaults.object(forKey: placementKey)
        let previousHaptics = defaults.object(forKey: hapticsKey)
        let previousOpening = defaults.object(forKey: opening)
        let previousDragging = defaults.object(forKey: dragging)
        let previousMotion = reducesMotion
        defer {
            ShelfAdvancedPreferences.reset()
            defaults.set(previousPlacement, forKey: placementKey)
            defaults.set(previousHaptics, forKey: hapticsKey)
            defaults.set(previousOpening, forKey: opening)
            defaults.set(previousDragging, forKey: dragging)
            fixtureMouse = .zero
            reducesMotion = previousMotion
            systemIndicatorVisible = false
        }
        ShelfAdvancedPreferences.reset()
        defaults.set(false, forKey: hapticsKey)
        defaults.set(ShelfHoverPlacement.notch.rawValue, forKey: placementKey)
        check(ShelfHoverSensitivity.current().dwell == 0.08 && ShelfCloseDelay.current().duration(nearShelf: false) == 0.15 &&
              ShelfCloseDelay.current().duration(nearShelf: true) == 0.32,
              "an existing installation gets the default hover and close behavior")
        let sensitivity = ShelfHoverSensitivity.defaultsKey
        let delay = ShelfCloseDelay.defaultsKey
        for key in [sensitivity, delay] { defaults.set("unknown", forKey: key) }
        check(ShelfHoverSensitivity.current() == .standard && ShelfCloseDelay.current() == .standard,
              "unknown settings fall back to the current defaults")

        reducesMotion = true
        let controller = NotchDropController(onDrop: { _, _ in nil }, onStore: { _ in nil },
                                             shelfState: { NotchShelfState() }, onShelfAction: { _ in }, performHaptic: { _ in })
        controller.refresh()
        let origin = ProcessInfo.processInfo.systemUptime
        let island = geometry.hoverFrame
        let center = NSPoint(x: island.midX, y: island.midY)
        let shoulder = NSPoint(x: island.maxX + 12, y: island.midY)
        func sample(_ point: NSPoint, after elapsed: TimeInterval) {
            fixtureMouse = point
            controller.sampleHoverForCheck(at: origin + elapsed)
        }

        defaults.set(ShelfHoverSensitivity.quick.rawValue, forKey: sensitivity)
        sample(shoulder, after: 0)
        sample(shoulder, after: 0.2)
        check(!controller.isShelfVisible, "faster hover leaves the horizontal activation area unchanged")
        defaults.set(ShelfHoverSensitivity.deliberate.rawValue, forKey: sensitivity)
        sample(center, after: 0.3)
        sample(center, after: 0.45)
        check(!controller.isShelfVisible, "deliberate hover ignores a short pause")
        defaults.set(ShelfHoverSensitivity.quick.rawValue, forKey: sensitivity)
        sample(center, after: 0.46)
        check(controller.isShelfVisible, "a changed hover setting applies during the current dwell")

        defaults.set(ShelfCloseDelay.fourSeconds.rawValue, forKey: delay)
        sample(.zero, after: 1)
        sample(.zero, after: 4.9)
        check(controller.isShelfVisible, "the four-second delay applies even far from the shelf")
        sample(.zero, after: 5.01)
        check(!controller.isShelfVisible, "the four-second delay expires after four seconds")
        controller.openPassiveShelfForCheck()
        sample(.zero, after: 5.1)
        sample(center, after: 6)
        sample(.zero, after: 6.5)
        sample(.zero, after: 9.3)
        check(controller.isShelfVisible, "reentering the shelf resets the close delay")
        defaults.set(ShelfCloseDelay.twoSeconds.rawValue, forKey: delay)
        sample(.zero, after: 9.4)
        check(!controller.isShelfVisible, "a changed close setting applies during the current pointer exit")

        controller.openPassiveShelfForCheck()
        defaults.set(ShelfCloseDelay.brief.rawValue, forKey: delay)
        let activeFrame = controller.activeShelfFrameForCheck
        let near = NSPoint(x: activeFrame.maxX + 20, y: activeFrame.midY)
        sample(near, after: 10)
        sample(near, after: 10.15)
        check(controller.isShelfVisible, "the brief delay still gives extra time near the shelf")
        sample(near, after: 10.22)
        check(!controller.isShelfVisible, "the brief delay closes after the near-shelf allowance")

        controller.openPassiveShelfForCheck()
        let detail = NSView()
        check(controller.showInlineDetail(detail, title: "Fixture", symbol: "pencil", size: NSSize(width: 460, height: 280)),
              "a passive shelf can open an inline editing surface")
        controller.setInlineInteractionHeld(true, for: detail)
        sample(.zero, after: 11)
        sample(.zero, after: 16)
        check(controller.isCurrentInlineDetail(detail), "the shortest delay preserves held inline interactions")
        controller.hideInlineDetail()
        controller.togglePinForCheck()
        sample(.zero, after: 17)
        sample(.zero, after: 22)
        check(controller.isShelfPinned && controller.isShelfVisible, "the shortest delay preserves a pinned shelf")
        systemIndicatorVisible = true
        sample(.zero, after: 23)
        check(!controller.isShelfVisible && !controller.isShelfPinned, "the native HUD still dismisses a pinned shelf immediately")
        systemIndicatorVisible = false
        controller.openPassiveShelfForCheck()
        check(controller.beginNativeTool(), "the shelf can hand off to a native tool")
        sample(.zero, after: 24)
        sample(center, after: 25)
        sample(center, after: 26)
        check(!controller.isShelfVisible && controller.isNativeToolActive, "dwell cannot reopen the shelf during a native handoff")
        controller.endNativeTool()

        defaults.set(false, forKey: opening)
        defaults.set(false, forKey: dragging)
        ShelfAdvancedPreferences.reset()
        check([sensitivity, delay].allSatisfy { defaults.object(forKey: $0) == nil } &&
              [hapticsKey, opening, dragging].allSatisfy { defaults.object(forKey: $0) as? Bool == false } &&
              ShelfHoverPlacement.current() == .notch,
              "restoring shelf behavior preserves haptic off states and hover placement")
    }

    private static func checkOpeningHaptics(_ geometry: NotchDropGeometry) async {
        let defaults = UserDefaults.standard
        let master = NotchShelfPreferences.openingHapticsKey
        let opening = ShelfHapticFeedback.opening.defaultsKey
        let placement = ShelfHoverPlacement.defaultsKey
        let keys = [master, opening, placement]
        let saved = keys.map { defaults.object(forKey: $0) }
        let wasActive = keyboardAppIsActive
        defer {
            for (key, value) in zip(keys, saved) { defaults.set(value, forKey: key) }
            keyboardAppIsActive = wasActive
            defersActivationForHaptics = false
            fixtureMouse = .zero
        }
        defaults.set(true, forKey: master)
        defaults.set(true, forKey: opening)
        defaults.set(ShelfHoverPlacement.notch.rawValue, forKey: placement)

        var events: [ShelfHapticFeedback] = []
        let controller = NotchDropController(onDrop: { _, _ in nil }, onStore: { _ in nil },
                                             shelfState: { NotchShelfState() }, onShelfAction: { _ in },
                                             performHaptic: { events.append($0) })
        controller.refresh()
        let hover = NSPoint(x: geometry.hoverFrame.midX, y: geometry.hoverFrame.maxY - 10)
        let start = ProcessInfo.processInfo.systemUptime
        func sample(_ point: NSPoint, after offset: TimeInterval) {
            fixtureMouse = point
            controller.sampleHoverForCheck(at: start + offset)
        }
        func startClosing(after offset: TimeInterval) {
            controller.settleForCheck()
            sample(.zero, after: offset)
            sample(.zero, after: offset + 0.6)
            check(!controller.isShelfVisible && controller.shelfWindowForCheck.isVisible,
                  "the shelf is still on screen while closing")
        }

        sample(hover, after: 0)
        sample(hover, after: 0.2)
        check(controller.isShelfVisible && events == [.opening], "first hover emits one opening haptic")

        try? await Task.sleep(for: .milliseconds(160))
        startClosing(after: 1)
        sample(hover, after: 1.7)
        sample(hover, after: 1.8)
        check(controller.isShelfVisible && events == [.opening, .opening],
              "hover reversals emit one opening haptic")

        startClosing(after: 2)
        sample(hover, after: 2.7)
        check(controller.isShelfVisible && events == [.opening, .opening],
              "a fast second reversal expands without an additional pulse")

        try? await Task.sleep(for: .milliseconds(160))
        startClosing(after: 3)
        controller.beginSyntheticTextDragForCheck(at: hover)
        sample(hover, after: 3.7)
        check(!controller.isShelfVisible, "hover cannot reopen the shelf during an active drag")
        controller.resetDragForCheck()
        sample(hover, after: 3.8)
        sample(hover, after: 3.9)
        check(controller.isShelfVisible && events == [.opening, .opening, .opening],
              "hover re-entry after a drag reverses close once")

        try? await Task.sleep(for: .milliseconds(160))
        defaults.set(false, forKey: opening)
        startClosing(after: 4)
        sample(hover, after: 4.7)
        check(controller.isShelfVisible && events == [.opening, .opening, .opening],
              "disabled opening haptics stay silent on a reversal")

        defaults.set(true, forKey: opening)
        try? await Task.sleep(for: .milliseconds(160))
        startClosing(after: 5)
        defersActivationForHaptics = true
        keyboardAppIsActive = false
        controller.showShelf()
        check(controller.isShelfVisible && controller.isKeyboardSession && events.count == 3,
              "keyboard reopen waits for activation before playing a haptic")
        keyboardAppIsActive = true
        controller.focusKeyboardShelfForCheck()
        controller.focusKeyboardShelfForCheck()
        controller.showShelf()
        check(events == [.opening, .opening, .opening, .opening],
              "keyboard reopen emits one opening haptic after activation")
        controller.dismissForSettings()
    }

    private static func checkDefaultHoverEntry(_ geometry: NotchDropGeometry) async {
        var pulses = 0
        let haptics = NotchShelfPreferences.openingHapticsKey
        UserDefaults.standard.set(true, forKey: haptics)
        defer { UserDefaults.standard.removeObject(forKey: haptics) }
        let controller = NotchDropController(onDrop: { _, _ in nil }, onStore: { _ in nil },
                                             shelfState: { NotchShelfState() }, onShelfAction: { _ in }, performHaptic: { _ in pulses += 1 })
        controller.refresh()
        let island = geometry.hoverFrame
        let requests = activationRequests
        defer { fixtureMouse = .zero; expandedSystemSurface = false; systemIndicatorVisible = false }

        func dwell(at point: NSPoint) async {
            fixtureMouse = point
            controller.recheckForCheck()
            try? await Task.sleep(for: .milliseconds(95))
            controller.recheckForCheck()
        }

        await dwell(at: NSPoint(x: island.maxX + 12, y: island.maxY - 10))
        check(!controller.isShelfVisible, "ordinary menu bar hover does not open the shelf")
        let lane = geometry.belowMenuBarHoverFrame
        let tabCenter = NSPoint(x: lane.midX, y: lane.midY)
        await dwell(at: tabCenter)
        check(!controller.isShelfVisible && pulses == 0, "central tab below the island remains outside default hover entry")
        let center = NSPoint(x: island.midX, y: island.maxY - 10)
        let formerIslandEdge = geometry.allowsIslandClick(at: center)
            ? NSPoint(x: island.midX, y: island.minY - 1)
            : NSPoint(x: island.maxX + 2, y: island.midY)
        for point in [formerIslandEdge, NSPoint(x: lane.maxX + 3, y: lane.midY),
                      NSPoint(x: lane.midX, y: lane.minY - 2)] {
            await dwell(at: point)
            check(!controller.isShelfVisible && pulses == 0, "dwelling in a trimmed tab-area point does not open the shelf")
        }
        fixtureMouse = center
        controller.recheckForCheck()
        check(!controller.isShelfVisible, "central hover waits for the existing dwell")
        await dwell(at: center)
        check(controller.isShelfVisible && !controller.isKeyboardSession && activationRequests == requests,
              "central island entry opens the default shelf without application activation")
        check(pulses == 1, "opening from hover sends exactly one haptic")
        await dwell(at: formerIslandEdge)
        try? await Task.sleep(for: .milliseconds(335))
        controller.recheckForCheck()
        check(controller.isShelfVisible && pulses == 1, "the old island shoulder holds an already-open shelf past the normal leave grace")
        await dwell(at: center)
        controller.refresh()
        check(pulses == 1, "dwelling and refreshing an open shelf never repeat the haptic")
        systemIndicatorVisible = true
        controller.recheckForCheck()
        check(!controller.isShelfVisible && controller.shelfWindowForCheck.frame.maxY == geometry.shelfTop,
              "a window-backed system indicator closes the passive shelf without moving it")
        systemIndicatorVisible = false
        await dwell(at: center)
        check(!controller.isShelfVisible && pulses == 1, "a stationary pointer cannot reopen after the indicator clears")
        await dwell(at: .zero)
        await dwell(at: center)
        check(controller.isShelfVisible && pulses == 2, "leaving and hovering again opens at the original anchor")
        expandedSystemSurface = true
        await dwell(at: center)
        check(!controller.isShelfVisible && activationRequests == requests,
              "an expanded system surface wins while the pointer is in the island")
        fixtureMouse = .zero
        expandedSystemSurface = false
        controller.recheckForCheck()
        UserDefaults.standard.set(false, forKey: haptics)
        UserDefaults.standard.set(ShelfHoverPlacement.belowMenuBar.rawValue, forKey: ShelfHoverPlacement.defaultsKey)
        defer { UserDefaults.standard.removeObject(forKey: ShelfHoverPlacement.defaultsKey) }
        controller.refresh()
        await dwell(at: tabCenter)
        check(controller.isShelfVisible && pulses == 2 && controller.shelfWindowForCheck.frame.maxY == geometry.shelfTop,
              "the optional below-island hover still opens at the original anchor")
    }

    private static func checkIndependentHoverPolling(_ geometry: NotchDropGeometry) async {
        let island = geometry.hoverFrame
        let center = NSPoint(x: island.midX, y: island.midY)
        guard geometry.allowsIslandClick(at: center) else { return }
        let preferences = UserDefaults.standard
        let placementKey = ShelfHoverPlacement.defaultsKey
        let previousPlacement = preferences.object(forKey: placementKey)
        preferences.set(ShelfHoverPlacement.notch.rawValue, forKey: placementKey)
        let controller = NotchDropController(onDrop: { _, _ in nil }, onStore: { _ in nil },
                                             shelfState: { NotchShelfState() }, onShelfAction: { _ in }, performHaptic: { _ in })
        let adjacentTab = NSPoint(x: island.midX, y: island.minY - 1)
        let left = NSPoint(x: island.minX + 0.5, y: island.maxY)
        let right = NSPoint(x: island.maxX - 0.5, y: island.minY + 0.5)
        fixtureMouse = adjacentTab
        controller.refresh()
        controller.setHoverPollingForCheck(true)
        defer {
            controller.setHoverPollingForCheck(false)
            controller.dismissForSettings()
            fixtureMouse = .zero
            fixtureLeft = false
            systemIndicatorVisible = false
            preferences.set(previousPlacement, forKey: placementKey)
        }

        func waitForVisibility(_ visible: Bool) async -> Bool {
            for _ in 0..<30 {
                if controller.isShelfVisible == visible { return true }
                try? await Task.sleep(for: .milliseconds(20))
            }
            return false
        }

        try? await Task.sleep(for: .milliseconds(200))
        check(!controller.isShelfVisible, "polling never opens one point below the physical edge in the adjacent tab row")
        fixtureMouse = left
        let leftOpened = await waitForVisibility(true)
        check(leftOpened, "a quick jump to the upper left and stop opens via the actual polling timer alone")
        controller.dismissForSettings()
        try? await Task.sleep(for: .milliseconds(200))
        check(!controller.isShelfVisible, "explicit dismissal remains suppressed under a stationary pointer")
        fixtureMouse = adjacentTab
        try? await Task.sleep(for: .milliseconds(110))
        fixtureMouse = right
        let rightOpened = await waitForVisibility(true)
        check(rightOpened, "a short exit just below the notch re-arms hover at the opposite physical edge")

        systemIndicatorVisible = true
        let hudClosed = await waitForVisibility(false)
        check(hudClosed, "a window-backed HUD still takes priority during timer-driven hover")
        systemIndicatorVisible = false
        try? await Task.sleep(for: .milliseconds(270))
        check(!controller.isShelfVisible, "HUD expiry does not reopen the shelf while the pointer stays in the notch")
        fixtureMouse = adjacentTab
        try? await Task.sleep(for: .milliseconds(110))
        fixtureMouse = center
        let afterHUD = await waitForVisibility(true)
        check(afterHUD, "a normal exit and re-entry after the HUD re-arms hover")

        systemIndicatorVisible = true
        let secondHUDClosed = await waitForVisibility(false)
        check(secondHUDClosed, "a second HUD closes the shelf while the pointer is inside")
        fixtureMouse = adjacentTab
        try? await Task.sleep(for: .milliseconds(200))
        fixtureMouse = right
        try? await Task.sleep(for: .milliseconds(200))
        check(!controller.isShelfVisible, "a re-entry during the HUD remains hidden while the HUD owns the island")
        systemIndicatorVisible = false
        let afterHUDReentry = await waitForVisibility(true)
        check(afterHUDReentry, "an exit and re-entry during the HUD is remembered when the HUD clears")

        fixtureMouse = adjacentTab
        controller.dismissForSettings()
        try? await Task.sleep(for: .milliseconds(110))
        controller.setIndicatorFallbackForCheck(true)
        fixtureMouse = left
        try? await Task.sleep(for: .milliseconds(220))
        check(!controller.isShelfVisible, "the frame-less HUD also blocks a newly parked pointer while active")
        controller.setIndicatorFallbackForCheck(false)
        let afterFallback = await waitForVisibility(true)
        check(afterFallback, "entering from outside during a frame-less HUD works after it clears without a second exit")
    }

    private static func checkTouchClickCoordinates(_ geometry: NotchDropGeometry) async {
        let center = NSPoint(x: geometry.hoverFrame.midX, y: geometry.hoverFrame.midY)
        check(geometry.allowsIslandClick(at: center), "the touch-coordinate fixture uses the physical notch")
        let defaults = UserDefaults.standard
        let priorPlacement = defaults.object(forKey: ShelfHoverPlacement.defaultsKey)
        let priorCloseDelay = defaults.object(forKey: ShelfCloseDelay.defaultsKey)
        defaults.set(ShelfHoverPlacement.manual.rawValue, forKey: ShelfHoverPlacement.defaultsKey)
        defaults.set(ShelfCloseDelay.standard.rawValue, forKey: ShelfCloseDelay.defaultsKey)
        defer {
            defaults.set(priorPlacement, forKey: ShelfHoverPlacement.defaultsKey)
            defaults.set(priorCloseDelay, forKey: ShelfCloseDelay.defaultsKey)
            fixtureMouse = .zero
            fixtureLeft = false
        }
        let controller = NotchDropController(onDrop: { _, _ in nil }, onStore: { _ in nil },
                                             shelfState: { NotchShelfState() }, onShelfAction: { _ in },
                                             performHaptic: { _ in })
        defer {
            controller.setHoverPollingForCheck(false)
            controller.dismissForSettings()
        }
        controller.refresh()
        controller.setHoverPollingForCheck(true)
        controller.islandTouchClickForCheck(.leftMouseDown, at: center, pointer: .zero)
        controller.islandTouchClickForCheck(.leftMouseUp, at: center, pointer: .zero)
        try? await Task.sleep(for: .milliseconds(130))
        check(controller.isShelfVisible && !controller.isShelfPinned,
              "a mouse-compatible tap opens at its event coordinates with a stale system cursor")
        try? await Task.sleep(for: .milliseconds(1_550))
        check(controller.isShelfVisible && !controller.isShelfPinned,
              "the real hover timer keeps the press-opened shelf visible for 1.5 seconds with a stale cursor")
        controller.settleForCheck()
        let window = controller.shelfWindowForCheck
        let files = button(in: window.contentView!, labeled: DCText("파일"))!
        let local = files.convert(NSPoint(x: files.bounds.midX, y: files.bounds.midY), to: nil)
        controller.shelfMouseForCheck(.leftMouseDown, at: local, pointer: .zero)
        controller.shelfMouseForCheck(.leftMouseUp, at: local, pointer: .zero)
        files.performClick(nil)
        try? await Task.sleep(for: .milliseconds(400))
        check(controller.isShelfVisible && !controller.isShelfPinned && !controller.isDashboardVisible,
              "the Files control changes tabs and the real hover timer keeps the new tab open after its press")
        fixtureMouse = NSPoint(x: 10, y: 10)
        try? await Task.sleep(for: .milliseconds(400))
        check(controller.isShelfVisible, "moving the pointer outside the shelf does not count as entering it")
        fixtureMouse = window.convertPoint(toScreen: local)
        try? await Task.sleep(for: .milliseconds(100))
        fixtureMouse = .zero
        try? await Task.sleep(for: .milliseconds(400))
        check(!controller.isShelfVisible, "the real hover timer closes after the pointer enters and then leaves the shelf")
        await finishKeyboardDismissal(controller)

        controller.islandTouchClickForCheck(.leftMouseDown, at: center, pointer: .zero)
        controller.islandTouchClickForCheck(.leftMouseUp, at: center, pointer: .zero)
        try? await Task.sleep(for: .milliseconds(160))
        check(controller.isShelfVisible, "the press hold is restored on a new tap")
        controller.globalKeyForCheck(key("\u{1B}", code: 53, to: window))
        await finishKeyboardDismissal(controller)
        check(!controller.isShelfVisible, "the existing global Escape handler dismisses an unfocused press-opened shelf")

        controller.islandMouseForCheck(.leftMouseDown, at: center)
        controller.islandMouseForCheck(.leftMouseUp, at: center)
        fixtureMouse = .zero
        try? await Task.sleep(for: .milliseconds(135))
        check(controller.isShelfVisible && !controller.isShelfPinned,
              "an ordinary click still opens even if the pointer leaves during the native-priority delay")
        try? await Task.sleep(for: .milliseconds(375))
        check(!controller.isShelfVisible, "an ordinary click followed by a quick pointer exit closes after the usual grace period")
        await finishKeyboardDismissal(controller)

        defaults.set(ShelfHoverPlacement.notch.rawValue, forKey: ShelfHoverPlacement.defaultsKey)
        controller.refresh()
        controller.islandTouchClickForCheck(.leftMouseDown, at: center, pointer: center)
        controller.islandTouchClickForCheck(.leftMouseUp, at: center, pointer: center)
        try? await Task.sleep(for: .milliseconds(160))
        check(controller.isShelfVisible, "island mode opens by primary press with the pointer on the notch")
        controller.islandTouchClickForCheck(.leftMouseDown, at: .zero, pointer: center)
        controller.islandTouchClickForCheck(.leftMouseUp, at: .zero, pointer: center)
        try? await Task.sleep(for: .milliseconds(450))
        check(!controller.isShelfVisible && !controller.isShelfPinned,
              "an outside tap dismisses without hover reopening under a stale cursor on the notch")
    }

    private static func checkWideIslandZone(_ geometry: NotchDropGeometry) async {
        let frame = geometry.hoverFrame
        let center = NSPoint(x: frame.midX, y: frame.midY)
        guard geometry.allowsIslandClick(at: center), frame.width < 117 else { return }
        let wide = ShelfHoverPlacement.wideIsland
        let left = NSPoint(x: frame.midX - 58.5, y: frame.maxY)
        let right = NSPoint(x: frame.midX + 58.25, y: frame.minY + 0.25)
        let outside = NSPoint(x: frame.midX + 58.5, y: frame.midY)
        let below = NSPoint(x: frame.midX, y: frame.minY)
        check([left, right].allSatisfy { geometry.allowsHover(at: $0, placement: wide) },
              "wide island hover reaches both wings inside a centered 117-point zone")
        check([outside, below].allSatisfy { !geometry.allowsHover(at: $0, placement: wide) },
              "the wide opening zone ends at 117 points and keeps the island height")
        for placement in [ShelfHoverPlacement.notch, .belowMenuBar, .manual] {
            check([left, right].allSatisfy { !geometry.allowsHover(at: $0, placement: placement) },
                  "\(placement.rawValue) mode keeps existing hover width")
        }
        fixtureNotchless = true
        let fallback = NotchDropGeometry.current()!
        fixtureNotchless = false
        check(!fallback.allowsHover(at: right, placement: wide) && !fallback.allowsIslandClick(at: center),
              "the wide option does not widen or enable clicks on a notchless display")

        let defaults = UserDefaults.standard
        let priorPlacement = defaults.object(forKey: ShelfHoverPlacement.defaultsKey)
        let controller = NotchDropController(onDrop: { _, _ in nil }, onStore: { _ in nil },
                                             shelfState: { NotchShelfState() }, onShelfAction: { _ in },
                                             performHaptic: { _ in })
        defer {
            controller.dismissForSettings()
            defaults.set(priorPlacement, forKey: ShelfHoverPlacement.defaultsKey)
            fixtureMouse = .zero
            fixtureLeft = false
        }
        for placement in [ShelfHoverPlacement.notch, .belowMenuBar, .manual, wide] {
            defaults.set(placement.rawValue, forKey: ShelfHoverPlacement.defaultsKey)
            controller.refresh()
            controller.islandMouseForCheck(.leftMouseDown, at: right)
            controller.islandMouseForCheck(.leftMouseUp, at: right)
            try? await Task.sleep(for: .milliseconds(145))
            check(!controller.isShelfVisible, "\(placement.rawValue) mode does not open on a menu-bar press beside the notch")
            controller.islandMouseForCheck(.leftMouseDown, at: center)
            controller.islandMouseForCheck(.leftMouseUp, at: center)
            try? await Task.sleep(for: .milliseconds(145))
            check(controller.isShelfVisible, "\(placement.rawValue) mode opens on a press inside the physical notch")
            controller.dismissForSettings()
        }
        controller.islandMouseForCheck(.leftMouseDown, at: right)
        controller.islandMouseForCheck(.leftMouseUp, at: right)
        controller.sampleHoverForCheck(at: 100)
        controller.sampleHoverForCheck(at: 101)
        check(!controller.isShelfVisible, "a press beside the notch does not turn into a Wide Island hover open while the pointer stays there")
        fixtureMouse = .zero
        controller.sampleHoverForCheck(at: 102)
        fixtureMouse = right
        controller.sampleHoverForCheck(at: 103)
        check(!controller.isShelfVisible, "Wide Island still waits for hover dwell after a new entry")
        controller.sampleHoverForCheck(at: 103 + ShelfHoverSensitivity.current().dwell + 0.01)
        check(controller.isShelfVisible && controller.shelfWindowForCheck.frame.midX == geometry.dropFrame.midX &&
              controller.shelfWindowForCheck.frame.maxY == geometry.shelfTop,
              "Wide Island opens after hover dwell at the physical shelf anchor")
    }

    private static func checkWideIslandLocalization() {
        let defaults = UserDefaults.standard
        let key = DCLanguage.defaultsKey
        let saved = defaults.object(forKey: key)
        defer { defaults.set(saved, forKey: key) }
        let label = "넓은 아일랜드"
        let help = "시스템 활동으로 아일랜드가 넓어질 때를 위한 고정된 포인터 범위입니다. 클릭으로 열려면 아일랜드 자체를 누르세요."
        defaults.set(DCLanguage.korean.rawValue, forKey: key)
        check(DCText(label) == label && DCText(help) == help, "Wide Island label and help use Korean in Korean settings")
        defaults.set(DCLanguage.english.rawValue, forKey: key)
        check(DCText(label) == "Wide Island" &&
              DCText(help) == "Uses a fixed wider hover zone for when a system activity expands the island. Click the island itself to open the shelf.",
              "Wide Island label and hover-only help resolve through the English translation table")
    }

    private static func checkIslandClick(_ geometry: NotchDropGeometry) async {
        let center = NSPoint(x: geometry.hoverFrame.midX, y: geometry.hoverFrame.maxY - 10)
        guard geometry.allowsIslandClick(at: center) else { return }
        let defaults = UserDefaults.standard
        let pageKey = "lastNotchShelfPage"
        let savedPage = defaults.object(forKey: pageKey)
        let savedPlacement = defaults.object(forKey: ShelfHoverPlacement.defaultsKey)
        defaults.removeObject(forKey: pageKey)
        defaults.set(ShelfHoverPlacement.manual.rawValue, forKey: ShelfHoverPlacement.defaultsKey)
        defer {
            defaults.set(savedPage, forKey: pageKey)
            defaults.set(savedPlacement, forKey: ShelfHoverPlacement.defaultsKey)
            fixtureMouse = .zero
            fixtureLeft = false
            fixtureNativeIslandControl = false
        }
        var visibleDashboardUpdates = 0
        var pulses = 0
        let controller = NotchDropController(onDrop: { _, _ in nil }, onStore: { _ in nil },
                                             shelfState: { NotchShelfState() }, onShelfAction: { _ in },
                                             onShelfPresented: { visibleDashboardUpdates += 1 }, performHaptic: { _ in pulses += 1 })
        controller.refresh()
        let requests = activationRequests
        let waitForClick = Duration.milliseconds(130)

        func click(at point: NSPoint, modifiers: NSEvent.ModifierFlags = []) async {
            controller.islandMouseForCheck(.leftMouseDown, at: point, modifiers: modifiers)
            controller.islandMouseForCheck(.leftMouseUp, at: point, modifiers: modifiers)
            try? await Task.sleep(for: waitForClick)
        }

        await click(at: NSPoint(x: geometry.belowMenuBarHoverFrame.midX, y: geometry.belowMenuBarHoverFrame.midY))
        await click(at: center, modifiers: .option)
        fixtureNativeIslandControl = true
        await click(at: center)
        fixtureNativeIslandControl = false
        check(!controller.isShelfVisible && visibleDashboardUpdates == 0, "tab-area, modified and native activity clicks never open the shelf")
        controller.islandMouseForCheck(.leftMouseDown, at: center)
        controller.islandMouseForCheck(.leftMouseUp, at: center)
        fixtureNativeIslandControl = true
        try? await Task.sleep(for: waitForClick)
        fixtureNativeIslandControl = false
        check(!controller.isShelfVisible && visibleDashboardUpdates == 0,
              "a native activity that appears after mouse-up vetoes the pending open")

        controller.islandMouseForCheck(.leftMouseDown, at: center)
        controller.islandMouseForCheck(.leftMouseDragged, at: center)
        controller.islandMouseForCheck(.leftMouseUp, at: center)
        try? await Task.sleep(for: waitForClick)
        check(!controller.isShelfVisible, "an island press that becomes a drag never opens the shelf")

        await click(at: center)
        check(!controller.isShelfPinned && controller.isDashboardVisible && visibleDashboardUpdates == 1 &&
              pulses == 1 && activationRequests == requests,
              "a completed island click opens the fresh dashboard without pinning or activating")
        await click(at: center)
        check(controller.isShelfVisible && !controller.isShelfPinned && visibleDashboardUpdates == 1,
              "a second island click leaves the already-open dashboard as it was")
        fixtureMouse = .zero
        controller.recheckForCheck()
        try? await Task.sleep(for: .milliseconds(370))
        controller.recheckForCheck()
        check(!controller.isShelfVisible && !controller.isShelfPinned, "a click-opened shelf closes on normal pointer exit")
        await click(at: center)
        controller.settleForCheck()
        let window = controller.shelfWindowForCheck
        let pin = button(in: window.contentView!, labeled: "선반 고정")!
        pin.performClick(nil)
        check(controller.isShelfPinned && controller.isShelfVisible, "only the pin action sets the pinned state")
        await click(at: center)
        check(controller.isShelfPinned && controller.isShelfVisible, "an island click leaves an existing pin in place")
        fixtureMouse = .zero
        controller.recheckForCheck()
        await click(at: .zero)
        check(controller.isShelfPinned && controller.isShelfVisible, "leaving and clicking outside preserve the pinned shelf")

        reducesMotion = true
        let ordinaryTool = NSView()
        let toolSize = NSSize(width: 418, height: 310)
        check(controller.showInlineDetail(ordinaryTool, title: "Tool", symbol: "square", size: toolSize),
              "a pinned shelf can open an inline tool")
        controller.hideInlineDetail()
        check(controller.isShelfPinned && controller.isShelfVisible, "back from a tool keeps the pinned shelf open")
        reducesMotion = false
        controller.shelfWindowForCheck.sendEvent(key("\u{1B}", code: 53, to: controller.shelfWindowForCheck))
        check(!controller.isShelfPinned && !controller.isShelfVisible, "Escape intentionally closes a pinned shelf")

        await click(at: center)
        pin.performClick(nil)
        let interruptedTool = NSView()
        var dashboardVisibleDuringClosure: Bool?
        check(controller.showInlineDetail(interruptedTool, title: "Tool", symbol: "square", size: toolSize,
                                          onDismiss: { [weak controller] in dashboardVisibleDuringClosure = controller?.isDashboardVisible }),
              "pinned shelf stays open while an inline tool is presenting")
        controller.setIndicatorFallbackForCheck(true)
        check(!controller.isShelfPinned && !controller.isShelfVisible &&
              controller.shelfWindowForCheck.frame.maxY == geometry.shelfTop,
              "a frame-less indicator actively closes the pin without moving the shelf")
        check(interruptedTool.superview == nil && dashboardVisibleDuringClosure == false,
              "indicator dismissal marks the dashboard hidden before the tool can restart its queries")
        await click(at: center)
        check(!controller.isShelfVisible, "a click cannot reopen while a fallback indicator is active")
        controller.setIndicatorFallbackForCheck(false)
        controller.recheckForCheck()
        check(!controller.isShelfVisible && !controller.isShelfPinned, "the pin is not restored when the indicator ends")
        await click(at: center)
        check(!controller.isShelfPinned && controller.isDashboardVisible,
              "a fresh explicit island click reopens without pinning after the indicator clears")
        pin.performClick(nil)
        systemIndicatorVisible = true
        controller.recheckForCheck()
        check(!controller.isShelfPinned && !controller.isShelfVisible &&
              controller.shelfWindowForCheck.frame.maxY == geometry.shelfTop,
              "a window-backed indicator also closes a pinned shelf without changing its anchor")
        systemIndicatorVisible = false
        await click(at: center)
        pin.performClick(nil)
        controller.dismissForSettings()
        check(!controller.isShelfPinned && !controller.isShelfVisible, "explicit Settings dismisses the pinned shelf")

        controller.showShelf(page: .dashboard)
        for _ in NotchShelfState().pages { window.selectNextKeyView(nil) }
        guard let focusedPin = window.firstResponder as? NSButton, focusedPin === pin else {
            fatalError("Keyboard navigation did not reach the shelf pin")
        }
        pin.performClick(nil)
        check(controller.isShelfPinned, "the real shelf pin action is reachable from the keyboard")
        pin.performClick(nil)
        check(!controller.isShelfPinned && controller.isShelfVisible,
              "the focused pin action resumes normal shelf behavior")

        if let finder = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.finder").first {
            let previousForeground = frontmostApplication
            let previousActive = keyboardAppIsActive
            frontmostApplication = finder
            controller.showShelf(page: .dashboard)
            pin.performClick(nil)
            let returns = restorationRequests
            controller.setIndicatorFallbackForCheck(true)
            check(!controller.isShelfVisible && !controller.isShelfPinned && restorationRequests == returns + 1 &&
                  restoredApplication === finder, "a volume indicator also returns a keyboard pin to its prior application")
            controller.setIndicatorFallbackForCheck(false)
            frontmostApplication = previousForeground
            keyboardAppIsActive = previousActive
        }
    }

    private static func checkInlineDetails(_ geometry: NotchDropGeometry) async {
        fixtureMouse = NSPoint(x: geometry.hoverFrame.midX, y: geometry.shelfTop - 30)
        let originalForeground = frontmostApplication
        let originalActive = keyboardAppIsActive
        defer {
            fixtureMouse = .zero
            reducesMotion = false
            frontmostApplication = originalForeground
            keyboardAppIsActive = originalActive
        }
        var presented = 0
        var dismissed: [String] = []
        var actions: [NotchShelfAction] = []
        var sharing = false
        var state = NotchShelfState()
        let controller = NotchDropController(onDrop: { _, _ in nil }, onStore: { _ in nil },
                                             shelfState: { state }, onShelfAction: { actions.append($0) },
                                             onShelfPresented: { presented += 1 }, shareInProgress: { sharing })
        controller.refresh()
        controller.showShelf(page: .dashboard)
        controller.settleForCheck()
        let window = controller.shelfWindowForCheck
        let origin = window.firstResponder
        let initial = NSSize(width: 510, height: 440)
        let note = NSView()
        let field = NSTextField(string: "Unsent note")
        field.frame = NSRect(x: 12, y: 12, width: 120, height: 24)
        note.addSubview(field)
        check(!controller.showInlineDetail(note, title: "Note", symbol: "note", size: NSSize(width: CGFloat.infinity, height: 110)),
              "an invalid detail request leaves the current shelf unchanged")

        check(controller.showInlineDetail(note, title: "Note", symbol: "note", size: initial,
                                          focusesInput: true, onDismiss: { dismissed.append("note") }),
              "a detail opens in the existing visible shelf")
        check(note.window === window && controller.isCurrentInlineDetail(note) && !controller.isDashboardVisible && presented == 1 &&
              controller.inlineMotionInProgressForCheck && field.currentEditor() != nil,
              "the same panel focuses inline input and no longer reports Dashboard visible")
        check(note.frame.size == NSSize(width: initial.width - 24, height: initial.height - 54),
              "destination has its final reading width before the first frame, so Calendar never passes through its narrow layout")
        guard let root = window.contentView as? NotchShelfPanelRoot, let surface = root.activeDetailSurface else {
            fatalError("Opening a detail must select its input surface")
        }
        let centerHit = root.hitTest(NSPoint(x: root.bounds.midX, y: root.bounds.midY))
        check(centerHit == nil || centerHit === surface || centerHit?.isDescendant(of: surface) == true,
              "the first frame of a forward transition cannot dispatch a second click to the old Home tiles")
        controller.sampleInlineMotionForCheck(after: 0.092)
        FileHandle.standardError.write(Data("Inline expand sample \(window.frame), expected top \(geometry.shelfTop) and center \(geometry.dropFrame.midX), content opacity \(controller.detailOpacityForCheck)\n".utf8))
        check(window.frame.maxY == geometry.shelfTop && window.frame.midX == geometry.dropFrame.midX &&
              window.frame.width > NotchShelfView.bodySize(for: state, page: .dashboard).width && window.frame.width < initial.width,
              "the gradual resize preserves the island top and center throughout")
        check(controller.detailOpacityForCheck > 0.2 && controller.detailOpacityForCheck < 1 && note.window === window,
              "destination detail content is visible during the anchored expansion")
        controller.sampleInlineMotionForCheck(after: 0.26)
        check(window.frame.size == initial && note.frame.size == NSSize(width: initial.width - 24, height: initial.height - 54),
              "the detail receives the requested panel dimensions and the common insets")
        state.theme = .light
        controller.refresh()
        check(note.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .aqua,
              "visible inline content adopts the explicitly chosen light theme")

        reducesMotion = true
        let resized = NSSize(width: 520, height: 400)
        controller.resizeInlineDetail(note, to: resized)
        controller.resizeInlineDetail(note, to: NSSize(width: resized.width + 0.01, height: resized.height))
        check(window.frame.size == resized && !controller.inlineMotionInProgressForCheck,
              "Reduce Motion resizes immediately and ignores requests within the same backing pixel")

        let prompter = NSView()
        check(controller.showInlineDetail(prompter, title: "Prompter", symbol: "text.alignleft",
                                          size: NSSize(width: 425, height: 240),
                                          onDismiss: { dismissed.append("prompter") }, pushes: true) &&
              note.superview == nil && controller.isCurrentInlineDetail(prompter),
              "a pushed detail preserves the inactive note instance offscreen")
        controller.resizeInlineDetail(note, to: initial)
        check(window.frame.size == resized, "a short nested detail keeps its parent's width and height, including after stale callbacks")
        controller.setInlineReading(true, for: note)
        check(controller.isKeyboardSession, "a stale view cannot relinquish the current keyboard session")
        controller.setInlineReading(true, for: prompter)
        controller.changeSpaceForCheck()
        controller.islandMouseForCheck(.leftMouseDown, at: .zero)
        controller.islandMouseForCheck(.leftMouseUp, at: .zero)
        controller.recheckForCheck()
        check(controller.isCurrentInlineDetail(prompter) && !controller.isKeyboardSession,
              "reading survives an ordinary Space transition and outside click without holding keyboard focus")
        controller.setInlineReading(false, for: prompter)
        check(controller.isKeyboardSession, "returning to the prompter editor restores its keyboard session")

        window.sendEvent(key("\u{1B}", code: 53, to: window))
        check(controller.isCurrentInlineDetail(note) && dismissed == ["prompter"] && field.currentEditor() != nil &&
              field.stringValue == "Unsent note" && window.frame.size == resized,
              "Escape pops one detail and restores the original note, focus and dimensions")
        let back = button(in: window.contentView!, labeled: "뒤로")!
        check(back.title.isEmpty && !back.isBordered && back.frame.size == NSSize(width: 32, height: 32),
              "the native Back control shows only a chevron with an accessible 32-point hit area")
        check(window.makeFirstResponder(back), "the keyboard can focus the Back control")
        window.sendEvent(key("\r", code: 36, to: window))
        check(!controller.isInlineDetailVisible && controller.isDashboardVisible && window.firstResponder === origin &&
              dismissed == ["prompter", "note"] && note.superview == nil && presented == 2,
              "Return on focused Back returns to the original page and focus, dismissing exactly once")
        controller.performShelfActionForCheck(.setTools([.quickNote]))
        check(controller.isDashboardVisible && actions == [.setTools([.quickNote])], "tool editing is forwarded without dismissing the shelf")

        state.theme = .island
        check(controller.showInlineDetail(note, title: "Note", symbol: "note", size: initial),
              "detail is ready before testing its animated Back")
        reducesMotion = false
        controller.hideInlineDetail()
        controller.sampleInlineMotionForCheck(after: 0.082)
        let midBack = window.frame
        let backOpacity = controller.normalShelfOpacityForCheck
        FileHandle.standardError.write(Data("Inline Back sample \(midBack), expected top \(geometry.shelfTop) and center \(geometry.dropFrame.midX), page opacity \(backOpacity)\n".utf8))
        check(note.superview == nil && !controller.shelfAcceptsClicksForCheck &&
              midBack.width < initial.width && midBack.width > NotchShelfView.bodySize(for: state, page: .dashboard).width &&
              midBack.maxY == geometry.shelfTop && midBack.midX == geometry.dropFrame.midX &&
              backOpacity > 0.35 && backOpacity < 1,
              "Back shows the original page during the actual resize and blocks transitional mouse targets")
        let normalSurface = controller.normalSurfaceForCheck
        let outgoingSurface = controller.inlineSurfaceForCheck
        let normalRim = normalSurface.sublayers!.compactMap { $0 as? CAShapeLayer }.first { $0.lineWidth == 2 }!
        let outgoingRim = outgoingSurface.sublayers!.compactMap { $0 as? CAShapeLayer }.first { $0.lineWidth == 2 }!
        let normalMask = normalSurface.mask as! CAShapeLayer
        let outerPath = normalMask.path!
        check(normalSurface.opacity == 1 && normalSurface.backgroundColor == NSColor.black.cgColor &&
              normalMask.opacity == 1 && normalRim.opacity == 1 && !normalRim.isHidden &&
              CFEqual(outerPath, normalRim.path) && outerPath.boundingBoxOfPath.size == midBack.size &&
              outgoingSurface.backgroundColor == nil && outgoingRim.isHidden &&
              abs(CGFloat(outgoingSurface.opacity) + backOpacity - 1) < 0.01,
              "Back keeps one opaque black surface and outline at the animated bounds while content crossfades")
        for theme in [NotchShelfTheme.light, .system] {
            state.theme = theme
            controller.refresh()
            check(normalSurface.opacity == 1 && normalSurface.backgroundColor != NSColor.black.cgColor &&
                  !normalRim.isHidden && normalMask.path?.boundingBoxOfPath.size == midBack.size &&
                  outgoingSurface.backgroundColor == nil && outgoingRim.isHidden,
                  "Back keeps one themed surface during a \(theme.rawValue) theme change")
        }
        state.theme = .island
        check(controller.showInlineDetail(prompter, title: "Next", symbol: "text.alignleft", size: resized),
              "a new detail may interrupt the animated Back")
        let animationDeadline = ContinuousClock.now + .seconds(1)
        while controller.inlineMotionInProgressForCheck && ContinuousClock.now < animationDeadline {
            try? await Task.sleep(for: .milliseconds(16))
        }
        check(!controller.inlineMotionInProgressForCheck && controller.isCurrentInlineDetail(prompter) && window.frame.size == resized &&
              controller.shelfAcceptsClicksForCheck && !controller.isDashboardVisible &&
              outgoingSurface.opacity == 1 && outgoingSurface.backgroundColor == NSColor.black.cgColor && !outgoingRim.isHidden,
              "an interrupted Back completion cannot overwrite newer detail content")
        reducesMotion = true
        controller.hideInlineDetail()
        check(!controller.inlineMotionInProgressForCheck && controller.normalShelfOpacityForCheck == 1 &&
              normalSurface.backgroundColor == NSColor.black.cgColor &&
              normalMask.path?.boundingBoxOfPath.size == NotchShelfView.bodySize(for: state, page: .dashboard),
              "Reduce Motion restores the normal outline and full content immediately")

        check(controller.showInlineDetail(prompter, title: "Mirror", symbol: "camera", size: initial,
                                          onDismiss: { dismissed.append("mirror") }), "an inline camera detail opens")
        controller.setInlineInteractionHeld(true, for: prompter)
        controller.islandMouseForCheck(.leftMouseDown, at: .zero)
        controller.islandMouseForCheck(.leftMouseUp, at: .zero)
        controller.recheckForCheck()
        check(controller.isCurrentInlineDetail(prompter), "a camera permission alert can hold the same detail while focus leaves")
        controller.setIndicatorFallbackForCheck(true)
        check(!controller.isShelfVisible && !controller.isInlineDetailVisible && prompter.superview == nil &&
              dismissed.last == "mirror", "the HUD overrides a held detail and removes its hosted view")
        controller.setIndicatorFallbackForCheck(false)

        controller.showShelf(page: .tray)
        controller.settleForCheck()
        let trayOrigin = window.firstResponder
        check(controller.showInlineDetail(note, title: "Files", symbol: "folder", size: initial, focusesInput: true),
              "inline file browser opens from Tray")
        check(controller.beginNativeTool() && !controller.isInlineDetailVisible && !controller.isShelfVisible,
              "native picker hands off only after disposing the inline browser")
        controller.endNativeTool()
        check(controller.isShelfVisible && !controller.isInlineDetailVisible && window.firstResponder === trayOrigin,
              "native cancel returns to the originating shelf page and control")
        controller.dismissForSettings()
        controller.openPassiveShelfForCheck()
        let requestsBeforePassiveDetail = activationRequests
        check(controller.showInlineDetail(note, title: "Files", symbol: "folder", size: initial) &&
              !controller.isKeyboardSession && activationRequests == requestsBeforePassiveDetail &&
              (window.firstResponder as? NSButton)?.accessibilityLabel() == "뒤로",
              "passive read-only detail places keyboard focus on Back without activating the app")
        check(controller.beginNativeTool() && !controller.isShelfVisible, "passively opened file browser hands off to native picker")
        controller.endNativeTool()
        check(controller.isShelfVisible && controller.isKeyboardSession && !controller.isInlineDetailVisible &&
              window.firstResponder === trayOrigin, "cancel after a passive detail also returns to its originating tab")

        let pickerFrame = NSRect(x: geometry.dropFrame.midX - 200, y: geometry.shelfTop - 410, width: 400, height: 80)
        let picker = makeFixtureWindow(pickerFrame)
        picker.title = "AirDrop"
        picker.orderFrontRegardless()
        sharing = true
        check(!controller.showInlineDetail(note, title: "Files", symbol: "folder", size: initial) &&
              controller.isShelfVisible, "a picker intersecting only the expanded destination vetoes inline opening")
        sharing = false
        picker.orderOut(nil)

        check(controller.showInlineDetail(note, title: "Files", symbol: "folder", size: initial,
                                          onDismiss: { dismissed.append("files") }), "inline browser reopens after the picker goes away")
        check(controller.showInlineDetail(prompter, title: "Editor", symbol: "note", size: resized,
                                          onDismiss: { dismissed.append("editor") }, pushes: true), "a second detail enters the inline stack")
        controller.suspendForCheck()
        check(!controller.isShelfVisible && !controller.isInlineDetailVisible && dismissed.suffix(2) == ["editor", "files"] &&
              note.superview == nil && prompter.superview == nil, "session suspension disposes the entire detail stack from top down")
    }

    private static func checkReopeningAndFeedback(_ geometry: NotchDropGeometry) async {
        let defaults = UserDefaults.standard
        let keys = [ShelfOpeningScreen.defaultsKey, "lastNotchShelfPage", "lastNotchShelfDetail"]
        let originals = keys.map { defaults.object(forKey: $0) }
        let priorMotion = reducesMotion
        defer {
            for (key, value) in zip(keys, originals) { defaults.set(value, forKey: key) }
            reducesMotion = priorMotion
            fixtureMouse = .zero
        }
        reducesMotion = true
        defaults.set(ShelfOpeningScreen.last.rawValue, forKey: ShelfOpeningScreen.defaultsKey)
        defaults.set("askAI", forKey: "lastNotchShelfDetail")
        defaults.set(NotchShelfPage.tools.rawValue, forKey: "lastNotchShelfPage")
        var state = NotchShelfState()
        state.showsAskAI = true
        state.tools = [.askAI]
        weak var shelf: NotchDropController?
        var asksOpened = 0
        let controller = NotchDropController(onDrop: { _, _ in nil }, onStore: { _ in nil },
                                             shelfState: { state }, onShelfAction: { action in
            if action == .openAskAI, let shelf {
                asksOpened += 1
                _ = shelf.showInlineDetail(NSView(), title: "Ask AI", symbol: "sparkles",
                                           size: NSSize(width: 436, height: 260), focusesInput: true)
            }
        })
        check(defaults.object(forKey: "lastNotchShelfDetail") == nil &&
              defaults.string(forKey: "lastNotchShelfPage") == NotchShelfPage.tools.rawValue,
              "upgrading removes a saved tool and retains its top-level tab")
        shelf = controller
        controller.refresh()
        controller.showShelf(page: .tools)
        controller.settleForCheck()
        let mask = controller.normalSurfaceForCheck.mask as! CAShapeLayer
        let height = mask.path!.boundingBoxOfPath.height
        controller.showFeedback("Copied #2B64BE", page: .tools)
        controller.settleForCheck()
        check(mask.path!.boundingBoxOfPath.height == height && controller.shownMessageForCheck == "Copied #2B64BE",
              "Tools displays copy feedback in the edit footer without increasing the painted island height")
        let root = controller.shelfWindowForCheck.contentView!
        button(in: root, labeled: DCText("%@ 열기", NotchShelfTool.askAI.title))!.performClick(nil)
        check(controller.isInlineDetailVisible && asksOpened == 1, "the Ask AI tool opens by explicit click")
        controller.dismissForSettings()
        fixtureMouse = .zero
        controller.recheckForCheck()
        fixtureMouse = NSPoint(x: geometry.hoverFrame.midX, y: geometry.hoverFrame.maxY - 8)
        let requests = activationRequests
        controller.recheckForCheck()
        try? await Task.sleep(for: .milliseconds(130))
        controller.recheckForCheck()
        check(!controller.isInlineDetailVisible && button(in: root, labeled: DCText("도구 편집")) != nil &&
              asksOpened == 1 && activationRequests == requests,
              "hover returns to the Tools tab without reopening Ask AI or taking focus")
        controller.dismissForSettings()
        controller.showShelf()
        check(!controller.isInlineDetailVisible && button(in: root, labeled: DCText("도구 편집")) != nil &&
              asksOpened == 1, "explicit reopen also returns to Tools")
        controller.dismissForSettings()
        defaults.set(ShelfOpeningScreen.home.rawValue, forKey: ShelfOpeningScreen.defaultsKey)
        controller.showShelf()
        check(controller.isDashboardVisible && !controller.isInlineDetailVisible, "Home preference overrides the saved tab")
        controller.dismissForSettings()
        defaults.set(ShelfOpeningScreen.last.rawValue, forKey: ShelfOpeningScreen.defaultsKey)
        controller.showShelf()
        check(controller.isDashboardVisible && !controller.isInlineDetailVisible, "switching back to Last remembers the most recent Home visit")
        defaults.set(ShelfOpeningScreen.home.rawValue, forKey: ShelfOpeningScreen.defaultsKey)
        controller.showShelf(page: .tray)
        check(!controller.isDashboardVisible && !controller.isInlineDetailVisible,
              "explicit tab destinations still override the opening preference")
        controller.dismissForSettings()
        defaults.set(ShelfOpeningScreen.last.rawValue, forKey: ShelfOpeningScreen.defaultsKey)
        controller.showShelf()
        check(!controller.isInlineDetailVisible && defaults.string(forKey: "lastNotchShelfPage") == NotchShelfPage.tray.rawValue,
              "Files remains the opening tab after an explicit visit")
        state.usageTabOverride = true
        controller.showShelf(page: .codex)
        controller.dismissForSettings()
        controller.showShelf()
        check(controller.isUsagePageVisible, "AI Usage reopens as a top-level tab")
        controller.dismissForSettings()
        state.usageTabOverride = false
        controller.showShelf()
        check(controller.isDashboardVisible && defaults.string(forKey: "lastNotchShelfPage") == NotchShelfPage.dashboard.rawValue,
              "hiding the last AI Usage tab falls back to Home and remembers the visible tab")
        controller.dismissForSettings()
    }

    private static func checkDetailSizeFloor(_ geometry: NotchDropGeometry) {
        let prior = reducesMotion
        defer { reducesMotion = prior }
        let state = NotchShelfState()
        let controller = NotchDropController(onDrop: { _, _ in nil }, onStore: { _ in nil },
                                            shelfState: { state }, onShelfAction: { _ in })
        controller.refresh()
        controller.showShelf(page: .dashboard)
        controller.settleForCheck()
        let origin = NotchShelfView.bodySize(for: state, page: .dashboard)
        let short = NSSize(width: 436, height: 166)
        let view = NSView()
        reducesMotion = false
        check(controller.showInlineDetail(view, title: "Reminders", symbol: "list.bullet", size: short),
              "a short reminder list opens from Home")
        let window = controller.shelfWindowForCheck
        for time in [0.025, 0.09, 0.18, 0.26] {
            controller.sampleInlineMotionForCheck(after: time)
            check(window.frame.height >= origin.height && window.frame.width >= origin.width && window.frame.maxY == geometry.shelfTop,
                  "opening a short list keeps both original dimensions and the island's top throughout")
        }
        reducesMotion = true
        controller.resizeInlineDetail(view, to: NSSize(width: short.width, height: origin.height + 50))
        controller.resizeInlineDetail(view, to: short)
        check(window.frame.size == NSSize(width: max(short.width, origin.width), height: max(short.height, origin.height)),
              "emptying or refreshing the list preserves the origin floor without retaining its former maximum height")
        controller.hideInlineDetail()
        let converter = NSView()
        check(controller.showInlineDetail(converter, title: "Unit Converter", symbol: "ruler",
                                          size: NSSize(width: 350, height: 124), keepsSourceHeight: false),
              "compact converter opens from the taller dashboard")
        check(window.frame.height == 124 && window.frame.width >= origin.width && window.frame.maxY == geometry.shelfTop,
              "compact converter uses its own height while retaining the island width and top")
        controller.hideInlineDetail()
        let mirror = NSView()
        let mirrorSize = NSSize(width: 344, height: 294)
        check(controller.showInlineDetail(mirror, title: "Mirror", symbol: "camera", size: mirrorSize,
                                          keepsSourceHeight: false, keepsSourceWidth: false),
              "mirror opens with its own size from a populated shelf")
        check(window.frame.size == mirrorSize && window.frame.maxY == geometry.shelfTop,
              "mirror discards the source page width and height and stays below the notch")
        controller.resizeInlineDetail(mirror, to: NSSize(width: 384, height: 324))
        check(window.frame.size == NSSize(width: 384, height: 324), "mirror preview can expand slightly in place")
        controller.resizeInlineDetail(mirror, to: mirrorSize)
        check(window.frame.size == mirrorSize, "mirror can return to its smaller size")
        controller.hideInlineDetail()
        controller.dismissForSettings()
    }

    private static func checkShelfFocusModality() {
        let prior = reducesMotion
        reducesMotion = true
        defer { reducesMotion = prior }
        let controller = NotchDropController(onDrop: { _, _ in nil }, onStore: { _ in nil },
                                            shelfState: { NotchShelfState() }, onShelfAction: { _ in })
        controller.refresh()
        controller.showShelf(page: .dashboard)
        controller.settleForCheck()
        defer { controller.dismissForSettings() }
        let window = controller.shelfWindowForCheck
        precondition(NSScreen.screens.allSatisfy { !$0.frame.intersects(window.frame) })

        func click(_ control: ShelfControl) {
            // Use the regular action while dispatching pointer intent without a WindowServer tracking loop.
            for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                let event = NSEvent.mouseEvent(with: type, location: NSPoint(x: 1, y: 1), modifierFlags: [],
                                               timestamp: 0, windowNumber: window.windowNumber,
                                               context: nil, eventNumber: 0, clickCount: 1, pressure: 0)!
                window.sendEvent(event)
            }
            control.performClick(nil)
        }

        let root = window.contentView!
        let tools = button(in: root, labeled: NotchShelfPage.tools.title) as! ShelfControl
        let pin = button(in: root, labeled: DCText("선반 고정")) as! ShelfControl
        let note = button(in: root, labeled: DCText("%@ 열기", NotchShelfTool.quickNote.title)) as! ShelfControl
        click(tools)
        controller.settleForCheck()
        check(!note.isHiddenOrHasHiddenAncestor && [tools, pin, note].allSatisfy {
            $0.canBecomeKeyView && $0.focusRingType == .none && !$0.showsKeyboardFocus
        }, "opening Tools with the pointer leaves the tab, pin and tile keyboard-accessible without native rings")

        check(window.makeFirstResponder(note), "a keyboard user can focus a Tools tile")
        let detail = NSView()
        check(controller.showInlineDetail(detail, title: "Example", symbol: "note", size: NSSize(width: 500, height: 290)),
              "a detail may originate from a focused Tools tile")
        let back = button(in: root, labeled: DCText("뒤로")) as! ShelfControl
        window.sendEvent(key("\t", code: 48, to: window))
        check(back.showsKeyboardFocus, "Back is indicated when entered with the keyboard")
        click(back)
        check(!controller.isInlineDetailVisible && window.firstResponder === note && !note.showsKeyboardFocus,
              "pointer Back restores the originating tile with its keyboard outline hidden")

        let next = note.nextValidKeyView as? ShelfControl
        window.sendEvent(key("\t", code: 48, to: window))
        check(next != nil && window.firstResponder === next && next?.showsKeyboardFocus == true && !note.showsKeyboardFocus,
              "Tab after pointer Back advances in the restored key loop and shows only the new control's outline")

        let preview = NSWindow(contentRect: .zero, styleMask: .borderless, backing: .buffered, defer: true)
        let previewControl = ShelfControl(title: "Preview")
        preview.contentView?.addSubview(previewControl)
        check(previewControl.focusRingType == .default, "ShelfControl uses native focus in an ordinary preview window")
    }

    private static func button(in view: NSView, labeled label: String) -> NSButton? {
        if let button = view as? NSButton, button.accessibilityLabel() == label { return button }
        return view.subviews.lazy.compactMap { button(in: $0, labeled: label) }.first
    }

    private static func checkReadingPrompter(_ geometry: NotchDropGeometry) {
        var received: [URL] = []
        let controller = NotchDropController(onDrop: { _, _ in nil }, onStore: { received = $0; return nil },
                                             shelfState: { NotchShelfState() }, onShelfAction: { _ in })
        controller.refresh()
        reducesMotion = true
        defer { fixtureMouse = .zero; reducesMotion = false }
        let size = NSSize(width: 385, height: 285)

        func open(_ reading: Bool = true) -> NSView {
            controller.showShelf(page: .tools)
            let view = NSView()
            precondition(controller.isKeyboardSession &&
                         controller.showInlineDetail(view, title: "Prompter", symbol: "text.alignleft", size: size))
            if reading { controller.setInlineReading(true, for: view) }
            return view
        }

        let previous = NSWorkspace.shared.runningApplications.first {
            !$0.isTerminated && $0.processIdentifier != NSRunningApplication.current.processIdentifier
        }!
        frontmostApplication = previous
        keyboardAppIsActive = false
        let reader = open(false)
        controller.setInlineReading(true, for: NSView())
        check(controller.isKeyboardSession && controller.applicationBeforeKeyboardShelf === previous,
              "a stale view cannot relinquish the current shelf's keyboard ownership")
        controller.setInlineReading(true, for: reader)
        let window = controller.shelfWindowForCheck
        check(!controller.isKeyboardSession && controller.applicationBeforeKeyboardShelf == nil,
              "starting to read relinquishes the keyboard session and prior app ownership")
        check(window.collectionBehavior.contains([.canJoinAllSpaces, .fullScreenAuxiliary]) &&
              !window.collectionBehavior.contains(.moveToActiveSpace), "reader uses the shelf's existing Space behavior")
        controller.setInlineReading(false, for: NSView())
        controller.changeSpaceForCheck()
        check(controller.isCurrentInlineDetail(reader),
              "ordinary Space change and stale reading callbacks leave the aligned reader open")

        let file = FileManager.default.temporaryDirectory.appendingPathComponent("synthetic-notched-reading-drop.txt")
        controller.beginSyntheticDrop(file, at: .zero)
        check(controller.isCurrentInlineDetail(reader) && !controller.dropWindowForCheck.isVisible, "an unrelated drag away from the notch preserves reading")
        let point = NSPoint(x: geometry.dropFrame.midX, y: geometry.dropFrame.minY + 45)
        controller.sampleDropForCheck(at: point)
        check(controller.isCurrentInlineDetail(reader) && controller.dropWindowForCheck.isVisible, "approaching the notch arms a drop without dismissing reading")
        let drop = controller.dropWindowForCheck
        let input = SyntheticDrag(drop, at: drop.convertPoint(fromScreen: point), board: controller.boardForCheck)
        check(controller.destinationForCheck.performDragOperation(input) && received == [file] && !controller.isCurrentInlineDetail(reader),
              "a committed Option drop still closes the reader and stores the file")
        controller.resetDragForCheck()

        let editor = open()
        controller.setInlineReading(false, for: editor)
        check(controller.isKeyboardSession && controller.isCurrentInlineDetail(editor),
              "returning to edit restores the current shelf's keyboard session")
        controller.changeSpaceForCheck()
        check(!controller.isCurrentInlineDetail(editor), "editing retains the existing Space dismissal behavior")

        let overlap = open()
        expandedSystemSurface = true
        controller.changeSpaceForCheck()
        check(!controller.isCurrentInlineDetail(overlap), "expanded system activity still closes an active reader")
        expandedSystemSurface = false
        controller.recheckForCheck()

        let moved = open()
        fixtureScreenOffset += 200
        controller.changeSpaceForCheck()
        check(!controller.isCurrentInlineDetail(moved), "reader is retired when the shelf anchor no longer matches the screen")
        fixtureScreenOffset -= 200
        controller.changeSpaceForCheck()

        let disconnected = open()
        fixtureScreenRemoved = true
        controller.changeSpaceForCheck()
        check(!controller.isCurrentInlineDetail(disconnected), "reader closes when its screen disappears")
        fixtureScreenRemoved = false
        controller.changeSpaceForCheck()

        let locked = open()
        controller.suspendForCheck()
        check(!controller.isCurrentInlineDetail(locked) && !controller.isKeyboardSession,
              "session lock closes reading and leaves no stale ownership")
    }

    private static func checkKeyboardShelf() async {
        let controller = NotchDropController(onDrop: { _, _ in nil }, onStore: { _ in nil },
                                             shelfState: { NotchShelfState() }, onShelfAction: { _ in })
        controller.refresh()
        let priorApp = NSWorkspace.shared.runningApplications.first {
            !$0.isTerminated && $0.processIdentifier != NSRunningApplication.current.processIdentifier
        }!
        frontmostApplication = priorApp
        keyboardAppIsActive = false
        let initialRequests = activationRequests
        controller.openPassiveShelfForCheck()
        check(controller.isShelfVisible && !controller.isKeyboardSession && activationRequests == initialRequests,
              "passively opened shelf never requests activation")
        controller.showShelf(page: .tray)
        check(controller.isKeyboardSession && activationRequests == initialRequests + 1 &&
              controller.applicationBeforeKeyboardShelf == priorApp,
              "explicit menu intent requests host activation and records the prior app")
        controller.settleForCheck()
        let window = controller.shelfWindowForCheck
        check((window.firstResponder as? NSView)?.accessibilityLabel() == NotchShelfPage.tray.title, "manual shelf focuses the current tab")
        window.selectNextKeyView(nil)
        check((window.firstResponder as? NSView)?.accessibilityLabel() == "도구", "AppKit's next-key traversal reaches the next control")

        let geometry = NotchDropGeometry.current()!
        let body = geometry.shelfFrame(showsFeedback: false, size: NotchShelfView.bodySize(for: NotchShelfState(), page: .tray))
        fixtureMouse = NSPoint(x: body.midX, y: body.midY)
        window.sendEvent(key("\u{1B}", code: 53, to: window))
        controller.recheckForCheck()
        check(!controller.isKeyboardSession && !controller.isShelfVisible, "Escape from a focused control closes manual shelf")
        await finishKeyboardDismissal(controller)
        check(!controller.isShelfVisible, "the pointer over the body does not reopen the closing shelf")
        check(restoredApplication == priorApp, "Escape returns focus to the recorded application")

        restoredApplication = nil
        fixtureMouse = .zero
        controller.showShelf(page: .tray)
        controller.settleForCheck()
        frontmostApplication = priorApp
        keyboardAppIsActive = false
        window.sendEvent(key("\u{1B}", code: 53, to: window))
        await finishKeyboardDismissal(controller)
        check(restoredApplication == nil, "dismissal never reactivates an app after the user switches away")

        controller.showShelf(page: .tray)
        controller.settleForCheck()
        keyWindow = window
        let priorRestorationRequests = restorationRequests
        window.sendEvent(key("\u{1B}", code: 53, to: window))
        fixtureMouse = .zero
        controller.recheckForCheck()
        try? await Task.sleep(for: .milliseconds(62))
        controller.stepShelfMotionForCheck()
        let trigger = geometry.hoverFrame
        fixtureMouse = NSPoint(x: trigger.midX, y: trigger.midY)
        controller.recheckForCheck()
        check(controller.isShelfVisible && !controller.isKeyboardSession, "pointer reentry reverses the Escape close as a passive shelf")
        check(restoredApplication == priorApp && restorationRequests == priorRestorationRequests + 1,
              "passive reopening cannot cancel or duplicate the previous app's focus restoration")
        fixtureMouse = .zero

        controller.showShelf(page: .tray)
        controller.settleForCheck()
        try? await Task.sleep(for: .milliseconds(220))
        check(controller.isKeyboardSession && frontmostApplication == .current && restorationRequests == priorRestorationRequests + 1,
              "a later explicit reopening keeps its new keyboard session")

        keyWindow = makeFixtureWindow(body)
        window.sendEvent(key("\u{1B}", code: 53, to: window))
        await finishKeyboardDismissal(controller)
        check(restorationRequests == priorRestorationRequests + 1, "dismissal does not steal focus from another host window")
        keyWindow = nil
    }

    private static func finishKeyboardDismissal(_ controller: NotchDropController) async {
        for _ in 0..<60 {
            if !controller.shelfWindowForCheck.isVisible { return }
            try? await Task.sleep(for: .milliseconds(17))
            controller.stepShelfMotionForCheck()
        }
        preconditionFailure("Shelf motion did not complete")
    }

    private static func key(_ character: String, code: UInt16, to window: NSWindow) -> NSEvent {
        NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
                         windowNumber: window.windowNumber, context: nil, characters: character,
                         charactersIgnoringModifiers: character, isARepeat: false, keyCode: code)!
    }

    private static func runPickerChecks(_ geometry: NotchDropGeometry) async {
        var sharing = true
        var files: [URL] = []
        var pulses = 0
        let controller = NotchDropController(onDrop: { _, _ in fatalError("Option drop must store") },
                                             onStore: { files = $0; return nil },
                                             shelfState: { NotchShelfState() }, onShelfAction: { _ in },
                                             shareInProgress: { sharing }, performHaptic: { _ in pulses += 1 })
        controller.refresh()
        let body = geometry.shelfFrame(showsFeedback: false, size: NotchShelfView.bodySize(for: NotchShelfState(), page: .tray))
        let transparentPanel = geometry.shelfFrame(showsFeedback: false, size: NotchShelfView.panelSize)
        let picker = makeFixtureWindow(body.offsetBy(dx: 500, dy: 0))
        picker.title = "AirDrop"
        picker.orderBack(nil)
        controller.showShelf(page: .tray)
        check(controller.isShelfVisible, "far AirDrop picker leaves Files shelf available")

        let blank = NSRect(x: body.midX - 100, y: body.minY - 60, width: 200, height: 20)
        check(blank.intersects(transparentPanel) && !blank.intersects(body), "fixture overlaps only transparent panel reserve")
        picker.setFrame(blank, display: false)
        controller.recheckForCheck()
        check(controller.isShelfVisible, "picker overlapping only blank panel leaves visible shelf alone")
        controller.showShelf(page: .tray)
        check(controller.isShelfVisible, "picker overlapping only blank panel does not block explicit opening")

        let blocked = NSRect(x: body.midX - 90, y: body.minY + 20, width: 180, height: 28)
        picker.setFrame(blocked, display: false)
        controller.recheckForCheck()
        controller.showShelf(page: .tray)
        check(!controller.isShelfVisible, "picker overlapping proposed shelf body blocks opening")

        let banner = NSRect(x: body.midX - 90, y: body.minY - 30, width: 180, height: 12)
        picker.setFrame(banner, display: false)
        controller.showFeedback("합성 보관 오류", page: .tray)
        check(controller.shownMessageForCheck == nil && controller.queuedMessageForCheck == "합성 보관 오류" &&
              !controller.feedbackHoldStartedForCheck, "feedback covered by picker is queued without starting its timeout")
        controller.showShelf(page: .tray)
        check(controller.isShelfVisible, "ordinary shelf body can display while only the feedback strip is covered")
        picker.orderOut(nil)
        controller.recheckForCheck()
        check(controller.shownMessageForCheck == "합성 보관 오류" && controller.queuedMessageForCheck == nil &&
              controller.feedbackHoldStartedForCheck, "clearing picker restores queued feedback and starts the short display")
        picker.orderBack(nil)
        controller.recheckForCheck()
        check(!controller.isShelfVisible && controller.queuedMessageForCheck == "합성 보관 오류",
              "picker covering an active feedback strip defers the displayed message")
        picker.orderOut(nil)
        controller.recheckForCheck()
        check(controller.shownMessageForCheck == "합성 보관 오류" && controller.feedbackHoldStartedForCheck,
              "interrupted feedback receives a new display window")

        let target = geometry.dropFrame
        let left = NSPoint(x: target.midX - 70, y: target.minY + 42)
        let right = NSPoint(x: target.midX + 70, y: target.minY + 42)
        let camera = NSPoint(x: target.midX, y: target.maxY - 2)
        let clippedHalf = NSRect(x: target.midX + 10, y: target.minY, width: 150, height: 82)
        picker.setFrame(clippedHalf, display: false)
        picker.orderBack(nil)
        let fakeFile = FileManager.default.temporaryDirectory.appendingPathComponent("synthetic-notch-option-file.txt")
        let beforeCoveredGuide = pulses
        controller.beginSyntheticDrop(fakeFile, at: left)
        check(pulses == beforeCoveredGuide, "a guide suppressed by the AirDrop picker remains silent")
        let destination = controller.destinationForCheck
        let window = controller.dropWindowForCheck
        let leftLocal = window.convertPoint(fromScreen: left)
        let rightLocal = window.convertPoint(fromScreen: right)
        let cameraLocal = window.convertPoint(fromScreen: camera)
        let backing = destination.layer!.sublayers!.compactMap { $0 as? CAShapeLayer }.first!
        let visibleGuide = destination.subviews[0].layer!
        destination.setGuideVisible(true, animated: false)
        check(window.isVisible && !window.ignoresMouseEvents && visibleGuide.opacity == 0 &&
              destination.hitTest(leftLocal) === destination && destination.hitTest(cameraLocal) === destination,
              "partially covered capsule suppresses guide and preserves unrelated lower and camera destinations")
        check(backing.path!.contains(leftLocal) && !backing.path!.contains(rightLocal) &&
              destination.hitTest(rightLocal) == nil && !controller.canCommitForCheck(at: right),
              "picker rectangle is removed from translucent ink, hit-test and live commit")
        controller.sampleDropForCheck(at: right)
        check(window.ignoresMouseEvents, "pointer inside picker yields to the actual picker window")
        controller.sampleDropForCheck(at: left)
        check(!window.ignoresMouseEvents && controller.canCommitForCheck(at: left),
              "continuing to the uncovered region re-arms the same Finder drag")

        let covered = SyntheticDrag(window, at: rightLocal, board: controller.boardForCheck)
        destination.setPickerOcclusions([])
        precondition(destination.prepareForDragOperation(covered))
        check(!destination.performDragOperation(covered) && files.isEmpty,
              "final drop rejects actual picker overlap even if earlier hit paths are stale")
        controller.sampleDropForCheck(at: left)
        let info = SyntheticDrag(window, at: leftLocal, board: controller.boardForCheck)
        check(destination.performDragOperation(info) && files == [fakeFile], "Option drop commits to storage while picker remains open")
        controller.resetDragForCheck()

        let onlyCamera = NSRect(x: target.midX - 30, y: target.maxY - 22, width: 60, height: 24)
        picker.setFrame(onlyCamera, display: false)
        let beforeUncoveredGuide = pulses
        controller.beginSyntheticDrop(fakeFile, at: left)
        controller.sampleDropForCheck(at: left)
        check(pulses == beforeUncoveredGuide + 1, "one haptic per visible drag guide, including repeat samples")
        destination.setGuideVisible(true, animated: false)
        check(visibleGuide.opacity == 1 && destination.hitTest(leftLocal) === destination &&
              destination.hitTest(cameraLocal) == nil && !controller.canCommitForCheck(at: camera),
              "camera-only picker blocks that target while the capsule and its full guide remain usable")
        expandedSystemSurface = true
        controller.sampleDropForCheck(at: left)
        check(!window.isVisible && !controller.canCommitForCheck(at: left), "expanded system surface hides all app drop targets and rejects commit")
        expandedSystemSurface = false
        controller.resetDragForCheck()
        picker.orderOut(nil)
        sharing = false
        controller.recheckForCheck()
        controller.showFeedback("합성 짧은 상태", page: .tray)
        precondition(controller.shownMessageForCheck == "합성 짧은 상태" && controller.feedbackHoldStartedForCheck)
        // The five-second hold belongs to the visible banner, not the queue.
        for _ in 0..<60 {
            if controller.shownMessageForCheck == nil { break }
            try? await Task.sleep(for: .milliseconds(100))
        }
        check(controller.shownMessageForCheck == nil && !controller.feedbackHoldStartedForCheck,
              "short feedback expires after presentation")
    }

    private static func check(_ condition: @autoclosure () -> Bool, _ message: String) {
        precondition(condition(), message)
        print("PASS \(message)")
    }

    private static func makeFixtureWindow(_ frame: NSRect) -> NotchPanel {
        let view = NSView()
        let window = NotchPanel(content: view, level: .floating)
        let controller = NSViewController()
        controller.view = view
        window.contentViewController = controller
        window.setFrame(frame, display: false)
        return window
    }
}

@MainActor
private final class SyntheticDrag: NSObject, NSDraggingInfo {
    let draggingDestinationWindow: NSWindow?
    let draggingLocation: NSPoint
    let draggingPasteboard: NSPasteboard
    let draggingSourceOperationMask: NSDragOperation = .copy
    let draggedImageLocation: NSPoint = .zero
    nonisolated var draggedImage: NSImage? { nil }
    let draggingSource: Any? = nil
    let draggingSequenceNumber = 1
    var draggingFormation: NSDraggingFormation = .default
    var animatesToDestination = false
    var numberOfValidItemsForDrop = 1
    let springLoadingHighlight: NSSpringLoadingHighlight = .none

    init(_ window: NSWindow, at location: NSPoint, board: NSPasteboard) {
        draggingDestinationWindow = window
        draggingLocation = location
        draggingPasteboard = board
    }

    func slideDraggedImage(to screenPoint: NSPoint) {}
    nonisolated override func namesOfPromisedFilesDropped(atDestination dropDestination: URL) -> [String]? { nil }
    func enumerateDraggingItems(options enumOpts: NSDraggingItemEnumerationOptions, for view: NSView?,
                                classes classArray: [AnyClass], searchOptions: [NSPasteboard.ReadingOptionKey: Any] = [:],
                                using block: (NSDraggingItem, Int, UnsafeMutablePointer<ObjCBool>) -> Void) {}
    func resetSpringLoading() {}
}
