import Combine
import Foundation

struct ShelfWeatherLocation: Codable, Equatable, Identifiable, Sendable {
    let id: Int
    let name: String
    let latitude: Double
    let longitude: Double
    let admin1: String?
    let admin2: String?
    let country: String?
    let feature_code: String?

    var region: String {
        var seen: Set<String> = [name]
        return [admin2, admin1, country].compactMap { $0 }
            .filter { !$0.isEmpty && seen.insert($0).inserted }.joined(separator: " · ")
    }
}

struct ShelfWeatherReading: Codable, Sendable {
    let time: Date
    let temperature: Double
    let code: Int
    let isDay: Bool

    var temperatureLabel: String {
        Measurement(value: temperature, unit: UnitTemperature.celsius)
            .formatted(.measurement(width: .abbreviated, usage: .weather,
                                    numberFormatStyle: .number.precision(.fractionLength(0)))
                .locale(DCLanguage.current.locale))
    }

    var condition: (title: String, symbol: String) {
        switch code {
        case 0: (DCText("맑음"), isDay ? "sun.max.fill" : "moon.stars.fill")
        case 1: (DCText("대체로 맑음"), isDay ? "cloud.sun.fill" : "cloud.moon.fill")
        case 2: (DCText("구름 조금"), isDay ? "cloud.sun.fill" : "cloud.moon.fill")
        case 3: (DCText("흐림"), "cloud.fill")
        case 45, 48: (DCText("안개"), "cloud.fog.fill")
        case 51, 53, 55: (DCText("이슬비"), "cloud.drizzle.fill")
        case 56, 57, 66, 67: (DCText("어는 비"), "cloud.sleet.fill")
        case 61, 63, 65: (DCText("비"), "cloud.rain.fill")
        case 71, 73, 75, 77: (DCText("눈"), "cloud.snow.fill")
        case 80, 81, 82: (DCText("소나기"), "cloud.heavyrain.fill")
        case 85, 86: (DCText("눈 소나기"), "cloud.snow.fill")
        case 95, 96, 99: (DCText("뇌우"), "cloud.bolt.rain.fill")
        default: (DCText("날씨 상태 미확인"), "cloud")
        }
    }
}

enum ShelfWeatherAPI {
    static let license = URL(string: "https://open-meteo.com/en/license")!
    static let geoNames = URL(string: "https://www.geonames.org/")!

    private static let session: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 8
        configuration.timeoutIntervalForResource = 12
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        return URLSession(configuration: configuration)
    }()

    // GeoNames does not consistently index the short names of Korean metropolitan cities.
    private static let koreanAliases = [
        "서울": "Seoul", "부산": "Busan", "대구": "Daegu", "인천": "Incheon",
        "광주": "Gwangju", "대전": "Daejeon", "울산": "Ulsan", "세종": "Sejong",
        "제주": "Jeju",
    ]

    private struct LocationResponse: Decodable {
        let results: [ShelfWeatherLocation]?
    }

    private struct WeatherResponse: Decodable {
        struct Current: Decodable {
            let time: TimeInterval
            let temperature_2m: Double
            let weather_code: Int
            let is_day: Int
        }

        let current: Current
    }

    static func search(_ query: String, language: String) async throws -> [ShelfWeatherLocation] {
        let query = query.trimmingCharacters(in: .whitespacesAndNewlines).precomposedStringWithCanonicalMapping
        guard (2...100).contains(query.count) else { return [] }
        let alias = koreanAliases[query]
        var items = [
            URLQueryItem(name: "name", value: alias ?? query),
            URLQueryItem(name: "count", value: "8"),
            URLQueryItem(name: "language", value: language),
        ]
        if alias != nil { items.append(URLQueryItem(name: "countryCode", value: "KR")) }
        let response: LocationResponse = try await fetch(host: "geocoding-api.open-meteo.com", path: "/v1/search", items: items)
        var seen = Set<Int>()
        return (response.results ?? []).filter {
            !$0.name.isEmpty && $0.feature_code?.hasPrefix("P") == true
                && (-90...90).contains($0.latitude) && (-180...180).contains($0.longitude)
                && seen.insert($0.id).inserted
        }
    }

    static func current(for location: ShelfWeatherLocation) async throws -> ShelfWeatherReading {
        let response: WeatherResponse = try await fetch(host: "api.open-meteo.com", path: "/v1/forecast", items: [
            URLQueryItem(name: "latitude", value: String(location.latitude)),
            URLQueryItem(name: "longitude", value: String(location.longitude)),
            URLQueryItem(name: "current", value: "temperature_2m,weather_code,is_day"),
            URLQueryItem(name: "timeformat", value: "unixtime"),
            URLQueryItem(name: "forecast_days", value: "1"),
        ])
        let current = response.current
        return ShelfWeatherReading(time: Date(timeIntervalSince1970: current.time),
                                   temperature: current.temperature_2m, code: current.weather_code, isDay: current.is_day == 1)
    }

    private static func fetch<Response: Decodable>(host: String, path: String, items: [URLQueryItem]) async throws -> Response {
        var components = URLComponents()
        components.scheme = "https"
        components.host = host
        components.path = path
        components.queryItems = items
        guard let url = components.url else { throw URLError(.badURL) }
        let (data, response) = try await session.data(from: url)
        guard let response = response as? HTTPURLResponse, (200..<300).contains(response.statusCode) else {
            throw URLError(.badServerResponse)
        }
        return try JSONDecoder().decode(Response.self, from: data)
    }
}

@MainActor
final class ShelfWeatherStore: ObservableObject {
    enum Display {
        case needsLocation, loading, unavailable
        case ready(ShelfWeatherReading, stale: Bool)
    }

    private struct CachedWeather: Codable {
        let locationID: Int
        let reading: ShelfWeatherReading
        let fetchedAt: Date
    }

    private static let locationKey = "shelfWeatherLocation"
    private static let cacheKey = "shelfWeatherReading"
    private static let refreshInterval: TimeInterval = 15 * 60
    private static let retryInterval: TimeInterval = 2 * 60
    private static let maximumReadingAge: TimeInterval = 6 * 60 * 60
    private let defaults: UserDefaults

    @Published private(set) var location: ShelfWeatherLocation?
    @Published private var cached: CachedWeather?
    @Published private(set) var refreshing = false
    private var lastAttempt: Date?
    private var refreshTask: Task<Void, Never>?

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        let decoder = JSONDecoder()
        location = defaults.data(forKey: Self.locationKey).flatMap { try? decoder.decode(ShelfWeatherLocation.self, from: $0) }
        cached = defaults.data(forKey: Self.cacheKey).flatMap { try? decoder.decode(CachedWeather.self, from: $0) }
    }

    func select(_ location: ShelfWeatherLocation?) {
        guard self.location != location else { return }
        refreshTask?.cancel()
        refreshing = false
        lastAttempt = nil
        if self.location?.id != location?.id {
            cached = nil
            defaults.removeObject(forKey: Self.cacheKey)
        }
        self.location = location
        defaults.set(location.flatMap { try? JSONEncoder().encode($0) }, forKey: Self.locationKey)
        refreshIfNeeded()
    }

    func display(at now: Date = .now) -> Display {
        guard let location else { return .needsLocation }
        if let cached, cached.locationID == location.id {
            let readingAge = now.timeIntervalSince(cached.reading.time)
            if (-Self.refreshInterval..<Self.maximumReadingAge).contains(readingAge) {
                let fetchedAge = now.timeIntervalSince(cached.fetchedAt)
                return .ready(cached.reading, stale: fetchedAge < 0 || fetchedAge >= Self.refreshInterval
                              || readingAge >= 2 * Self.refreshInterval)
            }
        }
        return refreshing || lastAttempt == nil ? .loading : .unavailable
    }

    func refreshIfNeeded(force: Bool = false, now: Date = .now) {
        guard let location, !refreshing else { return }
        if !force {
            if let lastAttempt, (0..<Self.retryInterval).contains(now.timeIntervalSince(lastAttempt)) { return }
            if let cached, cached.locationID == location.id,
               (0..<Self.refreshInterval).contains(now.timeIntervalSince(cached.fetchedAt)),
               case .ready = display(at: now) { return }
        }
        lastAttempt = now
        refreshing = true
        refreshTask = Task { [weak self] in
            let reading = try? await ShelfWeatherAPI.current(for: location)
            guard !Task.isCancelled, let self, self.location == location else { return }
            if let reading,
               (-Self.refreshInterval..<Self.maximumReadingAge).contains(Date.now.timeIntervalSince(reading.time)) {
                let snapshot = CachedWeather(locationID: location.id, reading: reading, fetchedAt: .now)
                self.cached = snapshot
                defaults.set(try? JSONEncoder().encode(snapshot), forKey: Self.cacheKey)
            }
            refreshing = false
            refreshTask = nil
        }
    }
}
