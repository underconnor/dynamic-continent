import Combine
import CoreLocation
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
    static let license = URL(string: "https://open-meteo.com/en/terms")!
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

    static func current(for coordinates: ShelfWeatherCoordinates) async throws -> ShelfWeatherReading {
        let response: WeatherResponse = try await fetch(host: "api.open-meteo.com", path: "/v1/forecast", items: [
            URLQueryItem(name: "latitude", value: String(coordinates.latitude)),
            URLQueryItem(name: "longitude", value: String(coordinates.longitude)),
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
    var beginPermissionRequest: (() -> (() -> Void)?)?
    enum LocationState: Equatable {
        case permissionRequired, requestingPermission, denied, locating, unavailable, available
    }

    enum Display {
        case needsLocation, loading, unavailable
        case currentLocation(LocationState)
        case ready(ShelfWeatherReading, stale: Bool)
    }

    private struct CachedWeather: Codable {
        let locationID: Int?
        let reading: ShelfWeatherReading
        let fetchedAt: Date
    }

    private struct DeviceWeather {
        let coordinates: ShelfWeatherCoordinates
        let snapshot: CachedWeather
        var stale = false
    }

    private static let locationKey = "shelfWeatherLocation"
    private static let cacheKey = "shelfWeatherReading"
    private static let currentLocationKey = "shelfWeatherUsesCurrentLocation"
    private static let refreshInterval: TimeInterval = 15 * 60
    private static let retryInterval: TimeInterval = 2 * 60
    private static let maximumReadingAge: TimeInterval = 6 * 60 * 60
    private let defaults: UserDefaults
    private let locator: any ShelfWeatherLocating
    private let currentWeather: (ShelfWeatherCoordinates) async throws -> ShelfWeatherReading

    @Published private(set) var location: ShelfWeatherLocation?
    @Published private(set) var usesCurrentLocation: Bool
    @Published private(set) var locationState: LocationState = .permissionRequired
    @Published private var cached: CachedWeather?
    private var deviceCache: DeviceWeather?
    private var authorization: CLAuthorizationStatus?
    private var restoreAfterPermission: (() -> Void)?
    @Published private(set) var refreshing = false
    private var lastAttempt: Date?
    private var refreshTask: Task<Void, Never>?

    var hasSource: Bool { usesCurrentLocation || location != nil }

    init(defaults: UserDefaults = .standard, locator: any ShelfWeatherLocating = ShelfWeatherDeviceLocation(),
         currentWeather: @escaping (ShelfWeatherCoordinates) async throws -> ShelfWeatherReading = ShelfWeatherAPI.current) {
        self.defaults = defaults
        self.locator = locator
        self.currentWeather = currentWeather
        let decoder = JSONDecoder()
        location = defaults.data(forKey: Self.locationKey).flatMap { try? decoder.decode(ShelfWeatherLocation.self, from: $0) }
        cached = defaults.data(forKey: Self.cacheKey).flatMap { try? decoder.decode(CachedWeather.self, from: $0) }
        usesCurrentLocation = defaults.bool(forKey: Self.currentLocationKey)
        locator.authorizationChanged = { [weak self] in
            guard let self, usesCurrentLocation, authorization != self.locator.authorization else { return }
            refreshIfNeeded(force: true)
        }
    }

    func useCurrentLocation() {
        if !usesCurrentLocation {
            cancelRefresh()
            usesCurrentLocation = true
            defaults.set(true, forKey: Self.currentLocationKey)
        }
        refreshCurrentLocation(force: true, allowPrompt: true, now: .now)
    }

    func select(_ location: ShelfWeatherLocation?) {
        guard usesCurrentLocation || self.location != location else { return }
        cancelRefresh()
        if usesCurrentLocation {
            usesCurrentLocation = false
            defaults.removeObject(forKey: Self.currentLocationKey)
            locationState = .permissionRequired
            authorization = nil
            restoreAfterPermission = nil
            deviceCache = nil
        }
        if self.location?.id != location?.id {
            cached = nil
            defaults.removeObject(forKey: Self.cacheKey)
        }
        self.location = location
        defaults.set(location.flatMap { try? JSONEncoder().encode($0) }, forKey: Self.locationKey)
        refreshIfNeeded()
    }

    func display(at now: Date = .now) -> Display {
        guard hasSource else { return .needsLocation }
        let activeCache = usesCurrentLocation ? deviceCache?.snapshot : cityCache
        if let cached = activeCache {
            let readingAge = now.timeIntervalSince(cached.reading.time)
            if (-Self.refreshInterval..<Self.maximumReadingAge).contains(readingAge) {
                let fetchedAge = now.timeIntervalSince(cached.fetchedAt)
                let deviceRefreshPendingOrFailed = usesCurrentLocation && (locationState == .locating || deviceCache?.stale == true)
                return .ready(cached.reading, stale: deviceRefreshPendingOrFailed
                              || fetchedAge < 0 || fetchedAge >= Self.refreshInterval
                              || readingAge >= 2 * Self.refreshInterval)
            }
        }
        if usesCurrentLocation, locationState != .available { return .currentLocation(locationState) }
        return refreshing || lastAttempt == nil ? .loading : .unavailable
    }

    func refreshIfNeeded(force: Bool = false, now: Date = .now) {
        if usesCurrentLocation {
            refreshCurrentLocation(force: force, now: now)
            return
        }
        guard let location, shouldRefresh(cityCache, force: force, now: now) else { return }
        lastAttempt = now
        refreshing = true
        fetchWeather(for: .init(latitude: location.latitude, longitude: location.longitude), locationID: location.id)
    }

    private var cityCache: CachedWeather? {
        guard let location, cached?.locationID == location.id else { return nil }
        return cached
    }

    private func refreshCurrentLocation(force: Bool, allowPrompt: Bool = false, now: Date) {
        let status = locator.authorization
        authorization = status
        if status != .notDetermined {
            let restoreSettings = restoreAfterPermission
            restoreAfterPermission = nil
            restoreSettings?()
        }
        switch status {
        case .notDetermined:
            if allowPrompt {
                restoreAfterPermission = beginPermissionRequest?()
                updateBlockedLocationState(.requestingPermission)
                locator.requestAuthorization()
            } else if locationState != .requestingPermission {
                updateBlockedLocationState(.permissionRequired)
            }
        case .authorizedAlways:
            let freshCache = deviceCache?.stale == true ? nil : deviceCache?.snapshot
            guard shouldRefresh(freshCache, force: force, now: now) else { return }
            lastAttempt = now
            refreshing = true
            locationState = .locating
            locator.requestLocation { [weak self] coordinates in
                guard let self, usesCurrentLocation, locationState == .locating else { return }
                if authorization != locator.authorization {
                    refreshing = false
                    refreshIfNeeded(force: true)
                } else if let coordinates {
                    if deviceCache?.coordinates != coordinates { deviceCache = nil }
                    locationState = .available
                    fetchWeather(for: coordinates, locationID: nil)
                } else {
                    deviceCache?.stale = true
                    locationState = .unavailable
                    refreshing = false
                }
            }
        case .denied, .restricted:
            updateBlockedLocationState(.denied)
        @unknown default:
            updateBlockedLocationState(.unavailable)
        }
    }

    private func updateBlockedLocationState(_ state: LocationState) {
        guard locationState != state else { return }
        cancelRefresh()
        deviceCache = nil
        locationState = state
    }

    private func shouldRefresh(_ cache: CachedWeather?, force: Bool, now: Date) -> Bool {
        guard !refreshing else { return false }
        if force { return true }
        if let lastAttempt, (0..<Self.retryInterval).contains(now.timeIntervalSince(lastAttempt)) { return false }
        if let cache, (0..<Self.refreshInterval).contains(now.timeIntervalSince(cache.fetchedAt)),
           case .ready = display(at: now) { return false }
        return true
    }

    private func cancelRefresh() {
        refreshTask?.cancel()
        refreshTask = nil
        if usesCurrentLocation { locator.cancelLocation() }
        refreshing = false
        lastAttempt = nil
    }

    private func fetchWeather(for coordinates: ShelfWeatherCoordinates, locationID: Int?) {
        refreshTask = Task { [weak self, currentWeather] in
            guard !Task.isCancelled else { return }
            let reading = try? await currentWeather(coordinates)
            guard !Task.isCancelled, let self else { return }
            let now = Date.now
            if let reading, (-Self.refreshInterval..<Self.maximumReadingAge).contains(now.timeIntervalSince(reading.time)) {
                let snapshot = CachedWeather(locationID: locationID, reading: reading, fetchedAt: now)
                if locationID == nil {
                    deviceCache = DeviceWeather(coordinates: coordinates, snapshot: snapshot)
                } else {
                    cached = snapshot
                    defaults.set(try? JSONEncoder().encode(snapshot), forKey: Self.cacheKey)
                }
            } else if locationID == nil {
                deviceCache?.stale = true
            }
            refreshing = false
            refreshTask = nil
        }
    }
}
