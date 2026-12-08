import AppKit
import SwiftUI

private extension ShelfWeatherStore.LocationState {
    var title: String {
        switch self {
        case .permissionRequired: DCText("위치 권한 필요")
        case .requestingPermission: DCText("위치 권한 확인 중…")
        case .denied: DCText("위치 접근이 꺼져 있음")
        case .locating: DCText("내 위치 확인 중…")
        case .unavailable: DCText("내 위치를 확인할 수 없음")
        case .available: DCText("내 위치")
        }
    }
}

extension ShelfWeatherStore {
    func dashboardContent(at now: Date) -> NotchShelfWidgetContent {
        let source = usesCurrentLocation ? DCText("내 위치") : location?.name
        switch display(at: now) {
        case .needsLocation:
            return .init(title: DCText("날씨 위치 선택"))
        case .loading:
            return .init(title: DCText("날씨 확인 중…"), caption: source)
        case .unavailable:
            return .init(title: DCText("날씨를 불러올 수 없음"), caption: source)
        case .currentLocation(let state):
            return .init(title: state.title, caption: source)
        case .ready(let reading, stale: let stale):
            let condition = reading.condition
            let subtitle = stale ? DCText("%@ · 지난 데이터", condition.title) : condition.title
            return .init(title: reading.temperatureLabel, subtitle: subtitle, caption: source, symbol: condition.symbol)
        }
    }
}

struct ShelfWeatherSettings: View {
    private enum Search {
        case idle, loading, results([ShelfWeatherLocation]), failed
    }

    @ObservedObject var weather: ShelfWeatherStore
    var beginSettingsHandoff: () -> Void = {}
    @State private var query = ""
    @State private var search: Search = .idle
    @State private var searchTask: Task<Void, Never>?

    var body: some View {
        Section {
            LabeledContent {
                if weather.usesCurrentLocation {
                    Button(DCText("내 위치 사용 중지")) { weather.select(weather.location) }
                } else {
                    Button(DCText("내 위치 사용"), action: weather.useCurrentLocation)
                }
            } label: {
                Label(DCText("내 위치"), systemImage: "location")
            }
            if weather.usesCurrentLocation { currentLocationStatus }
            if let location = weather.location {
                LabeledContent {
                    if weather.usesCurrentLocation {
                        Button(DCText("이 도시 사용")) { weather.select(location) }
                    } else {
                        Button(DCText("선택 해제")) { weather.select(nil) }
                    }
                } label: {
                    locationLabel(location)
                }
            }
            HStack {
                TextField(DCText("도시 이름"), text: $query, prompt: Text(DCText("예: 서울")))
                    .textFieldStyle(.roundedBorder)
                    .accessibilityLabel(DCText("도시 이름"))
                    .onSubmit(searchCities)
                Button(DCText("도시 검색"), action: searchCities)
                    .disabled(!canSearch)
            }
            switch search {
            case .idle:
                EmptyView()
            case .loading:
                ProgressView(DCText("도시 검색 중…"))
                    .controlSize(.small)
            case .results(let results) where results.isEmpty:
                Text(DCText("일치하는 도시가 없습니다."))
                    .foregroundStyle(.secondary)
            case .results(let results):
                ForEach(results) { location in
                    Button {
                        weather.select(location)
                        query = ""
                        search = .idle
                    } label: {
                        HStack {
                            locationLabel(location)
                            Spacer()
                            if !weather.usesCurrentLocation, location.id == weather.location?.id {
                                Image(systemName: "checkmark")
                                    .accessibilityLabel(DCText("선택됨"))
                            }
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.borderless)
                }
            case .failed:
                Text(DCText("도시를 검색할 수 없습니다."))
                    .foregroundStyle(.secondary)
            }
        } header: {
            Label(DCText("날씨 위치"), systemImage: "cloud.sun")
        } footer: {
            VStack(alignment: .leading, spacing: 4) {
                Text(DCText("도시 검색어와 선택한 도시의 좌표를 Open-Meteo에 보냅니다. 내 위치를 사용하면 대략적인 좌표를 보냅니다."))
                HStack(spacing: 10) {
                    Link(DCText("날씨 데이터 · Open-Meteo"), destination: ShelfWeatherAPI.license)
                    Link(DCText("도시 데이터 · GeoNames"), destination: ShelfWeatherAPI.geoNames)
                }
            }
        }
        .onChange(of: query) {
            searchTask?.cancel()
            search = .idle
        }
        .onDisappear { searchTask?.cancel() }
    }

    @ViewBuilder
    private var currentLocationStatus: some View {
        switch weather.locationState {
        case .permissionRequired, .requestingPermission, .unavailable:
            LabeledContent {
                Button(weather.locationState == .permissionRequired ? DCText("위치 권한 요청") : DCText("다시 시도"),
                       action: weather.useCurrentLocation)
            } label: {
                Text(weather.locationState.title)
            }
        case .denied:
            LabeledContent {
                Button(DCText("시스템 설정 열기")) {
                    let workspace = NSWorkspace.shared
                    if let url = workspace.urlForApplication(withBundleIdentifier: "com.apple.systempreferences") {
                        beginSettingsHandoff()
                        workspace.open(url)
                    }
                }
            } label: {
                VStack(alignment: .leading, spacing: 2) {
                    Text(weather.locationState.title)
                    Text(DCText("개인정보 보호 및 보안 → 위치 서비스에서 Dynamic Continent를 허용하세요."))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        case .locating:
            ProgressView(weather.locationState.title)
                .controlSize(.small)
        case .available:
            EmptyView()
        }
    }

    private var trimmedQuery: String {
        query.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var canSearch: Bool {
        if case .loading = search { return false }
        return (2...100).contains(trimmedQuery.count)
    }

    private func searchCities() {
        guard canSearch else { return }
        let name = trimmedQuery
        searchTask?.cancel()
        search = .loading
        searchTask = Task {
            do {
                let results = try await ShelfWeatherAPI.search(name, language: DCLanguage.current.languageCode)
                guard !Task.isCancelled else { return }
                search = .results(results)
            } catch {
                guard !Task.isCancelled else { return }
                search = .failed
            }
        }
    }

    private func locationLabel(_ location: ShelfWeatherLocation) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(location.name)
            if !location.region.isEmpty {
                Text(location.region)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }
}

struct ShelfWeatherDetail: View {
    @ObservedObject var weather: ShelfWeatherStore
    let chooseSource: () -> Void
    @State private var openedAt = Date.now

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            VStack(alignment: .leading, spacing: 3) {
                if weather.usesCurrentLocation {
                    Label(DCText("내 위치"), systemImage: "location")
                        .font(.title3.weight(.semibold))
                } else if let location = weather.location {
                    Text(location.name)
                        .font(.title3.weight(.semibold))
                        .lineLimit(1)
                    if !location.region.isEmpty {
                        Text(location.region)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }
            }
            TimelineView(.periodic(from: openedAt, by: 60)) { tick in
                conditions
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .task(id: tick.date) {
                        guard !Task.isCancelled else { return }
                        weather.refreshIfNeeded()
                    }
            }
            Spacer(minLength: 0)
            Divider()
            HStack {
                Link(DCText("날씨 데이터 · Open-Meteo"), destination: ShelfWeatherAPI.license)
                    .font(.caption)
                Spacer()
                Button(DCText("날씨 설정"), action: chooseSource)
                Button {
                    weather.refreshIfNeeded(force: true)
                } label: {
                    Image(systemName: "arrow.clockwise")
                }
                .disabled(weather.refreshing || !weather.hasSource || currentLocationNeedsPermission)
                .help(DCText("새로 고침"))
                .accessibilityLabel(DCText("새로 고침"))
            }
        }
        .buttonStyle(.borderless)
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private var currentLocationNeedsPermission: Bool {
        guard weather.usesCurrentLocation else { return false }
        switch weather.locationState {
        case .permissionRequired, .requestingPermission, .denied: return true
        case .locating, .unavailable, .available: return false
        }
    }

    @ViewBuilder
    private var conditions: some View {
        switch weather.display() {
        case .needsLocation:
            Text(DCText("날씨 위치 선택"))
        case .loading:
            ProgressView(DCText("날씨 확인 중…"))
                .controlSize(.small)
        case .unavailable:
            Label(DCText("날씨를 불러올 수 없음"), systemImage: "cloud.slash")
                .foregroundStyle(.secondary)
        case .currentLocation(.locating):
            ProgressView(weather.locationState.title)
                .controlSize(.small)
        case .currentLocation(let state):
            Label(state.title, systemImage: "location.slash")
                .foregroundStyle(.secondary)
        case .ready(let reading, stale: let stale):
            HStack(spacing: 12) {
                Image(systemName: reading.condition.symbol)
                    .font(.system(size: 34, weight: .medium))
                    .foregroundStyle(.tint)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(reading.temperatureLabel)
                        .font(.system(size: 30, weight: .semibold).monospacedDigit())
                    Text(stale ? DCText("%@ · 지난 데이터", reading.condition.title) : reading.condition.title)
                        .foregroundStyle(.secondary)
                }
            }
        }
    }
}
