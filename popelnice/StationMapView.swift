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

/// Map of all waste stations. Wraps `MKMapView` to add and remove markers as the
/// map moves, because showing thousands of them at once freezes the app.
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
        return map
    }

    func updateUIView(_ map: MKMapView, context: Context) {
        let coordinator = context.coordinator
        coordinator.parent = self
        coordinator.reloadStationsIfNeeded()
        coordinator.applyFocus(on: map)
        coordinator.syncAnnotations(on: map)
    }

    final class Coordinator: NSObject, MKMapViewDelegate {
        static let markerId = "station"
        /// A cluster whose members are all within this distance can't be split by
        /// zooming in, so its stations are offered as a list instead.
        private static let sameSpotMeters: CLLocationDistance = 10

        var parent: StationMapView
        private var annotations: [String: StationAnnotation] = [:]
        private var watchedAnnotations: [StationAnnotation] = []
        private var watchedIds: Set<String>?
        private var stationCount = 0
        private var appliedFocus: MapFocus?

        /// Stations that aren't watched, in the order the clusterer knows them.
        private var stations: [StationSummary] = []
        private var points: [MKMapPoint] = []
        private var clusterer = StationClusterer(points: [])
        /// What the current markers were made for; `nil` when they are out of date.
        private var shown: (radius: Double, area: MKMapRect)?

        init(parent: StationMapView) {
            self.parent = parent
        }

        /// Prepares the markers again when the catalog or the watched places change.
        func reloadStationsIfNeeded() {
            let newWatchedIds = Set(parent.watched.map(\.id))
            guard stationCount != parent.stations.count || watchedIds != newWatchedIds else { return }

            var watchedStations: [String: StationSummary] = [:]
            stations = []
            for station in parent.stations {
                let id = station.watchedLocation.id
                if newWatchedIds.contains(id) {
                    watchedStations[id] = station
                } else {
                    stations.append(station)
                }
            }
            // The station is missing while the catalog is loading, and for a map
            // point saved by an older version.
            watchedAnnotations = parent.watched.map {
                StationAnnotation(location: $0, stations: watchedStations[$0.id].map { [$0] } ?? [], isWatched: true)
            }
            points = stations.map { MKMapPoint($0.coordinate) }
            clusterer = StationClusterer(points: points)

            stationCount = parent.stations.count
            watchedIds = newWatchedIds
            shown = nil
        }

        /// Shows the markers in and just around the visible area. Does nothing
        /// until the map moves out of that area or zooms enough to regroup them.
        func syncAnnotations(on map: MKMapView) {
            let visible = map.visibleMapRect
            guard map.bounds.width > 0, visible.width > 0 else { return }
            let radius = StationClusterer.radius(mapPointsPerScreenPoint: visible.width / map.bounds.width)
            if let shown, shown.radius == radius, shown.area.contains(visible) { return }

            let area = visible.insetBy(dx: -visible.width / 4, dy: -visible.height / 4)
            var wanted: [String: StationAnnotation] = [:]
            for group in clusterer.clusters(radius: radius) where area.contains(points[group[0]]) {
                let annotation = StationAnnotation(
                    location: stations[group[0]].watchedLocation, stations: group.map { stations[$0] }, isWatched: false
                )
                wanted[annotation.location.id] = annotation
            }
            for annotation in watchedAnnotations { wanted[annotation.location.id] = annotation }

            let outdated = annotations.filter { id, old in !old.looksSame(as: wanted[id]) }
            outdated.keys.forEach { annotations[$0] = nil }
            let added = wanted.filter { annotations[$0.key] == nil }
            annotations.merge(added) { _, new in new }
            shown = (radius, area)
            map.removeAnnotations(Array(outdated.values))
            map.addAnnotations(Array(added.values))
        }

        func applyFocus(on map: MKMapView) {
            guard appliedFocus != parent.focus else { return }
            let isFirst = appliedFocus == nil
            appliedFocus = parent.focus
            let span = MKCoordinateSpan(latitudeDelta: parent.focus.spanDegrees, longitudeDelta: parent.focus.spanDegrees)
            map.setRegion(MKCoordinateRegion(center: parent.focus.coordinate, span: span), animated: !isFirst)
        }

        // MARK: MKMapViewDelegate

        func mapViewDidChangeVisibleRegion(_ mapView: MKMapView) {
            syncAnnotations(on: mapView)
        }

        func mapView(_ mapView: MKMapView, viewFor annotation: MKAnnotation) -> MKAnnotationView? {
            guard let annotation = annotation as? StationAnnotation else { return nil }
            let view = mapView.dequeueReusableAnnotationView(withIdentifier: Self.markerId, for: annotation)
            guard let marker = view as? MKMarkerAnnotationView else { return view }
            marker.canShowCallout = false
            marker.markerTintColor = annotation.tint
            marker.glyphText = annotation.isCluster ? "\(annotation.stations.count)" : nil
            marker.glyphImage = annotation.isCluster ? nil : UIImage(systemName: annotation.symbolName)
            // Overlaps are already grouped, so the map must not hide any marker.
            marker.displayPriority = .required
            marker.zPriority = annotation.isWatched ? .max : .defaultUnselected
            return marker
        }

        func mapView(_ mapView: MKMapView, didSelect annotation: MKAnnotation) {
            defer { mapView.deselectAnnotation(annotation, animated: false) }
            guard let annotation = annotation as? StationAnnotation, !annotation.stations.isEmpty else { return }
            let center = CLLocation(latitude: annotation.coordinate.latitude, longitude: annotation.coordinate.longitude)
            let isSameSpot = annotation.stations.allSatisfy { $0.coordinate.distance(to: center) <= Self.sameSpotMeters }
            if isSameSpot {
                parent.onSelect(annotation.stations)
            } else {
                let area = annotation.stations.reduce(MKMapRect.null) {
                    $0.union(MKMapRect(origin: MKMapPoint($1.coordinate), size: MKMapSize(width: 0, height: 0)))
                }
                let padding = UIEdgeInsets(top: 60, left: 40, bottom: 40, right: 40)
                mapView.setVisibleMapRect(area, edgePadding: padding, animated: true)
            }
        }
    }
}

private extension CLLocationCoordinate2D {
    func distance(to location: CLLocation) -> CLLocationDistance {
        location.distance(from: CLLocation(latitude: latitude, longitude: longitude))
    }
}

/// A marker for one place, or for several stations too close together to tell apart.
private final class StationAnnotation: NSObject, MKAnnotation {
    let location: WatchedLocation
    /// The stations it stands for; empty for a watched place missing from the catalog.
    let stations: [StationSummary]
    let isWatched: Bool
    var coordinate: CLLocationCoordinate2D { location.coordinate }
    var isCluster: Bool { stations.count > 1 }
    var title: String? {
        isCluster ? "\(location.displayName) +\(stations.count - 1)" : location.displayName
    }

    init(location: WatchedLocation, stations: [StationSummary], isWatched: Bool) {
        self.location = location
        self.stations = stations
        self.isWatched = isWatched
    }

    func looksSame(as other: StationAnnotation?) -> Bool {
        guard let other else { return false }
        return isWatched == other.isWatched && stations == other.stations
    }

    var tint: UIColor {
        if isWatched { return .systemBlue }
        if isCluster { return .systemTeal }
        return stations.first?.hasSensor == true ? .systemGreen : .systemGray
    }

    var symbolName: String {
        if isWatched { return "star.fill" }
        return stations.first?.isResidentsOnly == true ? "house.fill" : "trash.fill"
    }
}
