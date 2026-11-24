import AppKit
import MapKit
import SwiftUI

enum ShelfMapExperiment {
    static let preferenceKey = "shelfMapEnabled"

    static func isEnabled(in defaults: UserDefaults = .standard) -> Bool {
        defaults.bool(forKey: preferenceKey)
    }
}

struct ShelfMap: View {
    private static let startingLocation = CLLocation(latitude: 37.5665, longitude: 126.9780)
    private static let nearbySearchDistance = 50_000.0
    private static let startingRegion = MKCoordinateRegion(
        center: startingLocation.coordinate,
        latitudinalMeters: 16_000,
        longitudinalMeters: 16_000
    )

    @State private var query = ""
    @State private var activeSearch: MKLocalSearch?
    @State private var results: [MKMapItem] = []
    @State private var searchMessage: String?
    @State private var mapUnavailable = false
    @State private var place: MKMapItem?
    @State private var visibleRegion = Self.startingRegion
    @State private var searchOrigin = Self.startingLocation
    @State private var cameraRevision = 0
    @FocusState private var searchFocused: Bool

    private var trimmedQuery: String { query.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        VStack(spacing: 8) {
            searchBar
            if !results.isEmpty {
                searchResults
            }
            if let searchMessage {
                Text(searchMessage)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            map
            mapActions
        }
        .padding(.horizontal, 6)
        .padding(.top, 5)
        .onDisappear(perform: clearSearch)
    }

    private var searchBar: some View {
        HStack(spacing: 8) {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass")
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)
                TextField(DCText("장소 또는 주소 검색"), text: Binding(get: { query }, set: setQuery))
                    .textFieldStyle(.plain)
                    .accessibilityLabel(DCText("장소 또는 주소 검색"))
                    .focused($searchFocused)
                    .onSubmit(search)
                if activeSearch != nil {
                    ProgressView()
                        .controlSize(.small)
                        .accessibilityLabel(DCText("장소 검색 중"))
                }
                if !query.isEmpty {
                    Button {
                        setQuery("")
                        searchFocused = true
                    } label: {
                        Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(DCText("검색어 지우기"))
                }
            }
            .padding(.horizontal, 10)
            .frame(height: 29)
            .background(.primary.opacity(0.08), in: .rect(cornerRadius: 8))
            Button(DCText("검색"), action: search)
                .disabled(trimmedQuery.isEmpty || activeSearch != nil)
        }
    }

    private var searchResults: some View {
        ScrollView {
            LazyVStack(spacing: 0) {
                ForEach(results.indices, id: \.self) { index in
                    let item = results[index]
                    let title = item.name ?? DCText("이름 없는 장소")
                    Button {
                        place = item
                        results = []
                        searchFocused = false
                        cameraRevision += 1
                    } label: {
                        HStack(spacing: 9) {
                            Image(systemName: "mappin.circle")
                                .foregroundStyle(Color.accentColor)
                                .accessibilityHidden(true)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(title).font(.callout.weight(.medium)).lineLimit(1)
                                resultDetails(for: item, title: title)
                            }
                            Spacer(minLength: 0)
                            Image(systemName: "chevron.right")
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(.tertiary)
                                .accessibilityHidden(true)
                        }
                        .padding(.horizontal, 10)
                        .frame(height: 36)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .frame(height: CGFloat(min(3, results.count) * 36))
        .background(.primary.opacity(0.055), in: .rect(cornerRadius: 8))
        .accessibilityLabel(DCText("장소 검색 결과"))
    }

    @ViewBuilder
    private func resultDetails(for item: MKMapItem, title: String) -> some View {
        let distance = item.location.distance(from: searchOrigin)
        let isDistant = distance >= 100_000
        let area = item.addressRepresentations
        let address = item.address?.shortAddress ?? item.address?.fullAddress
        let location = [area?.cityWithContext(.full), area?.regionName]
        let descriptions = isDistant ? location + [address] : [address] + location
        HStack(spacing: 8) {
            if let description = descriptions.compactMap({ $0 }).first(where: { !$0.isEmpty && $0 != title }) {
                Text(description).lineLimit(1)
            }
            if isDistant {
                let length = Measurement(value: distance / 1_000, unit: UnitLength.kilometers)
                    .formatted(.measurement(width: .abbreviated, usage: .asProvided,
                                            numberFormatStyle: .number.precision(.fractionLength(0)))
                        .locale(DCLanguage.current.locale))
                Text(DCText("지도 중심에서 %@", length)).fixedSize()
            }
        }
        .font(.caption)
        .foregroundStyle(.secondary)
    }

    private var map: some View {
        NativeShelfMap(
            startingRegion: Self.startingRegion,
            cameraRevision: cameraRevision,
            place: place,
            onRegionChange: { visibleRegion = $0 },
            onLoadFailure: { mapUnavailable = $0 }
        )
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .clipShape(.rect(cornerRadius: 11))
        .overlay(alignment: .top) {
            if mapUnavailable {
                Text(DCText("지도 데이터를 불러올 수 없습니다."))
                    .font(.caption)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(.regularMaterial, in: .capsule)
                    .padding(.top, 8)
                    .allowsHitTesting(false)
            }
        }
    }

    private var mapActions: some View {
        HStack(spacing: 8) {
            if let place {
                Label(place.name ?? DCText("이름 없는 장소"), systemImage: "mappin")
                    .font(.callout.weight(.medium))
                    .lineLimit(1)
            }
            Spacer(minLength: 0)
            Button {
                setQuery("")
                place = nil
                cameraRevision += 1
            } label: {
                Image(systemName: "arrow.counterclockwise")
            }
            .help(DCText("처음 지도 보기로 돌아가기"))
            .accessibilityLabel(DCText("처음 지도 보기로 돌아가기"))
            Button(action: openInMaps) {
                Label(DCText("지도 앱에서 열기"), systemImage: "arrow.up.right.square")
            }
            .fixedSize()
        }
    }

    private func search() {
        let query = trimmedQuery
        guard !query.isEmpty, activeSearch == nil else { return }
        results = []
        searchMessage = nil
        let region = visibleRegion
        let origin = CLLocation(latitude: region.center.latitude, longitude: region.center.longitude)
        searchOrigin = origin
        let request = MKLocalSearch.Request(naturalLanguageQuery: query, region: region)
        let operation = MKLocalSearch(request: request)
        activeSearch = operation
        Task { @MainActor in
            let matches: [MKMapItem]
            do {
                matches = try await operation.start().mapItems
            } catch let error as MKError where error.code == .placemarkNotFound {
                matches = []
            } catch {
                guard activeSearch === operation else { return }
                activeSearch = nil
                searchMessage = DCText("장소를 검색할 수 없습니다. 다시 시도해 주세요.")
                return
            }
            guard activeSearch === operation else { return }
            if let romanized = Self.regionalQuery(for: query, matches: matches, origin: origin) {
                let lookup = MKLocalSearch.Request(naturalLanguageQuery: romanized, region: region)
                lookup.regionPriority = .required
                let regionalSearch = MKLocalSearch(request: lookup)
                activeSearch = regionalSearch
                let nearby = (try? await regionalSearch.start().mapItems) ?? []
                guard activeSearch === regionalSearch else { return }
                let key = Self.romanizedNameKey(romanized)
                results = nearby.filter {
                    $0.location.distance(from: origin) < Self.nearbySearchDistance
                        && Self.romanizedNameKey($0.name ?? "").contains(key)
                } + matches
            } else {
                results = matches
            }
            activeSearch = nil
            if results.isEmpty { searchMessage = DCText("검색 결과가 없습니다.") }
        }
    }

    private static func regionalQuery(for query: String, matches: [MKMapItem], origin: CLLocation) -> String? {
        // An unqualified Hangul name occasionally resolves to a distant namesake.
        let syllables = query.precomposedStringWithCanonicalMapping.unicodeScalars
        guard (2...12).contains(syllables.count),
              syllables.allSatisfy({ (0xAC00...0xD7A3).contains($0.value) }),
              !matches.contains(where: { $0.location.distance(from: origin) < nearbySearchDistance }) else { return nil }
        return query.applyingTransform(.toLatin, reverse: false)
    }

    private static func romanizedNameKey(_ name: String) -> String {
        // Apple place names and Foundation can romanize Korean ㄱ as k or g.
        let latin = name.applyingTransform(.toLatin, reverse: false) ?? name
        return latin.lowercased().filter(\.isLetter).replacingOccurrences(of: "k", with: "g")
    }

    private func clearSearch() {
        let operation = activeSearch
        activeSearch = nil
        operation?.cancel()
        results = []
        searchMessage = nil
    }

    private func setQuery(_ newValue: String) {
        query = newValue
        clearSearch()
    }

    private func openInMaps() {
        let center = visibleRegion.center
        let item = place ?? MKMapItem(
            location: CLLocation(latitude: center.latitude, longitude: center.longitude),
            address: nil
        )
        item.openInMaps(launchOptions: nil) { success in
            if !success {
                Task { @MainActor in searchMessage = DCText("지도 앱을 열 수 없습니다.") }
            }
        }
    }
}

private struct NativeShelfMap: NSViewRepresentable {
    let startingRegion: MKCoordinateRegion
    let cameraRevision: Int
    let place: MKMapItem?
    let onRegionChange: (MKCoordinateRegion) -> Void
    let onLoadFailure: (Bool) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> MKMapView {
        let map = MKMapView()
        map.delegate = context.coordinator
        map.isPitchEnabled = false
        map.isRotateEnabled = false
        map.showsZoomControls = true
        map.showsUserLocation = false
        map.setAccessibilityLabel(DCText("대화형 지도"))
        map.register(MKMarkerAnnotationView.self, forAnnotationViewWithReuseIdentifier: MKMapViewDefaultAnnotationViewReuseIdentifier)
        return map
    }

    func updateNSView(_ map: MKMapView, context: Context) {
        let coordinator = context.coordinator
        coordinator.view = self
        guard coordinator.cameraRevision != cameraRevision else { return }
        coordinator.cameraRevision = cameraRevision
        if let marker = coordinator.marker { map.removeAnnotation(marker) }
        coordinator.marker = nil
        if let place {
            let pin = MKPointAnnotation()
            pin.coordinate = place.location.coordinate
            pin.title = place.name
            coordinator.marker = pin
            map.addAnnotation(pin)
            map.setRegion(MKCoordinateRegion(center: pin.coordinate, latitudinalMeters: 1_200, longitudinalMeters: 1_200),
                          animated: !context.environment.accessibilityReduceMotion)
        } else {
            map.setRegion(startingRegion, animated: cameraRevision > 0 && !context.environment.accessibilityReduceMotion)
        }
    }

    static func dismantleNSView(_ map: MKMapView, coordinator: Coordinator) {
        map.delegate = nil
        coordinator.pendingFailure?.cancel()
    }

    @MainActor
    final class Coordinator: NSObject, MKMapViewDelegate {
        var view: NativeShelfMap
        var cameraRevision: Int?
        var marker: MKPointAnnotation?
        var pendingFailure: Task<Void, Never>?

        init(_ view: NativeShelfMap) { self.view = view }

        func mapView(_ mapView: MKMapView, regionDidChangeAnimated animated: Bool) {
            Task { @MainActor [weak self, weak mapView] in
                if let mapView { self?.view.onRegionChange(mapView.region) }
            }
        }

        func mapView(_ mapView: MKMapView, didFailLoadingMapWithError error: Error) {
            reportFailureAfterDelay()
        }

        func mapViewDidFinishRenderingMap(_ mapView: MKMapView, fullyRendered: Bool) {
            pendingFailure?.cancel()
            if fullyRendered {
                Task { @MainActor [weak self] in self?.view.onLoadFailure(false) }
            } else {
                reportFailureAfterDelay()
            }
        }

        private func reportFailureAfterDelay() {
            // MapKit can also report interrupted tile loads as the camera moves.
            pendingFailure?.cancel()
            pendingFailure = Task { @MainActor [weak self] in
                try? await Task.sleep(for: .milliseconds(800))
                guard !Task.isCancelled else { return }
                self?.view.onLoadFailure(true)
            }
        }
    }
}
