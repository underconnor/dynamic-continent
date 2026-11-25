import CoreLocation
import Foundation

struct ShelfWeatherCoordinates: Equatable, Sendable {
    let latitude: Double
    let longitude: Double

    init(latitude: Double, longitude: Double) {
        self.latitude = latitude
        self.longitude = longitude
    }

    init?(deviceFix: CLLocation, now: Date = .now) {
        guard CLLocationCoordinate2DIsValid(deviceFix.coordinate), deviceFix.horizontalAccuracy >= 0,
              (-30...120).contains(now.timeIntervalSince(deviceFix.timestamp)) else { return nil }
        // Weather forecasts do not need the precision of the original location fix.
        latitude = (deviceFix.coordinate.latitude * 100).rounded() / 100
        longitude = (deviceFix.coordinate.longitude * 100).rounded() / 100
    }
}

@MainActor
protocol ShelfWeatherLocating: AnyObject {
    var authorization: CLAuthorizationStatus { get }
    var authorizationChanged: (() -> Void)? { get set }

    func requestAuthorization()
    func requestLocation(_ completion: @escaping (ShelfWeatherCoordinates?) -> Void)
    func cancelLocation()
}

@MainActor
final class ShelfWeatherDeviceLocation: NSObject, ShelfWeatherLocating, @preconcurrency CLLocationManagerDelegate {
    var authorizationChanged: (() -> Void)?
    private var authorizationManager: CLLocationManager?
    private var request: (manager: CLLocationManager, complete: (ShelfWeatherCoordinates?) -> Void)?

    var authorization: CLAuthorizationStatus { managerForAuthorization().authorizationStatus }

    func requestAuthorization() { managerForAuthorization().requestWhenInUseAuthorization() }

    func requestLocation(_ completion: @escaping (ShelfWeatherCoordinates?) -> Void) {
        cancelLocation()
        // A separate manager per request keeps callbacks from cancelled requests out of later requests.
        let manager = CLLocationManager()
        request = (manager, completion)
        manager.desiredAccuracy = kCLLocationAccuracyKilometer
        manager.delegate = self
        manager.requestLocation()
    }

    func cancelLocation() {
        guard let request else { return }
        self.request = nil
        request.manager.delegate = nil
        request.manager.stopUpdatingLocation()
    }

    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        if manager === authorizationManager { authorizationChanged?() }
    }

    func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard let request, manager === request.manager else { return }
        let coordinates = locations.reversed().lazy.compactMap { ShelfWeatherCoordinates(deviceFix: $0) }.first
        cancelLocation()
        request.complete(coordinates)
    }

    func locationManager(_ manager: CLLocationManager, didFailWithError error: any Error) {
        guard let request, manager === request.manager else { return }
        cancelLocation()
        request.complete(nil)
    }

    private func managerForAuthorization() -> CLLocationManager {
        if let authorizationManager { return authorizationManager }
        let manager = CLLocationManager()
        authorizationManager = manager
        manager.delegate = self
        return manager
    }
}
