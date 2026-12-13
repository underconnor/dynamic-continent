import AppKit
import AVFoundation
import SwiftUI

@MainActor
final class HostSettingsSelection: ObservableObject {
    @Published var pane: HostSettingsPane = .general
    @Published var usageProvider: ShelfUsageProvider = .all
}

enum HostSettingsPane: String, CaseIterable {
    case general, appearance, dashboard, files, usage, tools, connections, labs, advanced, about

    var title: String {
        switch self {
        case .general: DCText("일반")
        case .appearance: DCText("모양")
        case .dashboard: DCText("대시보드")
        case .tools: DCText("도구")
        case .usage: DCText("AI 사용량")
        case .connections: DCText("연결")
        case .files: DCText("파일")
        case .labs: DCText("실험실")
        case .advanced: DCText("고급")
        case .about: DCText("앱 정보")
        }
    }

    var symbol: String {
        switch self {
        case .general: "gearshape"
        case .appearance: "paintbrush.pointed"
        case .dashboard: "widget.small"
        case .tools: "square.grid.2x2.fill"
        case .usage: "chart.bar.fill"
        case .connections: "link"
        case .files: "tray.full.fill"
        case .labs: "flask.fill"
        case .advanced: "slider.horizontal.3"
        case .about: "info.circle"
        }
    }

    var tint: Color {
        switch self {
        case .general: .gray
        case .appearance: .purple
        case .dashboard: .cyan
        case .tools: .blue
        case .usage: .teal
        case .connections: .indigo
        case .files: .orange
        case .labs: .pink
        case .advanced: .gray
        case .about: .gray
        }
    }
}

private struct WorldClockPickerRequest: Identifiable {
    let clock: ShelfWorldClock?
    var id: String { clock?.id.uuidString ?? "new" }
}

struct HostSettingsView: View {
    static let minimumSize = CGSize(width: 648, height: 460)
    static let idealSize = CGSize(width: 750, height: 540)
    static let menuBarIconVisibilityKey = "showsMenuBarIcon"
    static let usageTabKey = "showAIUsageTab"
    static let codexVisibilityKey = "showCodexInShelf"
    private static let claudeVisibilityKey = "showClaudeInShelf"
    private static let antigravityVisibilityKey = "showAntigravityInShelf"

    let model: HostSessionModel
    @ObservedObject var usage: CodexUsageStore
    let agenda: ShelfAgendaStore
    let weather: ShelfWeatherStore
    let claude: ClaudeUsageStore
    let antigravity: AntigravityUsageStore
    @ObservedObject var selection: HostSettingsSelection
    let refreshDrop: () -> Void
    let openShelf: () -> Void
    let openShelfMap: () -> Void
    let openAskAI: () -> Void
    let chooseWidgetPhoto: (ShelfPhotoWidget?) -> Void
    let beginSettingsReturn: () -> (() -> Void)?
    let beginSettingsHandoff: () -> Void

    @AppStorage(DCLanguage.defaultsKey) private var language = DCLanguage.system
    @AppStorage(Self.menuBarIconVisibilityKey) private var showsMenuBarIcon = false
    @AppStorage("notchDropEnabled") private var dropEnabled = true
    @AppStorage(HostSessionModel.nativeActivityPreferenceKey) private var nativeEnabled = false
    @AppStorage(ShelfOpeningScreen.defaultsKey) private var openingScreen = ShelfOpeningScreen.defaultValue
    @AppStorage(ShelfHoverPlacement.defaultsKey) private var hoverPlacement = ShelfHoverPlacement.notch
    @AppStorage(NotchShelfPreferences.openingHapticsKey) private var openingHaptics = true
    @AppStorage(NotchShelfPreferences.densityKey) private var density = NotchShelfDensity.comfortable
    @AppStorage(NotchShelfPreferences.themeKey) private var theme = NotchShelfTheme.island
    @AppStorage(NotchShelfPreferences.accentKey) private var accent = NotchShelfAccent.system
    @AppStorage(ShelfMusicPlayer.defaultsKey) private var musicPlayer = ShelfMusicPlayer.appleMusic
    @AppStorage(NotchShelfPreferences.toolsKey) private var toolPreference: String?
    @AppStorage(NotchShelfPreferences.favoritesKey) private var legacyTools: String?
    @AppStorage(NotchShelfPreferences.lastColorKey) private var lastSampledColor: String?
    @AppStorage(NotchShelfPreferences.widgetsKey) private var widgetPreference: String?
    @AppStorage(NotchShelfPreferences.homeColumnsKey) private var homeColumns = NotchShelfHomeColumns.two
    @AppStorage(NotchShelfPreferences.toolColumnsKey) private var toolColumns = NotchShelfToolColumns.three
    @AppStorage(NotchShelfPreferences.showsToolFinderKey) private var showsToolFinder = true
    @AppStorage(ShelfPackingListPreference.preferenceKey) private var packingListEnabled = false
    @AppStorage(ShelfMapExperiment.preferenceKey) private var mapEnabled = false
    @AppStorage(ShelfLanguageLabs.askAIKey) private var askAIEnabled = false
    @AppStorage(ShelfPhotoWidgetsPreference.key) private var photoWidgetsEnabled = false
    @AppStorage(Self.usageTabKey) private var usageTabOverride: Bool?
    @AppStorage(Self.codexVisibilityKey) private var codexVisibilityOverride: Bool?
    @AppStorage(Self.claudeVisibilityKey) private var claudeVisibilityOverride: Bool?
    @AppStorage(Self.antigravityVisibilityKey) private var antigravityVisibilityOverride: Bool?
    @State private var confirmPurge = false
    @State private var showsPackingListSheet = false
    @State private var presentedCatalog: ShelfCatalogKind?
    @State private var worldClockPicker: WorldClockPickerRequest?

    static func showsCodex(in defaults: UserDefaults = .standard, sourceConfigured: Bool? = nil) -> Bool {
        defaults.object(forKey: codexVisibilityKey) as? Bool
            ?? sourceConfigured ?? CodexUsageStore.hasConfiguredSource(in: defaults)
    }

    static func showsClaude(in defaults: UserDefaults = .standard, sourceConfigured: Bool? = nil) -> Bool {
        defaults.object(forKey: claudeVisibilityKey) as? Bool
            ?? sourceConfigured ?? ClaudeUsageStore.hasConfiguredSource(in: defaults)
    }

    static func showsAntigravity(in defaults: UserDefaults = .standard, sourceConfigured: Bool? = nil) -> Bool {
        defaults.object(forKey: antigravityVisibilityKey) as? Bool
            ?? sourceConfigured ?? AntigravityUsageStore.hasConfiguredSource(in: defaults)
    }

    var body: some View {
        NavigationSplitView(columnVisibility: .constant(.all)) {
            List(HostSettingsPane.allCases, id: \.self, selection: paneSelection) { pane in
                Label {
                    Text(pane.title)
                } icon: {
                    Image(systemName: pane.symbol)
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(.white)
                        .frame(width: 23, height: 23)
                        .background(pane.tint.gradient, in: .rect(cornerRadius: 6))
                }
                .tag(pane)
            }
            .listStyle(.sidebar)
            .accessibilityLabel(DCText("설정 항목"))
            .navigationSplitViewColumnWidth(min: 154, ideal: 174, max: 212)
        } detail: {
            detail
                .id(selection.pane)
                .navigationTitle(selection.pane.title)
        }
        .navigationSplitViewStyle(.balanced)
        .environment(\.locale, language.locale)
        .id(language)
        .toolbar(removing: .sidebarToggle)
        .frame(minWidth: Self.minimumSize.width, idealWidth: Self.idealSize.width,
               minHeight: Self.minimumSize.height, idealHeight: Self.idealSize.height)
        .onChange(of: language) {
            NotificationCenter.default.post(name: .dcLanguageDidChange, object: nil)
        }
        .onChange(of: showsMenuBarIcon) {
            NotificationCenter.default.post(name: .dcMenuBarVisibilityDidChange, object: nil)
        }
        .onChange(of: dropEnabled) { refreshDrop() }
        .onChange(of: hoverPlacement) { refreshDrop() }
        .onChange(of: openingHaptics) { refreshDrop() }
        .onChange(of: density) { refreshDrop() }
        .onChange(of: theme) { refreshDrop() }
        .onChange(of: accent) { refreshDrop() }
        .onChange(of: musicPlayer) { refreshDrop() }
        .onChange(of: toolPreference) { refreshDrop() }
        .onChange(of: widgetPreference) { refreshDrop() }
        .onChange(of: homeColumns) { refreshDrop() }
        .onChange(of: toolColumns) { refreshDrop() }
        .onChange(of: showsToolFinder) { refreshDrop() }
        .onChange(of: packingListEnabled) {
            if !packingListEnabled { showsPackingListSheet = false }
            refreshDrop()
        }
        .onChange(of: mapEnabled) { refreshDrop() }
        .onChange(of: askAIEnabled) { refreshDrop() }
        .onChange(of: photoWidgetsEnabled) { refreshDrop() }
        .sheet(isPresented: $showsPackingListSheet) {
            VStack(spacing: 0) {
                ShelfPackingListView(model: model)
                Divider()
                HStack {
                    Spacer()
                    Button(DCText("닫기")) { showsPackingListSheet = false }
                        .keyboardShortcut(.cancelAction)
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
            }
        }
        .sheet(item: $worldClockPicker) { request in
            worldClockSettingsPicker(request)
        }
        .onChange(of: usageTabOverride) { refreshDrop() }
        .onChange(of: codexVisibilityOverride) { refreshDrop() }
        .onChange(of: claudeVisibilityOverride) { refreshDrop() }
        .onChange(of: antigravityVisibilityOverride) { refreshDrop() }
        .onChange(of: nativeEnabled) { model.updateActivityPreference() }
        .alert(DCText("이전 실행의 임시 사본을 정리할까요?"), isPresented: $confirmPurge) {
            Button(DCText("취소"), role: .cancel) {}
            Button(DCText("정리"), role: .destructive) { model.purgePreviousStages() }
        } message: {
            Text(DCText("이전 AirDrop 전송이 끝났는지 먼저 확인해 주세요. 원본 파일은 보존됩니다."))
        }
    }

    @ViewBuilder
    private var detail: some View {
        if selection.pane == .usage {
            ShelfUsageDetailsView(
                usage: usage, claude: claude, antigravity: antigravity,
                allowedProviders: Set(ShelfUsageProvider.allCases),
                visibility: .init(tab: Binding(get: { appearancePreviewState.hasUsagePage }, set: { usageTabOverride = $0 }),
                                  codex: codexVisibility, claude: claudeVisibility, antigravity: antigravityVisibility),
                providerSelection: $selection.usageProvider,
                beginSettingsReturn: beginSettingsReturn, beginSettingsHandoff: beginSettingsHandoff
            )
        } else {
            Form {
                switch selection.pane {
                case .general: generalSettings
                case .appearance: appearanceSettings
                case .dashboard:
                    dashboardSettings
                    if dashboardWidgets.contains(.weather) {
                        ShelfWeatherSettings(weather: weather, beginSettingsHandoff: beginSettingsHandoff)
                    }
                case .tools: toolsSettings
                case .connections: connectionSettings
                case .files: fileSettings
                case .labs: labsSettings
                case .advanced: ShelfAdvancedSettings(openingHaptics: $openingHaptics)
                case .about: ShelfAboutSettings()
                case .usage: EmptyView()
                }
            }
            .formStyle(.grouped)
        }
    }

    private var paneSelection: Binding<HostSettingsPane?> {
        Binding(get: { selection.pane }, set: { pane in
            if let pane { selection.pane = pane }
        })
    }

    private var codexVisibility: Binding<Bool> {
        Binding(get: { codexVisibilityOverride ?? usage.isConnected }, set: { codexVisibilityOverride = $0 })
    }

    private var claudeVisibility: Binding<Bool> {
        Binding(get: { claudeVisibilityOverride ?? claude.isEnabled }, set: { claudeVisibilityOverride = $0 })
    }

    private var antigravityVisibility: Binding<Bool> {
        Binding(get: { antigravityVisibilityOverride ?? antigravity.isEnabled }, set: { antigravityVisibilityOverride = $0 })
    }

    private var generalSettings: some View {
        Group {
            Section {
                Picker(DCText("언어"), selection: $language) {
                    ForEach(DCLanguage.allCases) { Text($0.title).tag($0) }
                }
            }
            Section {
                Picker(DCText("선반 열기 방식"), selection: $hoverPlacement) {
                    Text(DCText("아일랜드와 바로 아래")).tag(ShelfHoverPlacement.belowMenuBar)
                    Text(DCText("아일랜드")).tag(ShelfHoverPlacement.notch)
                    Text(DCText("넓은 아일랜드")).tag(ShelfHoverPlacement.wideIsland)
                    Text(DCText("수동으로 열기")).tag(ShelfHoverPlacement.manual)
                }
                Picker(DCText("열 때 표시할 화면"), selection: $openingScreen) {
                    Text(DCText("홈")).tag(ShelfOpeningScreen.home)
                    Text(DCText("마지막 탭")).tag(ShelfOpeningScreen.last)
                }
                Toggle(DCText("메뉴 막대에 아이콘 표시"), isOn: $showsMenuBarIcon)
                if hoverPlacement == .manual {
                    Button(DCText("선반 열기"), action: openShelf)
                }
            } header: {
                Text(DCText("선반"))
            } footer: {
                if let shelfEntryHint { Text(shelfEntryHint) }
                if hoverPlacement == .wideIsland {
                    Text(DCText("시스템 활동으로 아일랜드가 넓어질 때를 위한 고정된 포인터 범위입니다. 클릭으로 열려면 아일랜드 자체를 누르세요."))
                }
            }
            Section {
                LabeledContent {
                    HStack {
                        ShelfHapticPreviewControls(enabled: openingHaptics)
                        Toggle(DCText("트랙패드 햅틱"), isOn: $openingHaptics)
                            .toggleStyle(.switch)
                            .labelsHidden()
                    }
                } label: {
                    Text(DCText("트랙패드 햅틱")).accessibilityHidden(true)
                }
            }
            AppUpdateSettings()
            AppStatisticsSettings()
            Section {
                Button(DCText("Dynamic Continent 종료")) { NSApp.terminate(nil) }
            }
        }
    }

    private var shelfEntryHint: String? {
        guard hoverPlacement == .manual else { return nil }
        return showsMenuBarIcon
            ? DCText("메뉴 막대의 Dynamic Continent에서 선반 열기를 선택하세요.")
            : DCText("Finder 또는 Spotlight에서 Dynamic Continent를 여세요. 선반에서는 톱니바퀴나 ⌘,로 설정을 엽니다.")
    }

    private var appearanceSettings: some View {
        Group {
            Section {
                Picker(DCText("크기"), selection: $density) {
                    ForEach(NotchShelfDensity.allCases) { Text($0.title).tag($0) }
                }
                Picker(DCText("색상 모드"), selection: $theme) {
                    ForEach(NotchShelfTheme.allCases) { Text($0.title).tag($0) }
                }
                Picker(DCText("강조 색상"), selection: $accent) {
                    ForEach(NotchShelfAccent.allCases) { option in
                        Label {
                            Text(option.title)
                        } icon: {
                            Image(systemName: "circle.fill")
                                .foregroundStyle(Color(nsColor: option.color))
                        }
                        .tag(option)
                    }
                }
            }
            Section(DCText("미리보기")) {
                let preview = ShelfAppearancePreview(state: appearancePreviewState)
                preview
                    .frame(width: preview.size.width, height: preview.size.height)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 8)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
        }
    }

    private var appearancePreviewState: NotchShelfState {
        var state = NotchShelfState()
        state.density = density
        state.theme = theme
        state.accent = accent
        state.usageTabOverride = usageTabOverride
        state.showsCodexUsage = codexVisibility.wrappedValue
        state.showsClaude = claudeVisibility.wrappedValue
        state.showsAntigravity = antigravityVisibility.wrappedValue
        return state
    }

    private var dashboardWidgets: [NotchShelfWidget] {
        NotchShelfPreferences.decodeWidgets(widgetPreference)
    }

    private var availableSettingsWidgets: [NotchShelfWidget] {
        NotchShelfWidget.allCases.filter { packingListEnabled || $0 != .packingList }
    }

    private var dashboardSettings: some View {
        Section {
            Picker(DCText("홈 열 개수"), selection: $homeColumns) {
                ForEach(NotchShelfHomeColumns.allCases, id: \.self) { columns in
                    Text(DCText("%d열", columns.rawValue)).tag(columns)
                }
            }
            if dashboardWidgets.isEmpty {
                Text(DCText("고정된 위젯이 없습니다."))
                    .foregroundStyle(.secondary)
            }
            ForEach(dashboardWidgets) { widget in
                LabeledContent {
                    HStack(spacing: 4) {
                        if let clock = widget.worldClock {
                            Button {
                                worldClockPicker = WorldClockPickerRequest(clock: clock)
                            } label: {
                                Image(systemName: "pencil")
                                    .frame(width: 24, height: 24)
                                    .contentShape(Rectangle())
                            }
                            .help(DCText("시간대 변경"))
                            .accessibilityLabel(DCText("%@ 세계 시계 편집", widget.title))
                        }
                        if let photo = widget.photo, photoWidgetsEnabled {
                            Button { chooseWidgetPhoto(photo) } label: {
                                Image(systemName: "pencil")
                                    .frame(width: 24, height: 24)
                                    .contentShape(Rectangle())
                            }
                            .help(DCText("사진 변경"))
                            .accessibilityLabel(DCText("%@ 사진 변경", photo.name))
                        }
                        widgetMoveButton(widget, offset: -1)
                        widgetMoveButton(widget, offset: 1)
                        Button {
                            saveWidgets(dashboardWidgets.filter { $0 != widget })
                        } label: {
                            Image(systemName: "minus.circle")
                                .frame(width: 24, height: 24)
                                .contentShape(Rectangle())
                        }
                        .help(DCText("위젯 제거"))
                        .accessibilityLabel(DCText("%@ 위젯 제거", widget.title))
                    }
                    .buttonStyle(.borderless)
                } label: {
                    arrangementLabel(widget.title, symbol: widget.symbol,
                                     inactiveReason: widgetInactiveReason(widget))
                }
            }
            catalogButton(.widgets, entries: .widgets(available: availableSettingsWidgets, saved: dashboardWidgets,
                                                      showsPhotos: photoWidgetsEnabled)) { item in
                switch item {
                case .worldClock:
                    presentedCatalog = nil
                    worldClockPicker = WorldClockPickerRequest(clock: nil)
                case .photo where photoWidgetsEnabled:
                    presentedCatalog = nil
                    chooseWidgetPhoto(nil)
                case .widget(let widget) where availableSettingsWidgets.contains(widget):
                    saveWidgets(dashboardWidgets + [widget])
                default: break
                }
            }
            if dashboardWidgets != NotchShelfWidget.defaultWidgets {
                Button(DCText("기본 위젯 복원")) { NotchShelfPreferences.saveWidgets(nil) }
            }
        } header: {
            Text(DCText("고정 위젯"))
        } footer: {
            Text(DCText("선반의 홈 탭에서 각 줄을 왼쪽부터 채웁니다."))
        }
    }

    private func widgetMoveButton(_ widget: NotchShelfWidget, offset: Int) -> some View {
        let earlier = offset < 0
        return Button {
            var widgets = dashboardWidgets
            guard let index = widgets.firstIndex(of: widget), widgets.indices.contains(index + offset) else { return }
            widgets.swapAt(index, index + offset)
            saveWidgets(widgets)
        } label: {
            Image(systemName: earlier ? "arrow.up" : "arrow.down")
                .frame(width: 24, height: 24)
                .contentShape(Rectangle())
        }
        .disabled(earlier ? widget == dashboardWidgets.first : widget == dashboardWidgets.last)
        .help(earlier ? DCText("위젯을 앞으로 이동") : DCText("위젯을 뒤로 이동"))
        .accessibilityLabel(earlier ? DCText("%@ 위젯을 앞으로 이동", widget.title) : DCText("%@ 위젯을 뒤로 이동", widget.title))
    }

    private func saveWidgets(_ widgets: [NotchShelfWidget]) {
        NotchShelfPreferences.saveWidgets(widgets)
    }

    private func widgetInactiveReason(_ widget: NotchShelfWidget) -> String? {
        if widget == .packingList && !packingListEnabled { return DCText("파일 설정에서 꺼짐") }
        if widget.photo != nil && !photoWidgetsEnabled { return DCText("실험실에서 꺼짐") }
        return nil
    }

    private func worldClockSettingsPicker(_ request: WorldClockPickerRequest) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(request.clock == nil ? DCText("세계 시계 추가") : DCText("세계 시계 편집"))
                    .font(.headline)
                Spacer()
                Button(DCText("취소")) { worldClockPicker = nil }
                    .keyboardShortcut(.cancelAction)
            }
            ShelfSettingsWorldClockPicker(clock: request.clock) { city in
                if let widgets = ShelfWorldClock.setZone(city.zoneIdentifier, cityIdentifier: city.cityIdentifier,
                                                        for: request.clock, in: dashboardWidgets) {
                    saveWidgets(widgets)
                }
                worldClockPicker = nil
            }
            .frame(height: ShelfWorldClockPicker.maximumReadingSize.height - 54)
        }
        .padding(16)
        .frame(width: ShelfWorldClockPicker.maximumReadingSize.width)
    }

    private func arrangementLabel(_ title: String, symbol: String, inactiveReason: String?) -> some View {
        Label {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                if let inactiveReason {
                    Text(inactiveReason)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        } icon: {
            Image(systemName: symbol)
        }
    }

    private var labsSettings: some View {
        Group {
            Section {
                Toggle(DCText("지도 사용"), isOn: $mapEnabled)
                Button(DCText("아일랜드에서 지도 열기"), action: openShelfMap)
                    .disabled(!mapEnabled)
            } header: {
                Label(DCText("지도"), systemImage: "map")
            } footer: {
                Text(DCText("아일랜드에서 장소와 주소를 검색합니다. 켜면 도구 탭에 지도를 추가할 수 있습니다."))
            }
            ShelfAskAILabSettings(askAIEnabled: $askAIEnabled, openAskAI: openAskAI) {
                selection.pane = .connections
            }
            Section {
                Toggle(DCText("사진 위젯 사용"), isOn: $photoWidgetsEnabled)
            } header: {
                Label(DCText("사진 위젯"), systemImage: "photo")
            } footer: {
                Text(DCText("선택한 사진을 홈에 추가합니다. 이 Mac에 작은 사본을 저장합니다."))
            }
        }
    }

    private var boardTools: [NotchShelfTool] {
        NotchShelfPreferences.decodeTools(toolPreference, legacy: legacyTools)
    }

    private var availableSettingsTools: [NotchShelfTool] {
        var availability = NotchShelfState()
        availability.showsPackingList = packingListEnabled
        availability.showsMap = mapEnabled
        availability.showsAskAI = askAIEnabled
        availability.lastSampledColor = lastSampledColor
        return availability.availableTools
    }

    private var toolsSettings: some View {
        Section {
            Toggle(DCText("도구 찾기"), isOn: $showsToolFinder)
            Picker(DCText("도구 열 개수"), selection: $toolColumns) {
                ForEach(NotchShelfToolColumns.allCases, id: \.self) { columns in
                    Text(DCText("%d열", columns.rawValue)).tag(columns)
                }
            }
            if boardTools.isEmpty {
                Text(DCText("표시할 도구가 없습니다.")).foregroundStyle(.secondary)
            }
            ForEach(boardTools) { tool in
                LabeledContent {
                    HStack(spacing: 4) {
                        if tool == .music {
                            Picker(DCText("음악 서비스"), selection: $musicPlayer) {
                                ForEach(ShelfMusicPlayer.allCases, id: \.self) { Text($0.title).tag($0) }
                            }
                            .labelsHidden()
                            .accessibilityLabel(DCText("음악 서비스"))
                        }
                        toolMoveButton(tool, offset: -1)
                        toolMoveButton(tool, offset: 1)
                        Button {
                            saveTools(boardTools.filter { $0 != tool })
                        } label: {
                            Image(systemName: "minus.circle")
                                .frame(width: 24, height: 24)
                                .contentShape(Rectangle())
                        }
                        .help(DCText("도구 제거"))
                        .accessibilityLabel(DCText("%@ 도구 제거", tool.title))
                    }
                    .buttonStyle(.borderless)
                } label: {
                    if tool == .copyLastColor, lastSampledColor == nil {
                        Label(tool.title, systemImage: tool.symbol)
                        Text(DCText("최근 색상 없음")).foregroundStyle(.secondary)
                    } else {
                        arrangementLabel(tool.title, symbol: tool.symbol, inactiveReason: inactiveToolReason(tool))
                    }
                }
            }
            catalogButton(.tools, entries: .tools(available: availableSettingsTools, saved: boardTools)) { item in
                guard case .tool(let tool) = item, availableSettingsTools.contains(tool) else { return }
                saveTools(boardTools + [tool])
            }
            if boardTools != NotchShelfTool.defaultTools {
                Button(DCText("기본 도구 복원")) { saveTools(NotchShelfTool.defaultTools) }
            }
        } header: {
            Text(DCText("도구 편집판"))
        } footer: {
            Text(DCText("선반의 도구 탭에 이 순서로 표시합니다."))
        }
    }

    private func inactiveToolReason(_ tool: NotchShelfTool) -> String? {
        switch tool {
        case .packingList where !packingListEnabled: DCText("파일 설정에서 꺼짐")
        case .map where !mapEnabled: DCText("실험실에서 꺼짐")
        case .askAI where !askAIEnabled: DCText("실험실에서 꺼짐")
        default: nil
        }
    }

    private func toolMoveButton(_ tool: NotchShelfTool, offset: Int) -> some View {
        let earlier = offset < 0
        return Button {
            var tools = boardTools
            guard let index = tools.firstIndex(of: tool), tools.indices.contains(index + offset) else { return }
            tools.swapAt(index, index + offset)
            saveTools(tools)
        } label: {
            Image(systemName: earlier ? "arrow.up" : "arrow.down")
                .frame(width: 24, height: 24)
                .contentShape(Rectangle())
        }
        .help(earlier ? DCText("도구 앞으로 이동") : DCText("도구 뒤로 이동"))
        .accessibilityLabel(earlier ? DCText("%@ 도구 앞으로 이동", tool.title) : DCText("%@ 도구 뒤로 이동", tool.title))
        .disabled(earlier ? tool == boardTools.first : tool == boardTools.last)
    }

    private func saveTools(_ tools: [NotchShelfTool]) {
        toolPreference = NotchShelfPreferences.encodeTools(tools)
    }

    private func catalogButton(_ kind: ShelfCatalogKind, entries: [ShelfCatalogEntry],
                               onAdd: @escaping (ShelfCatalogItem) -> Void) -> some View {
        let isPresented = Binding(get: { presentedCatalog == kind }, set: { shown in
            if !shown && presentedCatalog == kind { presentedCatalog = nil }
        })
        return Button { presentedCatalog = kind } label: {
            Label(kind.title, systemImage: "plus")
        }
        .popover(isPresented: isPresented) {
            ShelfSettingsCatalog(kind: kind, entries: entries, onAdd: onAdd)
                .frame(width: 390, height: 332)
                .padding(8)
        }
    }

    private var connectionSettings: some View {
        Group {
            ShelfTranslationConnectionSettings()
            ShelfAskAIConnectionSettings(beginSettingsHandoff: beginSettingsHandoff)
            ShelfAgendaSettingsView(store: agenda)
            CameraAccessSettings()
        }
    }

    private var fileSettings: some View {
        Group {
            Section {
                Toggle(DCText("선반에서 파일 받기"), isOn: $dropEnabled)
            } header: {
                Text(DCText("AirDrop 및 보관함"))
            } footer: {
                Text(DCText("화면 상단의 AirDrop 표시 위에 Finder 파일을 놓으세요. Option(⌥) 키를 누른 채 놓으면 보관함에 담습니다."))
            }
            Section {
                Toggle(DCText("체크리스트 사용"), isOn: $packingListEnabled)
                Button(DCText("체크리스트 열기")) { showsPackingListSheet = true }
                    .disabled(!packingListEnabled)
            } header: {
                Label(DCText("보관함 체크리스트"), systemImage: "list.bullet.clipboard")
            } footer: {
                Text(DCText("요청할 때 보관함의 파일 이름, 종류와 크기를 확인합니다. Markdown 체크리스트로 복사하거나 선반의 홈 탭에 고정할 수 있습니다."))
            }
            Section {
                Toggle(DCText("보관함 상태를 Live Activity로 표시"), isOn: $nativeEnabled)
                    .disabled(model.nativeStatus == .unsupported)
            } header: {
                Text("Live Activity")
            } footer: {
                if let hint = activityHint { Text(hint) }
            }
            Section(DCText("저장 공간")) {
                if let error = model.storageError {
                    Label(DCText(error), systemImage: "exclamationmark.triangle")
                } else if model.canPurgePreviousStages {
                    Button(DCText("이전 AirDrop 임시 사본 정리…")) { confirmPurge = true }
                } else {
                    Text(DCText("정리할 이전 AirDrop 임시 사본이 없습니다."))
                        .foregroundStyle(.secondary)
                }
            }
        }
    }

    private var activityHint: String? {
        switch model.nativeStatus {
        case .unsupported:
            DCText("이 기능에는 macOS 27.3 이상과 Live Activity 지원 버전의 앱이 필요합니다.")
        case .notAuthorized where nativeEnabled:
            DCText("시스템 설정에서 Live Activity를 허용해 주세요.")
        case .startFailed where nativeEnabled:
            DCText("보관함 활동을 시작하지 못했습니다.")
        default:
            nil
        }
    }
}

private struct ShelfSettingsCatalog: NSViewRepresentable {
    let kind: ShelfCatalogKind
    let entries: [ShelfCatalogEntry]
    let onAdd: (ShelfCatalogItem) -> Void

    func makeNSView(context: Context) -> ShelfCatalogView {
        ShelfCatalogView(kind: kind, entries: entries, focusesOnMount: true, onSelect: onAdd)
    }

    func updateNSView(_ view: ShelfCatalogView, context: Context) {
        view.onSelect = onAdd
        view.update(entries: entries)
    }
}

private struct ShelfAppearancePreview: NSViewRepresentable {
    let state: NotchShelfState

    var size: CGSize { NotchShelfView.bodySize(for: state, page: .tray) }

    func makeNSView(context: Context) -> NotchShelfView {
        let view = NotchShelfView(onAction: { _ in }, onPage: { _ in })
        view.setExpanded(true, animated: false)
        return view
    }

    func updateNSView(_ view: NotchShelfView, context: Context) {
        view.update(state: state, page: .tray, feedback: nil, animated: false)
    }
}

private struct CameraAccessSettings: View {
    @State private var status = AVCaptureDevice.authorizationStatus(for: .video)

    var body: some View {
        Section {
            LabeledContent(DCText("카메라 접근"), value: statusTitle)
        } header: {
            Text(DCText("거울"))
        } footer: {
            switch status {
            case .denied:
                Text(DCText("시스템 설정 › 개인정보 보호 및 보안 › 카메라에서 접근을 허용할 수 있습니다."))
            case .notDetermined:
                Text(DCText("거울을 열고 ‘카메라 허용’을 누르면 접근을 요청합니다."))
            default:
                EmptyView()
            }
        }
        .onAppear(perform: updateStatus)
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            updateStatus()
        }
    }

    private var statusTitle: String {
        switch status {
        case .authorized: DCText("허용됨")
        case .notDetermined: DCText("요청 전")
        case .denied: DCText("허용되지 않음")
        case .restricted: DCText("제한됨")
        @unknown default: DCText("확인할 수 없음")
        }
    }

    private func updateStatus() {
        status = AVCaptureDevice.authorizationStatus(for: .video)
    }
}
@MainActor
enum HostCompanionApplication {
    case claude, antigravity

    var applicationURL: URL? {
        let workspace = NSWorkspace.shared
        switch self {
        case .claude:
            return workspace.urlForApplication(withBundleIdentifier: "com.anthropic.claudefordesktop")
        case .antigravity:
            return workspace.urlForApplication(withBundleIdentifier: "com.google.antigravity")
                ?? workspace.urlForApplication(withBundleIdentifier: "com.google.antigravity-ide")
        }
    }

    var fallbackURL: URL {
        switch self {
        case .claude: URL(string: "https://claude.ai/settings/usage")!
        case .antigravity: URL(string: "https://antigravity.google/download")!
        }
    }

    func open(onFailure: @escaping @MainActor () -> Void = {}) {
        if let applicationURL {
            Self.openApplication(at: applicationURL, onFailure: onFailure)
        } else if !NSWorkspace.shared.open(fallbackURL) {
            onFailure()
        }
    }

    static func openApplication(at url: URL, onFailure: @escaping @MainActor () -> Void) {
        NSWorkspace.shared.openApplication(at: url, configuration: .init()) { _, error in
            guard error != nil else { return }
            Task { @MainActor in onFailure() }
        }
    }
}
