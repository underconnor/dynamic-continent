import SwiftUI

extension ShelfWeatherStore {
    func dashboardContent(at now: Date) -> NotchShelfWidgetContent {
        let city = location?.name
        switch display(at: now) {
        case .needsLocation:
            return .init(title: DCText("도시 선택"))
        case .loading:
            return .init(title: DCText("날씨 확인 중…"), caption: city)
        case .unavailable:
            return .init(title: DCText("날씨를 불러올 수 없음"), caption: city)
        case .ready(let reading, stale: let stale):
            let condition = reading.condition
            let subtitle = stale ? DCText("%@ · 지난 데이터", condition.title) : condition.title
            return .init(title: reading.temperatureLabel, subtitle: subtitle, caption: city, symbol: condition.symbol)
        }
    }
}

struct ShelfWeatherSettings: View {
    private enum Search {
        case idle, loading, results([ShelfWeatherLocation]), failed
    }

    @ObservedObject var weather: ShelfWeatherStore
    @State private var query = ""
    @State private var search: Search = .idle
    @State private var searchTask: Task<Void, Never>?

    var body: some View {
        Section {
            if let location = weather.location {
                LabeledContent {
                    Button(DCText("선택 해제")) { weather.select(nil) }
                } label: {
                    locationLabel(location)
                }
            }
            HStack {
                TextField(DCText("도시 이름"), text: $query)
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
                            if location.id == weather.location?.id {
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
            Label(DCText("날씨 도시"), systemImage: "cloud.sun")
        } footer: {
            VStack(alignment: .leading, spacing: 4) {
                Text(DCText("검색한 이름과 선택한 도시의 좌표를 Open-Meteo에 보냅니다."))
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
    let chooseCity: () -> Void
    @State private var openedAt = Date.now

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            VStack(alignment: .leading, spacing: 3) {
                if let location = weather.location {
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
                Button(DCText("도시 변경"), action: chooseCity)
                Button {
                    weather.refreshIfNeeded(force: true)
                } label: {
                    Image(systemName: "arrow.clockwise")
                }
                .disabled(weather.refreshing || weather.location == nil)
                .help(DCText("새로 고침"))
                .accessibilityLabel(DCText("새로 고침"))
            }
        }
        .buttonStyle(.borderless)
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    @ViewBuilder
    private var conditions: some View {
        switch weather.display() {
        case .needsLocation:
            Text(DCText("도시 선택"))
        case .loading:
            ProgressView(DCText("날씨 확인 중…"))
                .controlSize(.small)
        case .unavailable:
            Label(DCText("날씨를 불러올 수 없음"), systemImage: "cloud.slash")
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
