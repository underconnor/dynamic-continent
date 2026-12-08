import AppKit
import QuartzCore
import SwiftUI

enum NotchShelfAction: Equatable {
    case openTray
    case chooseFiles
    case openSettings
    case storeClipboardFiles
    case openQuickNote
    case openPrompter
    case openChecklist
    case openMirror
    case openCalendar
    case openWeather
    case openReminders
    case openShortcuts
    case openClock
    case openMusic
    case setMusicPlayer(ShelfMusicPlayer)
    case openSystemCapture
    case sampleColor
    case copyLastColor
    case convertUnits
    case openCodex
    case openClaude
    case openAntigravity
    case openUsageDetails([ShelfProvider])
    case openUsageSummary
    case openPackingList
    case openShelfMap
    case openTranslator
    case openAskAI
    case chooseWidgetPhoto(ShelfPhotoWidget?)
    case setWidgets([NotchShelfWidget])
    case setTools([NotchShelfTool])
}

enum ShelfOpeningScreen: String {
    case home, last

    static let defaultsKey = "shelfOpeningScreen"
    static let defaultValue = Self.last
    static var current: Self {
        UserDefaults.standard.string(forKey: defaultsKey).flatMap(Self.init(rawValue:)) ?? defaultValue
    }
}

enum NotchShelfPage: String, CaseIterable {
    case dashboard
    case tray
    case codex
    case tools

    var title: String {
        switch self {
        case .dashboard: DCText("홈")
        case .tray: DCText("파일")
        case .codex: DCText("AI 사용량")
        case .tools: DCText("도구")
        }
    }
}

enum NotchShelfDensity: String, CaseIterable, Identifiable {
    case compact
    case comfortable

    var id: String { rawValue }
    var title: String { self == .compact ? DCText("촘촘하게") : DCText("여유롭게") }

    fileprivate var width: CGFloat { self == .compact ? 350 : 380 }
    fileprivate var inset: CGFloat { self == .compact ? 17 : 21 }
    fileprivate var navigationTop: CGFloat { self == .compact ? 10 : 13 }
    fileprivate var rowHeight: CGFloat { self == .compact ? 38 : 45 }
    fileprivate var bottomInset: CGFloat { self == .compact ? 12 : 16 }
    fileprivate var trayRowHeight: CGFloat { self == .compact ? 43 : 48 }
    fileprivate var trayActionGap: CGFloat { self == .compact ? 6 : 8 }
    fileprivate var trayActionHeight: CGFloat { self == .compact ? 26 : 28 }
}

enum NotchShelfTheme: String, CaseIterable, Identifiable {
    case island
    case system
    case light
    case dark

    var id: String { rawValue }

    static func current(in defaults: UserDefaults = .standard) -> Self {
        defaults.string(forKey: NotchShelfPreferences.themeKey).flatMap(Self.init(rawValue:)) ?? .island
    }

    var title: String {
        switch self {
        case .island: DCText("아일랜드 블랙")
        case .system: DCText("시스템 설정")
        case .light: DCText("라이트")
        case .dark: DCText("다크")
        }
    }
}

enum NotchShelfAccent: String, CaseIterable, Identifiable {
    case system
    case blue
    case teal
    case purple
    case orange

    var id: String { rawValue }

    var title: String {
        switch self {
        case .system: DCText("시스템 설정")
        case .blue: DCText("파랑")
        case .teal: DCText("청록")
        case .purple: DCText("보라")
        case .orange: DCText("주황")
        }
    }

    var color: NSColor {
        switch self {
        case .system: .controlAccentColor
        case .blue: .systemBlue
        case .teal: .systemTeal
        case .purple: .systemPurple
        case .orange: .systemOrange
        }
    }
}

enum ShelfMusicPlayer: String, CaseIterable {
    case appleMusic, spotify, youTubeMusic

    static let defaultsKey = "shelfMusicPlayer"
    static func current(in defaults: UserDefaults = .standard) -> Self {
        defaults.string(forKey: defaultsKey).flatMap(Self.init(rawValue:)) ?? .appleMusic
    }

    var title: String {
        switch self {
        case .appleMusic: "Apple Music"
        case .spotify: "Spotify"
        case .youTubeMusic: "YouTube Music"
        }
    }

    var applicationIdentifier: String? {
        switch self {
        case .appleMusic: "com.apple.Music"
        case .spotify: "com.spotify.client"
        case .youTubeMusic: nil
        }
    }

    var webPlayer: URL {
        switch self {
        case .appleMusic: URL(string: "https://music.apple.com/")!
        case .spotify: URL(string: "https://open.spotify.com/")!
        case .youTubeMusic: URL(string: "https://music.youtube.com/")!
        }
    }
}

enum NotchShelfTool: String, CaseIterable, Identifiable {
    case quickNote, prompter, checklist, mirror, calendar, reminders, shortcuts, clock, music, colorPicker, copyLastColor
    case unitConverter, packingList, map, translator, askAI
    case screenCapture, aiUsage

    static let defaultTools: [Self] = [.quickNote, .prompter, .checklist]

    var id: String { rawValue }

    var title: String {
        switch self {
        case .quickNote: DCText("빠른 메모")
        case .prompter: DCText("프롬프터")
        case .checklist: DCText("체크리스트")
        case .mirror: DCText("거울")
        case .calendar: DCText("캘린더")
        case .reminders: DCText("미리 알림")
        case .shortcuts: DCText("단축어")
        case .clock: DCText("시계")
        case .music: DCText("음악")
        case .screenCapture: DCText("화면 캡처")
        case .colorPicker: DCText("화면 색상 추출")
        case .copyLastColor: DCText("색상 복사")
        case .unitConverter: DCText("단위 변환")
        case .packingList: DCText("보관함 체크리스트")
        case .map: DCText("지도")
        case .translator: DCText("번역기")
        case .askAI: DCText("AI에게 묻기")
        case .aiUsage: DCText("AI 사용량")
        }
    }

    var symbol: String {
        switch self {
        case .quickNote: "square.and.pencil"
        case .prompter: "text.alignleft"
        case .checklist: "checklist"
        case .mirror: "camera"
        case .calendar: "calendar"
        case .reminders: "list.bullet.circle"
        case .shortcuts: "square.on.square"
        case .clock: "clock"
        case .music: "music.note"
        case .screenCapture: "camera.viewfinder"
        case .colorPicker: "eyedropper"
        case .copyLastColor: "document.on.document"
        case .unitConverter: "ruler"
        case .packingList: "list.bullet.clipboard"
        case .map: "map"
        case .translator: "translate"
        case .askAI: "questionmark.bubble"
        case .aiUsage: "gauge.with.dots.needle.67percent"
        }
    }

    var action: NotchShelfAction {
        switch self {
        case .quickNote: .openQuickNote
        case .prompter: .openPrompter
        case .checklist: .openChecklist
        case .mirror: .openMirror
        case .calendar: .openCalendar
        case .reminders: .openReminders
        case .shortcuts: .openShortcuts
        case .clock: .openClock
        case .music: .openMusic
        case .screenCapture: .openSystemCapture
        case .colorPicker: .sampleColor
        case .copyLastColor: .copyLastColor
        case .unitConverter: .convertUnits
        case .packingList: .openPackingList
        case .map: .openShelfMap
        case .translator: .openTranslator
        case .askAI: .openAskAI
        case .aiUsage: .openUsageSummary
        }
    }
}

enum NotchShelfHomeColumns: Int, CaseIterable {
    case two = 2, three = 3
}

enum NotchShelfToolColumns: Int, CaseIterable {
    case three = 3, four = 4
}

enum NotchShelfPreferences {
    static let densityKey = "shelfDensity"
    static let themeKey = "shelfTheme"
    static let accentKey = "shelfAccent"
    static let favoritesKey = "shelfFavoriteTools"
    static let toolsKey = "shelfControlTools"
    static let lastColorKey = "shelfLastSampledColor"
    static let openingHapticsKey = "shelfOpeningHaptics"
    static let widgetsKey = "shelfDashboardWidgets"
    static let homeColumnsKey = "shelfHomeColumns"
    static let toolColumnsKey = "shelfToolColumns"
    static let showsToolFinderKey = "shelfShowsToolFinder"

    static func homeColumns(in defaults: UserDefaults = .standard) -> NotchShelfHomeColumns {
        NotchShelfHomeColumns(rawValue: defaults.integer(forKey: homeColumnsKey)) ?? .two
    }

    static func toolColumns(in defaults: UserDefaults = .standard) -> NotchShelfToolColumns {
        NotchShelfToolColumns(rawValue: defaults.integer(forKey: toolColumnsKey)) ?? .three
    }

    static func showsToolFinder(in defaults: UserDefaults = .standard) -> Bool {
        defaults.object(forKey: showsToolFinderKey) as? Bool ?? true
    }

    static func encodeWidgets(_ widgets: [NotchShelfWidget]) -> String {
        validWidgets(widgets).map(\.rawValue).joined(separator: ",")
    }

    static func decodeWidgets(_ stored: String?) -> [NotchShelfWidget] {
        guard let stored else { return NotchShelfWidget.defaultWidgets }
        return validWidgets(stored.split(separator: ",").compactMap { NotchShelfWidget(rawValue: String($0)) })
    }

    static func reconcilePhotoLibrary(in defaults: UserDefaults = .standard, photoLibrary: ShelfPhotoLibrary = .current) {
        let widgets: [NotchShelfWidget]
        switch defaults.object(forKey: widgetsKey) {
        case nil:
            widgets = NotchShelfWidget.defaultWidgets
        case let stored as String where stored.isEmpty:
            widgets = []
        case let stored as String:
            // Cleanup requires a complete layout. The display decoder can recover from unknown or damaged entries.
            let entries = stored.split(separator: ",", omittingEmptySubsequences: false)
            widgets = entries.compactMap { NotchShelfWidget(rawValue: String($0)) }
            guard validWidgets(widgets).count == entries.count else { return }
        default:
            return
        }
        photoLibrary.removeUnreferencedAssets(keeping: Set(widgets.compactMap { $0.photo?.assetID }))
    }

    static func saveWidgets(_ widgets: [NotchShelfWidget]?, in defaults: UserDefaults = .standard,
                            photoLibrary: ShelfPhotoLibrary = .current) {
        let previous = decodeWidgets(defaults.string(forKey: widgetsKey))
        let persisted = widgets.map(validWidgets)
        defaults.set(persisted.map(encodeWidgets), forKey: widgetsKey)
        let retainedAssets = Set((persisted ?? []).compactMap { $0.photo?.assetID })
        for photo in previous.compactMap(\.photo) where !retainedAssets.contains(photo.assetID) {
            photoLibrary.remove(photo)
        }
    }

    static func validWidgets(_ widgets: [NotchShelfWidget]) -> [NotchShelfWidget] {
        var seen = Set<String>()
        return widgets.filter { seen.insert($0.id).inserted }
    }

    static func tools(in defaults: UserDefaults = .standard) -> [NotchShelfTool] {
        decodeTools(defaults.string(forKey: toolsKey), legacy: defaults.string(forKey: favoritesKey))
    }

    static func encodeTools(_ tools: [NotchShelfTool]) -> String {
        validTools(tools).map(\.rawValue).joined(separator: ",")
    }

    static func decodeTools(_ stored: String?, legacy: String? = nil) -> [NotchShelfTool] {
        guard let stored = stored ?? legacy else { return NotchShelfTool.defaultTools }
        return validTools(stored.split(separator: ",").compactMap { key in
            // Keep the first existing capture position when reading a board saved before 0.3.7.
            switch key {
            case "screenshot", "screenRecording": .screenCapture
            default: NotchShelfTool(rawValue: String(key))
            }
        })
    }

    static func validTools(_ tools: [NotchShelfTool]) -> [NotchShelfTool] {
        var seen = Set<NotchShelfTool>()
        return tools.filter { seen.insert($0).inserted }
    }

    static func reordered<Item: Hashable>(_ saved: [Item], visible: [Item], moving item: Item, to target: Item) -> [Item]? {
        guard item != target, let from = visible.firstIndex(of: item), let to = visible.firstIndex(of: target) else {
            return nil
        }
        var reordered = visible
        reordered.remove(at: from)
        reordered.insert(item, at: to)
        let visibleItems = Set(visible)
        var iterator = reordered.makeIterator()
        return saved.map { visibleItems.contains($0) ? (iterator.next() ?? $0) : $0 }
    }
}

enum NotchCodexUsage: Equatable {
    case disconnected
    case loading
    case unavailable
    case ready(fiveHourRemaining: Int?, weeklyRemaining: Int?, observedAt: Date, isStale: Bool)
}

struct NotchShelfLimit: Equatable {
    let period: String
    let remaining: Int
    var group: String? = nil
}

enum NotchShelfProviderUsage: Equatable {
    case status(String)
    case ready(limits: [NotchShelfLimit], isStale: Bool)
}

struct NotchShelfState: Equatable {
    var musicPlayer = ShelfMusicPlayer.appleMusic
    var showsCodexUsage = false
    var showsClaude = false
    var showsAntigravity = false
    var codex: NotchCodexUsage = .disconnected
    var codexIssue: String?
    var trayCount = 0
    var canStoreClipboardFiles = false
    var lastSampledColor: String?
    var density: NotchShelfDensity = .comfortable
    var theme: NotchShelfTheme = .island
    var accent: NotchShelfAccent = .system
    var tools = NotchShelfTool.defaultTools
    var homeColumns: NotchShelfHomeColumns = .two
    var toolColumns: NotchShelfToolColumns = .three
    var showsToolFinder = true
    var showsPackingList = false
    var showsMap = false
    var showsAskAI = false
    var showsPhotoWidgets = false
    var usageTabOverride: Bool?
    var connectedProviders: [ShelfProvider] = []
    var widgets = NotchShelfWidget.defaultWidgets
    var widgetContent: [NotchShelfWidget: NotchShelfWidgetContent] = [:]
    var claude: NotchShelfProviderUsage = .status("계정에서 확인")
    var antigravity: NotchShelfProviderUsage = .status("사용량 데이터 없음")

    var pages: [NotchShelfPage] {
        hasUsagePage ? NotchShelfPage.allCases : [.dashboard, .tray, .tools]
    }

    var availableTools: [NotchShelfTool] {
        NotchShelfTool.allCases.filter { tool in
            switch tool {
            case .packingList: showsPackingList
            case .map: showsMap
            case .askAI: showsAskAI
            case .copyLastColor: lastSampledColor != nil
            default: true
            }
        }
    }

    var visibleTools: [NotchShelfTool] {
        NotchShelfPreferences.validTools(tools).filter { availableTools.contains($0) }
    }

    var availableWidgets: [NotchShelfWidget] {
        NotchShelfWidget.allCases.filter { widget in
            switch widget {
            case .packingList: showsPackingList
            default: true
            }
        }
    }

    var visibleWidgets: [NotchShelfWidget] {
        let available = Set(availableWidgets)
        return NotchShelfPreferences.validWidgets(widgets).filter { widget in
            (showsPhotoWidgets && widget.photo != nil) || widget.worldClock != nil || available.contains(widget)
        }
    }

    var hasUsagePage: Bool { usageTabOverride ?? hasSelectedUsageProviders }
    var hasSelectedUsageProviders: Bool { showsCodexUsage || showsClaude || showsAntigravity }

    func visiblePage(_ page: NotchShelfPage) -> NotchShelfPage {
        page == .codex && !hasUsagePage ? .dashboard : page
    }

    func usage(for provider: ShelfProvider) -> NotchShelfProviderUsage {
        switch provider {
        case .codex: codexUsage
        case .claude: claude
        case .antigravity: antigravity
        }
    }

    var usageWidgetSummary: NotchShelfWidgetContent {
        for provider in connectedProviders {
            guard case .ready(let limits, false) = usage(for: provider), let limit = limits.first else { continue }
            let value = (Double(limit.remaining) / 100).formatted(.percent.locale(DCLanguage.current.locale)
                .precision(.fractionLength(0)))
            let scope = [provider.rawValue, limit.group.map { DCText($0) }, DCText(limit.period)]
                .compactMap { $0 }.joined(separator: " · ")
            return .init(title: DCText("%@ 남음", value), subtitle: scope)
        }
        if connectedProviders.isEmpty { return .init(title: DCText("서비스 연결")) }
        return .init(title: DCText("남은 한도 보기"), subtitle: connectedProviders.map(\.rawValue).joined(separator: " · "))
    }

    private var codexUsage: NotchShelfProviderUsage {
        switch codex {
        case .disconnected:
            return .status("연결 필요")
        case .loading:
            return .status("사용량 확인 중…")
        case .unavailable:
            return .status(codexIssue ?? "사용량 조회 불가")
        case let .ready(fiveHour, weekly, _, stale):
            var limits: [NotchShelfLimit] = []
            if let fiveHour { limits.append(NotchShelfLimit(period: "5시간", remaining: fiveHour)) }
            if let weekly { limits.append(NotchShelfLimit(period: "주간", remaining: weekly)) }
            return limits.isEmpty ? .status("사용량 조회 불가") : .ready(limits: limits, isStale: stale)
        }
    }

    var inlineUsageProviders: [ShelfProvider] {
        hasUsagePage ? providers : ShelfProvider.allCases.filter { connectedProviders.contains($0) }
    }

    fileprivate var providers: [ShelfProvider] {
        ShelfProvider.allCases.filter {
            switch $0 {
            case .codex: showsCodexUsage
            case .claude: showsClaude
            case .antigravity: showsAntigravity
            }
        }
    }
}

enum ShelfProvider: String, CaseIterable {
    case codex = "Codex"
    case claude = "Claude"
    case antigravity = "Antigravity"

    var mark: AIProviderMark.Provider {
        switch self {
        case .codex: .codex
        case .claude: .claude
        case .antigravity: .antigravity
        }
    }

    var action: NotchShelfAction {
        switch self {
        case .codex: .openCodex
        case .claude: .openClaude
        case .antigravity: .openAntigravity
        }
    }
}

@MainActor
final class NotchShelfView: NSView {
    static let panelSize: NSSize = {
        let density = NotchShelfDensity.comfortable
        let toolsHeight = sectionTop(for: density) + NotchShelfTools.maximumHeight + density.bottomInset
        let dashboardHeight = sectionTop(for: density) + NotchShelfDashboard.maximumHeight + density.bottomInset
        return NSSize(width: 480, height: max(324, toolsHeight, dashboardHeight) + NotchDropGeometry.shelfFeedbackHeight)
    }()

    private static let collapsedSize = NSSize(width: 78, height: 0)
    private static let navigationHeight: CGFloat = 31
    private static let sectionGap: CGFloat = 8
    private static let rowInset: CGFloat = 4
    private static let textInset: CGFloat = 7
    private let mask = CAShapeLayer()
    private let outline = CAShapeLayer()
    private let material = NSVisualEffectView()
    private let content = NSView()
    private let navigation = NSView()
    private let dashboardPage = ShelfControl(title: NotchShelfPage.dashboard.title, style: .tab)
    private let dashboardContent: NotchShelfDashboard
    private let codexPage = ShelfControl(title: NotchShelfPage.codex.title, style: .tab)
    private let trayPage = ShelfControl(title: NotchShelfPage.tray.title, style: .tab)
    private let toolsPage = ShelfControl(title: NotchShelfPage.tools.title, style: .tab)
    private let pin = ShelfControl(icon: "pin", label: DCText("선반 고정"), style: .tab)
    private let settings = ShelfControl(icon: "gearshape", label: DCText("설정"))
    private let codexContent: ShelfUsageSummary
    private let trayContent = NSView()
    private let openTray = ShelfControl(label: DCText("보관함 열기"), style: .hero, trailingSymbol: "chevron.right")
    private let trayIconPlate = NSView()
    private let trayIcon = NSImageView()
    private let trayTitle = NSTextField(labelWithString: DCText("보관함"))
    private let trayCount = NSTextField(labelWithString: "")
    private let chooseFiles = ShelfControl(title: DCText("파일 선택…"), icon: "plus", label: DCText("파일 선택"), style: .primary)
    private let pasteFiles = ShelfControl(title: DCText("복사한 파일 담기"), icon: "document.on.clipboard", style: .secondary)
    private let toolsContent = NotchShelfTools()
    var onShowCatalog: ((ShelfCatalogKind) -> Void)?
    var onConfigureWorldClock: ((ShelfWorldClock) -> Void)?
    private let feedback = NSTextField(labelWithString: "")

    private let onAction: (NotchShelfAction) -> Void
    private let onPage: (NotchShelfPage) -> Void
    private let onDismiss: () -> Void
    private let onTogglePin: () -> Void
    private var state = NotchShelfState()
    private var page = NotchShelfPage.dashboard
    private var message: String?
    private var scrollDelta: CGFloat = 0
    private var switchedDuringScroll = false
    private var themeIsReady = false
    var tracksToolMenu: Bool { dashboardContent.isTracking || toolsContent.isTracking }
    var isEditingDashboardWidgets: Bool { page == .dashboard && dashboardContent.editing }

    func restoreDashboardEditing() {
        if page == .dashboard { dashboardContent.restoreEditing() }
    }

    private var width = ShelfSpring(value: collapsedSize.width)
    private var height = ShelfSpring(value: collapsedSize.height)
    private var expanded = false
    private var displayLink: CADisplayLink?
    private var previousFrameTime: CFTimeInterval?
    private var dissolveTask: Task<Void, Never>?
    private var dissolveTarget: Bool?
    private var reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
    private var motionFinished: (() -> Void)?
    private var shapePath = CGPath(rect: .zero, transform: nil)
    private var inlineReturnContentOpacity: CGFloat?

    init(onAction: @escaping (NotchShelfAction) -> Void, onPage: @escaping (NotchShelfPage) -> Void,
         onDismiss: @escaping () -> Void = {}, onTogglePin: @escaping () -> Void = {},
         photoLoader: ShelfPhotoThumbnailLoader = .shared) {
        dashboardContent = NotchShelfDashboard(photoLoader: photoLoader)
        codexContent = ShelfUsageSummary(onAction: onAction)
        self.onAction = onAction
        self.onPage = onPage
        self.onDismiss = onDismiss
        self.onTogglePin = onTogglePin
        super.init(frame: .zero)
        wantsLayer = true
        mask.fillColor = NSColor.black.cgColor
        layer?.mask = mask
        outline.fillColor = NSColor.clear.cgColor
        outline.lineWidth = 2
        outline.zPosition = 1
        layer?.addSublayer(outline)

        material.material = .popover
        material.blendingMode = .behindWindow
        material.state = .active
        material.setAccessibilityElement(false)
        addSubview(material)
        content.wantsLayer = true
        addSubview(content)
        configureNavigation()
        configureDashboard()
        content.addSubview(codexContent)
        configureTray()
        configureTools()
        configureLabel(feedback, size: 11, color: .secondaryLabelColor)
        feedback.maximumNumberOfLines = 2
        feedback.lineBreakMode = .byWordWrapping
        feedback.cell?.wraps = true
        feedback.cell?.usesSingleLineMode = false
        feedback.setAccessibilityRole(.staticText)
        content.addSubview(feedback)

        themeIsReady = true
        updateAccessibilityAppearance()
        update(state: state, page: page, feedback: nil, animated: false)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    var bodySize: NSSize { Self.bodySize(for: state, page: page) }

    func setPinned(_ pinned: Bool) {
        pin.image = NSImage(systemSymbolName: pinned ? "pin.fill" : "pin", accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: 14, weight: .medium))
        pin.selected = pinned
        pin.setAccessibilityValue(pinned ? 1 : 0)
        let hint = pinned ? DCText("고정을 풉니다.") : DCText("포인터가 벗어나도 선반을 열어 둡니다.")
        pin.setAccessibilityHelp(hint)
        pin.toolTip = hint
    }

    static func bodySize(for state: NotchShelfState, page: NotchShelfPage) -> NSSize {
        let density = state.density
        let (width, contentHeight): (CGFloat, CGFloat) = switch state.visiblePage(page) {
        case .dashboard:
            (state.homeColumns == .three ? (density == .compact ? 440 : 480) : density.width,
             NotchShelfDashboard.height(for: state))
        case .tray:
            (density.width, density.trayRowHeight + density.trayActionGap + density.trayActionHeight)
        case .codex:
            (density.width, ShelfUsageSummary.height(density: density, providerCount: state.providers.count))
        case .tools:
            (state.toolColumns == .four ? (density == .compact ? 410 : 440) : density.width,
             NotchShelfTools.height(for: state))
        }
        return NSSize(width: width,
                      height: sectionTop(for: density) + contentHeight + density.bottomInset)
    }

    fileprivate static func sectionTop(for density: NotchShelfDensity) -> CGFloat {
        density.navigationTop + navigationHeight + sectionGap
    }

    private var expandedSize: NSSize {
        NSSize(width: bodySize.width,
               height: bodySize.height + (message == nil || page == .tools ? 0 : NotchDropGeometry.shelfFeedbackHeight))
    }

    private var targetSize: NSSize { expanded ? expandedSize : Self.collapsedSize }

    func update(state: NotchShelfState, page requestedPage: NotchShelfPage, feedback message: String?, animated: Bool) {
        let previous = targetSize
        let page = state.visiblePage(requestedPage)
        let pageChanged = self.page != page
        let themeChanged = self.state.theme != state.theme
        let accentChanged = self.state.accent != state.accent
        let previousFocus = window?.firstResponder as? ShelfControl
        self.state = state
        self.page = page
        self.message = message
        for destination in NotchShelfPage.allCases {
            let control = pageControl(destination)
            control.isHidden = !state.pages.contains(destination)
            control.selected = page == destination
        }
        dashboardContent.isHidden = page != .dashboard
        if pageChanged && page != .dashboard { dashboardContent.endEditing() }
        codexContent.isHidden = page != .codex
        updateDashboardPresentation()
        trayContent.isHidden = page != .tray
        toolsContent.isHidden = page != .tools
        if pageChanged && page != .tools { toolsContent.endEditing() }
        feedback.stringValue = message ?? ""
        feedback.toolTip = message
        feedback.isHidden = message == nil || page == .tools
        toolsContent.setFooterMessage(page == .tools ? message : nil)

        dashboardContent.update(state: state)
        codexContent.update(state: state, providers: state.providers)
        updateTray()
        toolsContent.update(state: state)
        if themeChanged { updateAccessibilityAppearance() }
        if !themeChanged && (accentChanged || state.accent == .system) { refreshPalette() }
        updateKeyLoop(previousFocus: previousFocus)
        needsLayout = true
        layoutSubtreeIfNeeded()

        if previous != targetSize { retarget(animated: animated) }
        if pageChanged, animated, expanded, !reduceMotion {
            let current: NSView = switch page {
            case .dashboard: dashboardContent
            case .codex: codexContent
            case .tray: trayContent
            case .tools: toolsContent
            }
            let settle = CABasicAnimation(keyPath: "opacity")
            settle.fromValue = 0.55
            settle.toValue = 1
            settle.timingFunction = CAMediaTimingFunction(name: .easeOut)
            settle.duration = 0.14
            current.layer?.add(settle, forKey: "page")
        }
    }

    func setExpanded(_ expanded: Bool, animated: Bool, completion: (() -> Void)? = nil) {
        self.expanded = expanded
        updateDashboardPresentation()
        if !expanded {
            dashboardContent.endEditing()
            toolsContent.endEditing()
        }
        motionFinished = completion
        layoutSubtreeIfNeeded()
        retarget(animated: animated)
    }

    func focusFirstControl() {
        updateKeyLoop()
        window?.makeFirstResponder(pageControl(page))
    }

    override func viewDidHide() {
        super.viewDidHide()
        updateDashboardPresentation()
    }

    override func viewDidUnhide() {
        super.viewDidUnhide()
        updateDashboardPresentation()
    }

    private func updateDashboardPresentation() {
        dashboardContent.setPresented(expanded && page == .dashboard && !isHiddenOrHasHiddenAncestor)
    }

    func setInlineReturnContentOpacity(_ opacity: CGFloat?) {
        inlineReturnContentOpacity = opacity
        drawPresentation()
    }

    override func cancelOperation(_ sender: Any?) { onDismiss() }

    func updateAccessibilityAppearance() {
        let workspace = NSWorkspace.shared
        let highContrast = workspace.accessibilityDisplayShouldIncreaseContrast
        let dark = state.theme == .island || state.theme == .dark
        let resolvedAppearance: NSAppearance.Name = switch (dark, highContrast) {
        case (true, true): .accessibilityHighContrastDarkAqua
        case (false, true): .accessibilityHighContrastAqua
        case (true, false): .darkAqua
        case (false, false): .aqua
        }
        appearance = state.theme == .system ? nil : NSAppearance(named: resolvedAppearance)
        refreshPalette()

        let previous = reduceMotion
        reduceMotion = workspace.accessibilityDisplayShouldReduceMotion
        if previous != reduceMotion, displayLink != nil || dissolveTask != nil { retarget(animated: true) }
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        if themeIsReady { refreshPalette() }
    }

    private func refreshPalette() {
        let workspace = NSWorkspace.shared
        let highContrast = workspace.accessibilityDisplayShouldIncreaseContrast
        let dark = effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
        let island = state.theme == .island
        let reducesTransparency = workspace.accessibilityDisplayShouldReduceTransparency
        material.isHidden = island || highContrast || reducesTransparency
        effectiveAppearance.performAsCurrentDrawingAppearance {
            let accent = state.accent.color
            let stroke = dark ? NSColor.white : NSColor.black
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            let fallback: NSColor = island ? .black : .windowBackgroundColor
            layer?.backgroundColor = fallback.cgColor
            outline.strokeColor = stroke.withAlphaComponent(highContrast ? 0.68 : 0.12).cgColor
            navigation.layer?.backgroundColor = NSColor.labelColor.withAlphaComponent(dark ? 0.085 : 0.055).cgColor
            trayIconPlate.layer?.backgroundColor = accent.withAlphaComponent(dark ? 0.13 : 0.11).cgColor
            trayIcon.contentTintColor = accent
            dashboardContent.applyPalette(accent: accent, dark: dark)
            toolsContent.applyPalette(accent: accent, dark: dark)
            for control in [dashboardPage, trayPage, codexPage, toolsPage, pin, settings, openTray, chooseFiles, pasteFiles] {
                control.applyPalette(accent: accent, dark: dark)
            }
            codexContent.refreshPalette()
            CATransaction.commit()
        }
    }

    func containsPresentedPoint(_ point: NSPoint) -> Bool { shapePath.contains(point) }

    override func hitTest(_ point: NSPoint) -> NSView? {
        let location = convert(point, from: superview)
        guard containsPresentedPoint(location) else { return nil }
        return super.hitTest(point)
    }

    override func scrollWheel(with event: NSEvent) {
        // A trackpad stroke advances once, even when its momentum continues.
        guard event.momentumPhase.isEmpty, abs(event.scrollingDeltaX) > abs(event.scrollingDeltaY) else {
            super.scrollWheel(with: event)
            return
        }
        if event.phase.contains(.began) || event.phase.isEmpty {
            scrollDelta = 0
            switchedDuringScroll = false
        }
        guard !switchedDuringScroll else { return }
        scrollDelta += event.scrollingDeltaX
        let threshold: CGFloat = event.hasPreciseScrollingDeltas ? 24 : 2
        guard abs(scrollDelta) >= threshold else { return }
        switchedDuringScroll = true
        movePage(by: scrollDelta < 0 ? 1 : -1)
    }

    private func movePage(by offset: Int) {
        let pages = state.pages
        guard let index = pages.firstIndex(of: page), pages.indices.contains(index + offset) else { return }
        let nextPage = pages[index + offset]
        let firstResponder = window?.firstResponder
        let hasPageFocus = pages.contains { firstResponder === pageControl($0) }
        onPage(nextPage)
        if hasPageFocus { window?.makeFirstResponder(pageControl(nextPage)) }
    }

    private func pageControl(_ page: NotchShelfPage) -> ShelfControl {
        switch page {
        case .dashboard: dashboardPage
        case .codex: codexPage
        case .tray: trayPage
        case .tools: toolsPage
        }
    }

    private func updateKeyLoop(previousFocus: ShelfControl? = nil) {
        let root = state.pages.map(pageControl) + [pin, settings]
        let actions: [ShelfControl] = switch page {
        case .dashboard: dashboardContent.keyControls
        case .codex: codexContent.keyControls
        case .tray: [openTray, chooseFiles] + (pasteFiles.isEnabled ? [pasteFiles] : [])
        case .tools: toolsContent.keyControls
        }
        let controls = root + actions.filter { $0.isEnabled && !$0.isHidden }
        for (control, next) in zip(controls, Array(controls.dropFirst()) + [root[0]]) {
            control.nextKeyView = next
        }
        if let focused = previousFocus ?? (window?.firstResponder as? ShelfControl),
           !controls.contains(where: { $0 === focused }) {
            window?.makeFirstResponder(pageControl(page))
        }
    }

    override func layout() {
        super.layout()
        let size = expandedSize
        let bodyHeight = bodySize.height
        let density = state.density
        let inset = density.inset
        let navigationTop = density.navigationTop
        let contentTop = Self.sectionTop(for: density)
        let headerButtonWidth: CGFloat = 28
        let settingsX = size.width - inset - headerButtonWidth
        let pinX = settingsX - headerButtonWidth - 3
        let navigationWidth = pinX - inset - 5
        let choiceWidth = (navigationWidth - 6) / CGFloat(state.pages.count)
        material.frame = bounds
        content.frame = NSRect(x: bounds.midX - size.width / 2, y: bounds.maxY - size.height,
                               width: size.width, height: size.height)
        place(navigation, x: inset, top: navigationTop, width: navigationWidth, height: Self.navigationHeight)
        for (index, destination) in state.pages.enumerated() {
            place(pageControl(destination), x: 3 + CGFloat(index) * choiceWidth, top: 3,
                  width: choiceWidth, height: Self.navigationHeight - 6)
        }
        place(pin, x: pinX, top: navigationTop, width: headerButtonWidth, height: Self.navigationHeight)
        place(settings, x: settingsX, top: navigationTop, width: headerButtonWidth, height: Self.navigationHeight)
        for section in [dashboardContent, trayContent, toolsContent] {
            place(section, x: inset, top: contentTop, width: size.width - inset * 2, height: bodyHeight - contentTop)
        }
        place(codexContent, x: inset, top: contentTop, width: size.width - inset * 2,
              height: ShelfUsageSummary.height(density: density, providerCount: state.providers.count))
        place(feedback, x: inset + Self.textInset, top: bodyHeight - 3, width: size.width - (inset + Self.textInset) * 2,
              height: NotchDropGeometry.shelfFeedbackHeight - 5)
        layoutTray()
        drawPresentation()
    }

    private func configureNavigation() {
        content.addSubview(navigation)
        content.addSubview(pin)
        content.addSubview(settings)
        pin.setAccessibilityRole(.checkBox)
        pin.handler = { [weak self] in self?.onTogglePin() }
        setPinned(false)
        settings.handler = { [weak self] in self?.onAction(.openSettings) }
        navigation.wantsLayer = true
        navigation.layer?.cornerCurve = .continuous
        navigation.layer?.cornerRadius = 10
        navigation.setAccessibilityElement(true)
        navigation.setAccessibilityRole(.radioGroup)
        navigation.setAccessibilityLabel(DCText("선반 보기"))
        for destination in NotchShelfPage.allCases {
            let control = pageControl(destination)
            navigation.addSubview(control)
            control.setAccessibilityRole(.radioButton)
            control.handler = { [weak self] in self?.onPage(destination) }
            control.moveSelection = { [weak self] in self?.movePage(by: $0) }
        }
    }

    private func configureDashboard() {
        content.addSubview(dashboardContent)
        dashboardContent.onControlsChanged = { [weak self] in self?.updateKeyLoop() }
        dashboardContent.onChange = { [weak self] widgets in self?.onAction(.setWidgets(widgets)) }
        dashboardContent.onAdd = { [weak self] in self?.onShowCatalog?(.widgets) }
        dashboardContent.onConfigureWorldClock = { [weak self] clock in self?.onConfigureWorldClock?(clock) }
        dashboardContent.onOpen = { [weak self] widget in
            guard let self else { return }
            switch widget {
            case .agenda: onAction(.openCalendar)
            case .tray: onAction(.openTray)
            case .quickNote: onAction(.openQuickNote)
            case .reminders: onAction(.openReminders)
            case .aiUsage: onAction(.openUsageSummary)
            case .packingList: onAction(.openPackingList)
            case .weather: onAction(.openWeather)
            case .date: onAction(.openCalendar)
            case .clock: onAction(.openClock)
            case .worldClock(let clock): onConfigureWorldClock?(clock)
            case .photo(let photo): onAction(.chooseWidgetPhoto(photo))
            }
        }
    }

    private func configureTray() {
        trayContent.wantsLayer = true
        content.addSubview(trayContent)
        configureLabel(trayTitle, size: 13, weight: .semibold)
        configureLabel(trayCount, size: 12, color: .secondaryLabelColor)
        trayTitle.setAccessibilityElement(false)
        trayCount.setAccessibilityElement(false)
        trayIconPlate.wantsLayer = true
        trayIconPlate.layer?.cornerCurve = .continuous
        trayIconPlate.layer?.cornerRadius = 7
        trayIcon.image = NSImage(systemSymbolName: "tray.full", accessibilityDescription: nil)
        trayIcon.symbolConfiguration = .init(pointSize: 13, weight: .medium)
        trayIcon.imageScaling = .scaleProportionallyDown
        trayIcon.setAccessibilityElement(false)
        trayIconPlate.addSubview(trayIcon)
        [trayIconPlate, trayTitle, trayCount].forEach { openTray.addSubview($0) }
        [openTray, chooseFiles, pasteFiles].forEach { trayContent.addSubview($0) }
        openTray.handler = { [weak self] in self?.onAction(.openTray) }
        chooseFiles.handler = { [weak self] in self?.onAction(.chooseFiles) }
        pasteFiles.handler = { [weak self] in self?.onAction(.storeClipboardFiles) }
    }

    private func configureTools() {
        content.addSubview(toolsContent)
        toolsContent.onControlsChanged = { [weak self] in self?.updateKeyLoop() }
        toolsContent.onAction = { [weak self] action in self?.onAction(action) }
        toolsContent.onShowCatalog = { [weak self] kind in self?.onShowCatalog?(kind) }
    }

    private func updateTray() {
        let count = max(0, state.trayCount)
        trayCount.stringValue = count == 0 ? DCText("비어 있음") : localizedNotchFileCount(count)
        let fileCount = count.formatted(.number.locale(DCLanguage.current.locale))
        let accessibilityCount = count == 1 ? DCText("보관 중인 파일 1개") : DCText("보관 중인 파일 %@개", fileCount)
        openTray.setAccessibilityValue(accessibilityCount)
        pasteFiles.isEnabled = state.canStoreClipboardFiles
    }

    private func layoutTray() {
        let width = trayContent.bounds.width
        let density = state.density
        let height = density.trayRowHeight
        let iconPlate: CGFloat = 23
        let labelTop = (height - 34) / 2
        place(openTray, x: 0, top: 0, width: width, height: height)
        place(trayIconPlate, x: Self.rowInset, top: (height - iconPlate) / 2, width: iconPlate, height: iconPlate)
        place(trayIcon, x: 3, top: 3, width: 17, height: 17)
        let titleX = Self.rowInset + 27
        place(trayTitle, x: titleX, top: labelTop, width: width - titleX - 29, height: 19)
        place(trayCount, x: titleX, top: labelTop + 19, width: width - titleX - 29, height: 15)
        let gap = density.trayActionGap
        let actionsTop = height + gap
        let half = (width - gap) / 2
        place(chooseFiles, x: 0, top: actionsTop, width: half, height: density.trayActionHeight)
        place(pasteFiles, x: half + gap, top: actionsTop, width: half, height: density.trayActionHeight)
    }

    private func drawPresentation() {
        guard let layer else { return }
        let displayedWidth = max(0, width.value)
        let displayedHeight = max(0, height.value)
        let visible = inlineReturnContentOpacity == nil
            ? NSRect(x: bounds.midX - displayedWidth / 2, y: bounds.maxY - displayedHeight,
                     width: displayedWidth, height: displayedHeight)
            : bounds
        shapePath = Self.path(in: visible)
        let layerRect = convertToLayer(visible)
        let layerPath = Self.path(in: layerRect)

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        mask.frame = layer.bounds
        mask.path = layerPath
        outline.frame = layer.bounds
        outline.path = layerPath
        // The content stays at its reading size. Reveal it once the curved
        // edges clear the header and controls, including on a mid-close reversal.
        let size = expandedSize
        let widthReveal = (displayedWidth / size.width - 0.87) / 0.12
        let heightReveal = (displayedHeight / size.height - 0.83) / 0.15
        let reveal = max(0, min(1, widthReveal, heightReveal))
        content.layer?.opacity = Float(inlineReturnContentOpacity ?? reveal * reveal * (3 - 2 * reveal))
        CATransaction.commit()
    }

    private static func path(in rect: NSRect) -> CGPath {
        NotchDropGeometry.shelfOutline(in: rect)
    }

    private func retarget(animated: Bool) {
        guard animated, window?.isVisible == true else {
            finishMotion()
            return
        }
        if reduceMotion || dissolveTask != nil {
            dissolve()
            return
        }
        let target = targetSize
        guard !width.isSettled(at: target.width) || !height.isSettled(at: target.height) else {
            finishMotion()
            return
        }
        if displayLink == nil {
            let link = displayLink(target: self, selector: #selector(stepMotion(_:)))
            previousFrameTime = CACurrentMediaTime()
            link.add(to: .main, forMode: .common)
            displayLink = link
        }
    }

    @objc private func stepMotion(_ link: CADisplayLink) {
        let target = targetSize
        let now = CACurrentMediaTime()
        let elapsed = min(1.0 / 30, now - (previousFrameTime ?? now))
        previousFrameTime = now
        width.step(toward: target.width, elapsed: elapsed)
        height.step(toward: target.height, elapsed: elapsed)
        if width.isSettled(at: target.width), height.isSettled(at: target.height) {
            finishMotion()
        } else {
            drawPresentation()
        }
    }

    private func dissolve() {
        // Keep the same silhouette throughout a short opacity-only transition.
        if dissolveTarget == expanded {
            width = ShelfSpring(value: expandedSize.width)
            height = ShelfSpring(value: expandedSize.height)
            drawPresentation()
            return
        }
        let oldOpacity: Float
        if dissolveTask != nil, let layer {
            oldOpacity = (layer.presentation() ?? layer).opacity
        } else {
            oldOpacity = Float(min(1, max(0, height.value / expandedSize.height)))
        }
        stopSpring()
        dissolveTask?.cancel()

        let newOpacity: Float = expanded ? 1 : 0
        guard abs(oldOpacity - newOpacity) > 0.01, let layer else {
            finishMotion()
            return
        }
        width = ShelfSpring(value: expandedSize.width)
        height = ShelfSpring(value: expandedSize.height)
        drawPresentation()
        dissolveTarget = expanded
        setSurfaceOpacity(newOpacity)

        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = oldOpacity
        fade.toValue = newOpacity
        fade.duration = 0.12 * Double(abs(oldOpacity - newOpacity))
        fade.timingFunction = CAMediaTimingFunction(name: .easeOut)
        layer.add(fade, forKey: "reducedMotion")
        dissolveTask = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(fade.duration)) } catch { return }
            self?.finishMotion()
        }
    }

    private func setSurfaceOpacity(_ opacity: Float) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer?.opacity = opacity
        CATransaction.commit()
    }

    private func stopSpring() {
        displayLink?.invalidate()
        displayLink = nil
        previousFrameTime = nil
    }

    private func finishMotion() {
        stopSpring()
        dissolveTask?.cancel()
        dissolveTask = nil
        dissolveTarget = nil
        layer?.removeAnimation(forKey: "reducedMotion")
        setSurfaceOpacity(1)
        width = ShelfSpring(value: targetSize.width)
        height = ShelfSpring(value: targetSize.height)
        drawPresentation()
        let done = motionFinished
        motionFinished = nil
        done?()
    }
}

private struct ShelfSpring {
    var value: CGFloat
    var velocity: CGFloat = 0

    func isSettled(at target: CGFloat) -> Bool {
        abs(value - target) < 0.32 && abs(velocity) < 8
    }

    mutating func step(toward target: CGFloat, elapsed: CFTimeInterval) {
        // Closed-form critically damped motion retains both position and velocity on reversal.
        let frequency: CGFloat = 26
        let delta = value - target
        let direction = velocity + frequency * delta
        let decay = exp(-frequency * elapsed)
        value = target + (delta + direction * elapsed) * decay
        velocity = (velocity - frequency * direction * elapsed) * decay
    }
}

@MainActor
final class ShelfUsageSummary: NSView {
    private static let headerHeight: CGFloat = 25
    private static let emptyHeight: CGFloat = 38
    private static let rowInset: CGFloat = 4
    private let caption = NSTextField(labelWithString: DCText("남은 한도"))
    private let details = ShelfControl(title: DCText("상세 보기"), label: DCText("AI 사용량 상세 보기"),
                                       style: .link, trailingSymbol: "chevron.right")
    private let rows = Dictionary(uniqueKeysWithValues: ShelfProvider.allCases.map { ($0, ShelfUsageRow(provider: $0)) })
    private var density = NotchShelfDensity.comfortable
    private var accent = NotchShelfAccent.system
    private(set) var providers: [ShelfProvider] = []

    var keyControls: [ShelfControl] { [details] + providers.compactMap { rows[$0]?.statusAction } }
    var inlineInsets: NSEdgeInsets {
        NSEdgeInsets(top: NotchShelfView.sectionTop(for: density), left: density.inset,
                     bottom: density.bottomInset, right: density.inset)
    }
    var inlineSize: NSSize {
        NSSize(width: density.width, height: Self.height(density: density, providerCount: providers.count) +
               inlineInsets.top + inlineInsets.bottom)
    }

    init(onAction: @escaping (NotchShelfAction) -> Void) {
        super.init(frame: .zero)
        wantsLayer = true
        configureLabel(caption, size: 11, weight: .semibold, color: .secondaryLabelColor)
        details.handler = { [weak self] in
            guard let self else { return }
            onAction(.openUsageDetails(providers))
        }
        addSubview(caption)
        addSubview(details)
        for provider in ShelfProvider.allCases {
            guard let row = rows[provider] else { continue }
            row.statusAction.handler = { onAction(provider.action) }
            addSubview(row)
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    static func height(density: NotchShelfDensity, providerCount: Int) -> CGFloat {
        providerCount == 0 ? emptyHeight : headerHeight + CGFloat(providerCount) * density.rowHeight
    }

    func update(state: NotchShelfState, providers: [ShelfProvider]) {
        if self.providers != providers || density != state.density { needsLayout = true }
        self.providers = providers
        density = state.density
        accent = state.accent
        if providers.isEmpty {
            caption.stringValue = state.connectedProviders.isEmpty
                ? DCText("AI 사용량 설정에서 서비스를 연결하세요.")
                : DCText("표시할 서비스를 선택하세요.")
        } else {
            caption.stringValue = DCText("남은 한도")
        }
        details.setLinkTitle(providers.isEmpty ? DCText("설정") : DCText("상세 보기"),
                             label: providers.isEmpty ? DCText("AI 사용량 설정…") : DCText("AI 사용량 상세 보기"))
        for (provider, row) in rows {
            row.isHidden = !providers.contains(provider)
            row.showsDivider = provider != providers.last
            if !row.isHidden { row.setUsage(state.usage(for: provider)) }
        }
        refreshPalette()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        refreshPalette()
    }

    func refreshPalette() {
        let dark = effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
        effectiveAppearance.performAsCurrentDrawingAppearance {
            let color = accent.color
            details.applyPalette(accent: color, dark: dark)
            for row in rows.values { row.statusAction.applyPalette(accent: color, dark: dark) }
        }
    }

    override func layout() {
        super.layout()
        let width = bounds.width
        let detailWidth: CGFloat = providers.isEmpty ? 80 : 100
        let offset = providers.isEmpty ? (Self.emptyHeight - Self.headerHeight) / 2 : 0
        place(caption, x: 7, top: 5 + offset, width: width - detailWidth - 16, height: 17)
        place(details, x: width - detailWidth, top: 1 + offset, width: detailWidth, height: 23)
        for (index, provider) in providers.enumerated() {
            guard let row = rows[provider] else { continue }
            place(row, x: Self.rowInset, top: Self.headerHeight + CGFloat(index) * density.rowHeight,
                  width: width - Self.rowInset * 2, height: density.rowHeight)
        }
    }
}

@MainActor
private final class ShelfUsageRow: NSView {
    private let provider: ShelfProvider
    private let icon: NSView
    private let name: NSTextField
    private let freshness = NSTextField(labelWithString: DCText("이전 기록"))
    let statusAction = ShelfControl(style: .link, trailingSymbol: "chevron.right")
    private let metrics = [ShelfUsageMetric(), ShelfUsageMetric()]
    private let divider = NSBox()
    private var showsCombinedPeriod = false

    var showsDivider = false { didSet { divider.isHidden = !showsDivider } }

    init(provider: ShelfProvider) {
        self.provider = provider
        name = NSTextField(labelWithString: provider.rawValue)
        icon = NSHostingView(rootView: AIProviderMark(provider: provider.mark).frame(width: 19, height: 19))
        super.init(frame: .zero)
        icon.setAccessibilityElement(false)
        configureLabel(name, size: 12, weight: .semibold)
        configureLabel(freshness, size: 10, weight: .medium, color: .secondaryLabelColor)
        freshness.setAccessibilityElement(false)
        divider.boxType = .separator
        divider.setAccessibilityElement(false)
        for view in [icon, name, freshness, statusAction, divider] + metrics { addSubview(view) }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    func setUsage(_ usage: NotchShelfProviderUsage) {
        let visible: [NotchShelfLimit?]
        let stale: Bool
        switch usage {
        case let .status(message):
            setStatus(message)
            stale = false
            visible = []
        case let .ready(limits, isStale):
            stale = isStale && !limits.isEmpty
            visible = selectLimits(limits)
            if limits.isEmpty { setStatus("사용량 데이터 없음") }
        }
        statusAction.isHidden = !visible.isEmpty
        freshness.isHidden = !stale
        for (index, metric) in metrics.enumerated() {
            let limit = visible.indices.contains(index) ? visible[index] : nil
            metric.isHidden = limit == nil
            if let limit { metric.setLimit(limit, provider: provider, stale: stale) }
        }
        needsLayout = true
    }

    private func selectLimits(_ limits: [NotchShelfLimit]) -> [NotchShelfLimit?] {
        showsCombinedPeriod = limits.contains { $0.group != nil }
        if showsCombinedPeriod {
            return limits.min(by: { $0.remaining < $1.remaining }).map { [$0] } ?? []
        }
        let fiveHour = limits.first { $0.period == "5시간" }
        let weekly = limits.first { $0.period.hasPrefix("주간") }
        if fiveHour != nil || weekly != nil { return [fiveHour, weekly] }
        return limits.prefix(metrics.count).map(Optional.some)
    }

    private func setStatus(_ message: String) {
        let localized = DCText(message)
        statusAction.setLinkTitle(localized, label: DCText("%@ 상세 보기 · %@", provider.rawValue, localized))
    }

    override func layout() {
        super.layout()
        let h = bounds.height
        let w = bounds.width
        let available: CGFloat = w - 114
        place(icon, x: 3, top: (h - 19) / 2, width: 19, height: 19)
        place(name, x: 30, top: (h - 18) / 2 - (freshness.isHidden ? 0 : 6), width: 85, height: 18)
        place(freshness, x: 30, top: (h - 18) / 2 + 11, width: 85, height: 13)
        place(statusAction, x: 112, top: (h - 26) / 2, width: w - 112, height: 26)
        let gap: CGFloat = 14
        let firstPeriodWidth = floor((available - gap) * 0.38)
        let secondPeriodWidth = available - firstPeriodWidth - gap
        let metricsStart = w - available - 3
        let top = (h - 34) / 2
        place(metrics[0], x: metricsStart, top: top,
              width: showsCombinedPeriod ? available : firstPeriodWidth, height: 34)
        place(metrics[1], x: metricsStart + firstPeriodWidth + gap, top: top, width: secondPeriodWidth, height: 34)
        place(divider, x: 3, top: h - 1, width: w - 6, height: 1)
    }
}

@MainActor
private final class ShelfUsageMetric: NSView {
    private let period = NSTextField(labelWithString: "")
    private let amount = NSTextField(labelWithString: "")

    init() {
        super.init(frame: .zero)
        configureLabel(period, size: 11, weight: .medium, color: .secondaryLabelColor)
        configureLabel(amount, size: 16, weight: .semibold)
        period.alignment = .right
        amount.alignment = .right
        for label in [period, amount] {
            label.setAccessibilityElement(false)
            addSubview(label)
        }
        setAccessibilityElement(true)
        setAccessibilityRole(.progressIndicator)
        setAccessibilityMinValue(0)
        setAccessibilityMaxValue(100)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    func setLimit(_ limit: NotchShelfLimit, provider: ShelfProvider, stale: Bool) {
        let remaining = min(100, max(0, limit.remaining))
        let weeklyPrefix = "주간 · "
        let displayPeriod: String
        if limit.period.hasPrefix(weeklyPrefix) {
            let scope = String(limit.period.dropFirst(weeklyPrefix.count))
            let displayScope = scope == "전체 모델" ? DCText(scope) : scope
            displayPeriod = DCText("주간") + " · " + displayScope
        } else {
            displayPeriod = DCText(limit.period)
        }
        let heading = [displayPeriod, limit.group.map { DCText($0) }].compactMap { $0 }.joined(separator: " · ")
        period.stringValue = heading
        let value = NSMutableAttributedString(string: "\(remaining)%", attributes: [
            .font: NSFont.monospacedDigitSystemFont(ofSize: 16, weight: .semibold),
            .foregroundColor: stale ? NSColor.secondaryLabelColor : NSColor.labelColor
        ])
        value.append(NSAttributedString(string: DCText(" 남음"), attributes: [
            .font: NSFont.systemFont(ofSize: 10, weight: .medium), .foregroundColor: NSColor.secondaryLabelColor
        ]))
        let paragraph = NSMutableParagraphStyle()
        paragraph.alignment = .right
        value.addAttribute(.paragraphStyle, value: paragraph, range: NSRange(location: 0, length: value.length))
        amount.attributedStringValue = value
        let subject = "\(provider.rawValue) \(heading)"
        let description = limit.group == nil ? DCText("%@ 남은 한도", subject) : DCText("%@ 가장 적게 남은 한도", subject)
        let label = stale ? DCText("이전 기록 · %@", description) : description
        toolTip = "\(label) \(remaining)%"
        setAccessibilityLabel(label)
        setAccessibilityValue(NSNumber(value: remaining))
    }

    override func layout() {
        super.layout()
        place(period, x: 0, top: 0, width: bounds.width, height: 14)
        place(amount, x: 0, top: 14, width: bounds.width, height: 20)
    }
}

@MainActor
class ShelfControl: NSButton {
    enum Style {
        case plain, tab, primary, secondary, hero, link
    }

    var handler: (() -> Void)?
    var moveSelection: ((Int) -> Void)?
    var selected = false { didSet { drawChrome() } }
    private let style: Style
    private let displayTitle: String
    private let customTitle: NSTextField?
    private let trailingMark: NSImageView?
    private var hovered = false
    private var tracking: NSTrackingArea?
    private var accent = NSColor.controlAccentColor
    private var dark = false

    init(title: String = "", icon: String? = nil, label: String? = nil, style: Style = .plain,
         trailingSymbol: String? = nil) {
        self.style = style
        displayTitle = title
        customTitle = style == .link ? NSTextField(labelWithString: title) : nil
        trailingMark = Self.symbolView(trailingSymbol, size: 9)
        super.init(frame: .zero)
        self.title = customTitle == nil ? title : ""
        imagePosition = title.isEmpty ? .imageOnly : .imageLeading
        alignment = .center
        font = .systemFont(ofSize: 12, weight: .medium)
        isBordered = false
        focusRingType = .default
        if let icon {
            let pointSize: CGFloat = title.isEmpty ? 15 : 12
            image = NSImage(systemSymbolName: icon, accessibilityDescription: nil)?
                .withSymbolConfiguration(.init(pointSize: pointSize, weight: .medium))
        }
        imageHugsTitle = true
        cell?.lineBreakMode = .byTruncatingTail
        toolTip = label ?? title
        setAccessibilityLabel(label ?? title)
        wantsLayer = true
        layer?.cornerCurve = .continuous
        layer?.cornerRadius = style == .hero ? 13 : 8
        target = self
        action = #selector(performAction)
        if let customTitle {
            configureLabel(customTitle, size: 11.5, weight: .medium)
            customTitle.alignment = .right
            customTitle.setAccessibilityElement(false)
            addSubview(customTitle)
        }
        if let trailingMark { addSubview(trailingMark) }
        drawChrome()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    private static func symbolView(_ symbol: String?, size: CGFloat) -> NSImageView? {
        guard let symbol, let image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil) else {
            return nil
        }
        let view = NSImageView(image: image)
        view.symbolConfiguration = .init(pointSize: size, weight: .medium)
        view.imageScaling = .scaleProportionallyDown
        view.setAccessibilityElement(false)
        return view
    }

    func setLinkTitle(_ title: String, label: String) {
        customTitle?.stringValue = title
        setAccessibilityLabel(label)
        toolTip = label
    }

    override var isEnabled: Bool { didSet { drawChrome() } }
    override var acceptsFirstResponder: Bool { isEnabled }
    override var canBecomeKeyView: Bool { isEnabled && window != nil && !isHiddenOrHasHiddenAncestor }

    var showsKeyboardFocus: Bool {
        // Responder restoration and mouse clicks still anchor the panel's key traversal.
        guard let panel = window as? NotchPanel, panel.acceptsKeyboard, isEnabled else { return false }
        return panel.isKeyWindow && panel.firstResponder === self && panel.keyboardFocusVisible
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        focusRingType = (window as? NotchPanel)?.acceptsKeyboard == true ? .none : .default
    }

    override func becomeFirstResponder() -> Bool {
        needsDisplay = true
        guard super.becomeFirstResponder() else { return false }
        if enclosingScrollView != nil { scrollToVisible(bounds) }
        return true
    }

    override func resignFirstResponder() -> Bool {
        needsDisplay = true
        return super.resignFirstResponder()
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        guard showsKeyboardFocus else { return }
        let inset: CGFloat = bounds.height >= 32 ? 4 : 2
        let radius: CGFloat = style == .hero ? 10 : 7
        let outline = NSBezierPath(roundedRect: bounds.insetBy(dx: inset, dy: inset), xRadius: radius, yRadius: radius)
        outline.lineWidth = NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast ? 2 : 1.5
        NSColor.keyboardFocusIndicatorColor.withAlphaComponent(1).setStroke()
        outline.stroke()
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func accessibilityPerformPress() -> Bool {
        guard accessibilityRole() == .menuButton else { return super.accessibilityPerformPress() }
        return accessibilityPerformShowMenu()
    }

    override func accessibilityPerformShowMenu() -> Bool {
        guard accessibilityRole() == .menuButton, isEnabled, !isHiddenOrHasHiddenAncestor else { return false }
        performClick(nil)
        return true
    }

    override func hitTest(_ point: NSPoint) -> NSView? { super.hitTest(point) == nil ? nil : self }

    override func keyDown(with event: NSEvent) {
        if let moveSelection {
            switch event.specialKey {
            case .leftArrow: moveSelection(-1); return
            case .rightArrow: moveSelection(1); return
            default: break
            }
        }
        super.keyDown(with: event)
    }

    override var focusRingMaskBounds: NSRect { bounds }

    override func drawFocusRingMask() {
        let radius: CGFloat = style == .hero ? 12 : 7
        NSBezierPath(roundedRect: bounds.insetBy(dx: 2, dy: 2), xRadius: radius, yRadius: radius).fill()
    }

    override func layout() {
        super.layout()
        let trailingInset = style == .hero ? CGFloat(24) : 15
        if let trailingMark {
            place(trailingMark, x: bounds.width - trailingInset, top: (bounds.height - 12) / 2, width: 10, height: 12)
        }
        if let customTitle {
            let titleWidth = bounds.width - 10 - (trailingMark == nil ? 0 : trailingInset)
            place(customTitle, x: 5, top: (bounds.height - 17) / 2, width: titleWidth, height: 17)
        }
    }

    override func updateTrackingAreas() {
        if let tracking { removeTrackingArea(tracking) }
        let area = NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .inVisibleRect, .activeAlways],
                                  owner: self, userInfo: nil)
        addTrackingArea(area)
        tracking = area
        super.updateTrackingAreas()
    }

    override func mouseEntered(with event: NSEvent) {
        hovered = true
        drawChrome()
    }

    override func mouseExited(with event: NSEvent) {
        hovered = false
        drawChrome()
    }

    override func highlight(_ flag: Bool) {
        super.highlight(flag)
        drawChrome()
    }

    func applyPalette(accent: NSColor, dark: Bool) {
        self.accent = accent
        self.dark = dark
        drawChrome()
    }

    private func drawChrome() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            let ink = resolvedInk
            let background = resolvedBackground
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            contentTintColor = ink
            customTitle?.textColor = ink
            trailingMark?.contentTintColor = style == .link ? ink : .tertiaryLabelColor
            layer?.backgroundColor = background?.cgColor
            if !displayTitle.isEmpty, customTitle == nil {
                let weight: NSFont.Weight = selected || style == .primary ? .semibold : .medium
                attributedTitle = NSAttributedString(string: displayTitle, attributes: [
                    .foregroundColor: ink, .font: NSFont.systemFont(ofSize: 12, weight: weight)
                ])
            }
            CATransaction.commit()
        }
        if accessibilityRole() == .radioButton { setAccessibilityValue(selected ? 1 : 0) }
    }

    private var resolvedInk: NSColor {
        guard isEnabled else { return .disabledControlTextColor }
        switch style {
        case .tab:
            return selected ? .labelColor : .secondaryLabelColor
        case .link:
            return hovered || isHighlighted ? .labelColor : .secondaryLabelColor
        case .plain:
            return displayTitle.isEmpty ? .secondaryLabelColor : .labelColor
        case .primary, .secondary, .hero:
            return .labelColor
        }
    }

    private var resolvedBackground: NSColor? {
        guard isEnabled else { return nil }
        let intensity: CGFloat = isHighlighted ? 0.15 : hovered ? 0.09 : 0
        if style == .primary || (style == .tab && selected) {
            let tint: CGFloat = style == .primary ? (dark ? 0.32 : 0.21) : (dark ? 0.30 : 0.19)
            if style == .tab, selected {
                let base = NSColor.labelColor.withAlphaComponent(dark ? 0.22 : 0.14)
                return base.blended(withFraction: 0.36, of: accent.withAlphaComponent(tint + intensity)) ?? base
            }
            return accent.withAlphaComponent(tint + intensity)
        }
        if style == .hero || style == .secondary {
            return NSColor.labelColor.withAlphaComponent((dark ? 0.068 : 0.045) + intensity)
        }
        return intensity == 0 ? nil : NSColor.labelColor.withAlphaComponent(intensity)
    }

    @objc private func performAction() { handler?() }
}

@MainActor
func configureLabel(_ label: NSTextField, size: CGFloat, weight: NSFont.Weight = .regular,
                            color: NSColor = .labelColor) {
    label.font = .systemFont(ofSize: size, weight: weight)
    label.textColor = color
    label.lineBreakMode = .byTruncatingTail
    label.maximumNumberOfLines = 1
}

@MainActor
func place(_ view: NSView, x: CGFloat, top: CGFloat, width: CGFloat, height: CGFloat) {
    guard let parent = view.superview else { return }
    let y = parent.isFlipped ? parent.bounds.minY + top : parent.bounds.maxY - top - height
    view.frame = NSRect(x: x, y: y, width: max(0, width), height: max(0, height))
}
