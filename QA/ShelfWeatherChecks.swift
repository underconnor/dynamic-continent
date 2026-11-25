import CoreLocation
import Foundation

@MainActor
private final class TestLocator: ShelfWeatherLocating {
    var authorizationChanged: (() -> Void)?
    var status: CLAuthorizationStatus = .notDetermined
    private(set) var authorizationReads = 0
    private(set) var prompts = 0
    private(set) var requests = 0
    private var completion: ((ShelfWeatherCoordinates?) -> Void)?

    var authorization: CLAuthorizationStatus {
        authorizationReads += 1
        return status
    }

    func setAuthorization(_ status: CLAuthorizationStatus) {
        self.status = status
        authorizationChanged?()
    }

    func requestAuthorization() { prompts += 1 }

    func requestLocation(_ completion: @escaping (ShelfWeatherCoordinates?) -> Void) {
        precondition(self.completion == nil)
        requests += 1
        self.completion = completion
    }

    func cancelLocation() { completion = nil }

    func finish(_ coordinates: ShelfWeatherCoordinates?) {
        let complete = completion
        completion = nil
        complete?(coordinates)
    }
}

@MainActor
private final class TestForecast {
    private(set) var requests: [ShelfWeatherCoordinates] = []
    private var pending: CheckedContinuation<ShelfWeatherReading, any Error>?

    func fetch(_ coordinates: ShelfWeatherCoordinates) async throws -> ShelfWeatherReading {
        precondition(pending == nil)
        requests.append(coordinates)
        return try await withCheckedThrowingContinuation { pending = $0 }
    }

    func succeed(_ temperature: Double) {
        let response = pending
        pending = nil
        response?.resume(returning: .init(time: .now, temperature: temperature, code: 0, isDay: true))
    }

    func fail() {
        let response = pending
        pending = nil
        response?.resume(throwing: URLError(.notConnectedToInternet))
    }
}

@main
@MainActor
private enum ShelfWeatherChecks {
    private static let cityKey = "shelfWeatherLocation"
    private static let weatherKey = "shelfWeatherReading"
    private static let currentLocationKey = "shelfWeatherUsesCurrentLocation"

    static func main() async throws {
        try checkFixes()
        try await checkManualAndCurrentSource()
        try await checkUnconfiguredAndRelaunchedSource()
        print("Weather checks passed")
    }

    private static func checkFixes() throws {
        let now = Date.now
        let expected = ShelfWeatherCoordinates(latitude: -12.35, longitude: 45.68)
        try check(ShelfWeatherCoordinates(deviceFix: fix(timestamp: now), now: now) == expected,
                  "Device coordinates are rounded to two decimal places")
        try check(ShelfWeatherCoordinates(deviceFix: fix(accuracy: -1, timestamp: now), now: now) == nil,
                  "Location fixes with invalid accuracy are rejected")
        try check(ShelfWeatherCoordinates(deviceFix: fix(timestamp: now.addingTimeInterval(-180)), now: now) == nil,
                  "Old location fixes are rejected")
        try check(ShelfWeatherCoordinates(deviceFix: fix(latitude: 91, timestamp: now), now: now) == nil,
                  "Invalid coordinates are rejected")
    }

    private static func checkManualAndCurrentSource() async throws {
        struct LegacyCache: Encodable {
            let locationID: Int
            let reading: ShelfWeatherReading
            let fetchedAt: Date
        }

        let (suite, defaults) = makeDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }
        let city = ShelfWeatherLocation(id: 1, name: "Fixture City", latitude: 40.1234, longitude: -63.1234,
                                        admin1: nil, admin2: nil, country: nil, feature_code: "PPL")
        let legacyCache = try JSONEncoder().encode(LegacyCache(
            locationID: city.id, reading: .init(time: .now, temperature: 15, code: 0, isDay: true), fetchedAt: .now
        ))
        defaults.set(try JSONEncoder().encode(city), forKey: cityKey)
        defaults.set(legacyCache, forKey: weatherKey)

        let locator = TestLocator()
        let forecast = TestForecast()
        let store = ShelfWeatherStore(defaults: defaults, locator: locator, currentWeather: forecast.fetch)
        store.refreshIfNeeded()
        try check(store.location == city && temperature(in: store) == 15 && locator.authorizationReads == 0,
                  "The existing city and cache work without accessing Location Services")

        store.refreshIfNeeded(force: true)
        try await waitFor { forecast.requests.count == 1 }
        try check(forecast.requests == [.init(latitude: city.latitude, longitude: city.longitude)],
                  "Manual city forecasts keep the original coordinates")
        forecast.succeed(16)
        try await waitFor { temperature(in: store) == 16 }
        let cityCache = defaults.data(forKey: weatherKey)

        store.useCurrentLocation()
        store.refreshIfNeeded(force: true)
        try check(store.usesCurrentLocation && store.locationState == .requestingPermission
                  && temperature(in: store) == nil && locator.prompts == 1 && locator.requests == 0,
                  "Explicit opt-in prompts once without presenting city weather as local weather")
        locator.setAuthorization(.denied)
        store.refreshIfNeeded(force: true)
        try check(store.locationState == .denied && locator.prompts == 1 && locator.requests == 0,
                  "Denied state does not prompt again or start a location request")

        locator.setAuthorization(.authorizedAlways)
        store.refreshIfNeeded(force: true)
        try check(store.locationState == .locating && locator.requests == 1,
                  "Granting permission starts one location lookup and ignores overlapping refreshes")
        let coordinates = ShelfWeatherCoordinates(latitude: -12.35, longitude: 45.68)
        locator.finish(coordinates)
        try await waitFor { forecast.requests.count == 2 }
        try check(forecast.requests.last == coordinates, "Local forecast uses the current device coordinates")
        forecast.succeed(21)
        try await waitFor { temperature(in: store) == 21 }
        let savedKeys = Set(defaults.persistentDomain(forName: suite)?.keys.map { $0 } ?? [])
        try check(store.location == city && defaults.data(forKey: weatherKey) == cityCache
                  && savedKeys == [cityKey, weatherKey, currentLocationKey] && defaults.bool(forKey: currentLocationKey),
                  "Current coordinates and forecast are not persisted and the city is retained")

        store.refreshIfNeeded()
        try check(locator.requests == 1, "Foreground and ordinary refresh reuse a fresh forecast")
        store.refreshIfNeeded(force: true)
        try check(locator.requests == 2 && temperature(in: store) == 21 && isStale(store),
                  "Explicit refresh obtains a new fix while displaying the previous reading")
        locator.finish(nil)
        try check(store.locationState == .unavailable && temperature(in: store) == 21 && isStale(store),
                  "An unavailable fix keeps the previous reading with a stale label")
        store.refreshIfNeeded()
        try check(locator.requests == 2, "Location failures are throttled during automatic refresh")
        store.useCurrentLocation()
        try check(locator.requests == 3, "Explicit retry bypasses the automatic retry delay")
        locator.finish(coordinates)
        try await waitFor { forecast.requests.count == 3 }
        try check(temperature(in: store) == 21 && isStale(store),
                  "A new forecast for the same cell keeps the previous reading while in flight")
        forecast.fail()
        try await waitFor { !store.refreshing }
        try check(temperature(in: store) == 21 && isStale(store),
                  "A forecast failure for the same cell keeps the previous reading marked stale")

        let differentCell = ShelfWeatherCoordinates(latitude: -12.34, longitude: 45.68)
        store.refreshIfNeeded(now: .now.addingTimeInterval(121))
        try check(locator.requests == 4, "A failed request retries after the short delay")
        locator.finish(differentCell)
        try await waitFor { forecast.requests.count == 4 }
        try check(temperature(in: store) == nil, "A different cell immediately hides the previous reading")
        forecast.fail()
        try await waitFor { !store.refreshing }
        if case .unavailable = store.display() {} else { throw CheckFailure("Forecast errors without a matching reading display as weather unavailable") }

        store.refreshIfNeeded(force: true)
        locator.finish(differentCell)
        try await waitFor { forecast.requests.count == 5 }
        forecast.succeed(22)
        try await waitFor { temperature(in: store) == 22 }
        try check(!isStale(store), "A successful forecast for the new cell clears the stale state")
        store.refreshIfNeeded(force: true)
        locator.finish(differentCell)
        try await waitFor { forecast.requests.count == 6 }
        locator.setAuthorization(.restricted)
        forecast.succeed(23)
        await Task.yield()
        try check(store.locationState == .denied && temperature(in: store) == nil,
                  "Revocation cancels the forecast and discards any late reading")

        store.select(city)
        try check(!store.usesCurrentLocation && temperature(in: store) == 16 && !defaults.bool(forKey: currentLocationKey),
                  "Switching to the saved city immediately restores the original weather cache")
    }

    private static func checkUnconfiguredAndRelaunchedSource() async throws {
        let (suite, defaults) = makeDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }
        let locator = TestLocator()
        let forecast = TestForecast()
        let store = ShelfWeatherStore(defaults: defaults, locator: locator, currentWeather: forecast.fetch)
        store.refreshIfNeeded(force: true)
        try check(!store.hasSource && locator.authorizationReads == 0 && locator.prompts == 0,
                  "An unconfigured widget does not access Location Services")
        store.useCurrentLocation()
        try check(store.hasSource && store.location == nil && locator.prompts == 1,
                  "Current location is selectable without a saved city")

        let relaunchedLocator = TestLocator()
        let relaunched = ShelfWeatherStore(defaults: defaults, locator: relaunchedLocator, currentWeather: forecast.fetch)
        relaunched.refreshIfNeeded(force: true)
        try check(relaunched.hasSource && relaunched.locationState == .permissionRequired && relaunchedLocator.prompts == 0,
                  "Relaunch restores the opt-in and waits for an explicit action to request permission")

        store.select(nil)
        locator.setAuthorization(.authorizedAlways)
        try check(!store.hasSource && locator.requests == 0,
                  "A late permission grant after opting out does not request a location")
        relaunched.select(nil)
    }

    private static func temperature(in store: ShelfWeatherStore) -> Double? {
        if case .ready(let reading, _) = store.display() { return reading.temperature }
        return nil
    }

    private static func isStale(_ store: ShelfWeatherStore) -> Bool {
        if case .ready(_, stale: true) = store.display() { return true }
        return false
    }

    private static func fix(latitude: Double = -12.3456, accuracy: CLLocationAccuracy = 25, timestamp: Date) -> CLLocation {
        CLLocation(coordinate: .init(latitude: latitude, longitude: 45.6789), altitude: 0,
                   horizontalAccuracy: accuracy, verticalAccuracy: 0, timestamp: timestamp)
    }

    private static func makeDefaults() -> (String, UserDefaults) {
        let suite = "DynamicContinent.WeatherChecks.\(UUID().uuidString)"
        return (suite, UserDefaults(suiteName: suite)!)
    }

    private static func waitFor(_ condition: () -> Bool) async throws {
        let deadline = ContinuousClock.now + .seconds(2)
        while !condition() {
            try check(ContinuousClock.now < deadline, "Timed out waiting for the forecast fixture")
            try await Task.sleep(for: .milliseconds(5))
        }
    }

    private static func check(_ condition: @autoclosure () -> Bool, _ message: String) throws {
        if !condition() { throw CheckFailure(message) }
    }
}

private struct CheckFailure: LocalizedError {
    let errorDescription: String?

    init(_ message: String) { errorDescription = message }
}
