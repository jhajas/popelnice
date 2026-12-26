import SwiftUI
import MapKit

/// A request to move the map. Each request has its own identity, so asking for
/// the same place twice moves the map again.
struct MapFocus: Equatable {
    let id = UUID()
    let coordinate: CLLocationCoordinate2D
    let spanDegrees: Double

    static func == (lhs: MapFocus, rhs: MapFocus) -> Bool { lhs.id == rhs.id }
}

/// Map of all waste stations. Wraps `MKMapView` because SwiftUI's `Map` has no
/// clustering, which thousands of markers need.
struct StationMapView: UIViewRepresentable {
    let stations: [StationSummary]
    let watched: [WatchedLocation]
    let focus: MapFocus
    /// Called with the tapped station, or with several that share one spot.
    let onSelect: ([StationSummary]) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(parent: self) }

    func makeUIView(context: Context) -> MKMapView {
        let map = MKMapView()
        map.delegate = context.coordinator
        map.showsUserLocation = true
        map.showsCompass = true
        map.pointOfInterestFilter = .excludingAll
        map.register(MKMarkerAnnotationView.self, forAnnotationViewWithReuseIdentifier: Coordinator.markerId)
        map.register(MKMarkerAnnotationView.self, forAnnotationViewWithReuseIdentifier: MKMapViewDefaultClusterAnnotationViewReuseIdentifier)
        return map
    }

    func updateUIView(_ map: MKMapView, context: Context) {
        let coordinator = context.coordinator
        coordinator.parent = self
        coordinator.syncAnnotations(on: map)
        coordinator.applyFocus(on: map)
    }

    final class Coordinator: NSObject, MKMapViewDelegate {
        static let markerId = "station"
        /// A cluster whose members are all within this distance can't be split by
        /// zooming in, so its stations are offered as a list instead.
        private static let sameSpotMeters: CLLocationDistance = 10

        var parent: StationMapView
        private var annotations: [String: StationAnnotation] = [:]
        private var watchedIds: Set<String> = []
        private var stationCount = 0
        private var appliedFocus: MapFocus?

        init(parent: StationMapView) {
            self.parent = parent
        }

        /// Adds, removes or re-creates only the markers that changed.
        func syncAnnotations(on map: MKMapView) {
            let newWatchedIds = Set(parent.watched.map(\.id))
            guard stationCount != parent.stations.count || watchedIds != newWatchedIds else { return }

            var wanted: [String: StationAnnotation] = [:]
            for station in parent.stations {
                let location = station.watchedLocation
                wanted[location.id] = StationAnnotation(location: location, station: station, isWatched: newWatchedIds.contains(location.id))
            }
            // Watched places missing from the catalog (still loading, or a map
            // point saved by an older version).
            for location in parent.watched where wanted[location.id] == nil {
                wanted[location.id] = StationAnnotation(location: location, station: nil, isWatched: true)
            }

            let outdated = annotations.filter { id, old in !old.looksSame(as: wanted[id]) }
            outdated.keys.forEach { annotations[$0] = nil }
            let added = wanted.filter { annotations[$0.key] == nil }
            annotations.merge(added) { _, new in new }
            map.removeAnnotations(Array(outdated.values))
            map.addAnnotations(Array(added.values))

            stationCount = parent.stations.count
            watchedIds = newWatchedIds
        }

        func applyFocus(on map: MKMapView) {
            guard appliedFocus != parent.focus else { return }
            let isFirst = appliedFocus == nil
            appliedFocus = parent.focus
            let span = MKCoordinateSpan(latitudeDelta: parent.focus.spanDegrees, longitudeDelta: parent.focus.spanDegrees)
            map.setRegion(MKCoordinateRegion(center: parent.focus.coordinate, span: span), animated: !isFirst)
        }

        // MARK: MKMapViewDelegate

        func mapView(_ mapView: MKMapView, viewFor annotation: MKAnnotation) -> MKAnnotationView? {
            if let cluster = annotation as? MKClusterAnnotation {
                let view = mapView.dequeueReusableAnnotationView(
                    withIdentifier: MKMapViewDefaultClusterAnnotationViewReuseIdentifier, for: cluster
                )
                (view as? MKMarkerAnnotationView)?.markerTintColor = .systemTeal
                view.canShowCallout = false
                return view
            }
            guard let annotation = annotation as? StationAnnotation else { return nil }
            let view = mapView.dequeueReusableAnnotationView(withIdentifier: Self.markerId, for: annotation)
            guard let marker = view as? MKMarkerAnnotationView else { return view }
            marker.canShowCallout = false
            marker.markerTintColor = annotation.tint
            marker.glyphImage = UIImage(systemName: annotation.symbolName)
            // Watched stations always stay visible instead of joining a cluster.
            marker.clusteringIdentifier = annotation.isWatched ? nil : "stations"
            marker.displayPriority = annotation.isWatched ? .required : .defaultHigh
            return marker
        }

        func mapView(_ mapView: MKMapView, didSelect annotation: MKAnnotation) {
            defer { mapView.deselectAnnotation(annotation, animated: false) }
            if let single = annotation as? StationAnnotation {
                if let station = single.station { parent.onSelect([station]) }
                return
            }
            guard let cluster = annotation as? MKClusterAnnotation else { return }
            let members = cluster.memberAnnotations.compactMap { $0 as? StationAnnotation }
            let center = CLLocation(latitude: cluster.coordinate.latitude, longitude: cluster.coordinate.longitude)
            let isSameSpot = members.allSatisfy { $0.location.coordinate.distance(to: center) <= Self.sameSpotMeters }
            if isSameSpot {
                parent.onSelect(members.compactMap(\.station))
            } else {
                mapView.showAnnotations(members, animated: true)
            }
        }
    }
}

private extension CLLocationCoordinate2D {
    func distance(to location: CLLocation) -> CLLocationDistance {
        location.distance(from: CLLocation(latitude: latitude, longitude: longitude))
    }
}

private final class StationAnnotation: NSObject, MKAnnotation {
    let location: WatchedLocation
    let station: StationSummary?
    let isWatched: Bool
    var coordinate: CLLocationCoordinate2D { location.coordinate }
    var title: String? { location.displayName }

    init(location: WatchedLocation, station: StationSummary?, isWatched: Bool) {
        self.location = location
        self.station = station
        self.isWatched = isWatched
    }

    func looksSame(as other: StationAnnotation?) -> Bool {
        guard let other else { return false }
        return isWatched == other.isWatched && (station == nil) == (other.station == nil)
    }

    var tint: UIColor {
        if isWatched { return .systemBlue }
        return station?.hasSensor == true ? .systemGreen : .systemGray
    }

    var symbolName: String {
        if isWatched { return "star.fill" }
        return station?.isResidentsOnly == true ? "house.fill" : "trash.fill"
    }
}
