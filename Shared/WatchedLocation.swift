import Foundation
import CoreLocation

/// A place whose containers the user follows. Normally one of the city's waste
/// stations; `stationId` is `nil` only for a free map point saved by app
/// versions that didn't know about stations yet.
struct WatchedLocation: Codable, Identifiable, Equatable {
    let stationId: Int?
    let name: String
    let latitude: Double
    let longitude: Double

    /// Search radius around `coordinate`. For a station the response is then
    /// narrowed to that station's ID (see `GolemioStationsResponse.limited(to:)`).
    static let searchRadiusMeters = 50

    init(stationId: Int?, name: String, coordinate: CLLocationCoordinate2D) {
        self.stationId = stationId
        self.name = name
        self.latitude = coordinate.latitude
        self.longitude = coordinate.longitude
    }

    var id: String {
        stationId.map { "station:\($0)" } ?? "point:\(latitude),\(longitude)"
    }

    var coordinate: CLLocationCoordinate2D {
        CLLocationCoordinate2D(latitude: latitude, longitude: longitude)
    }

    var displayName: String {
        name.isEmpty ? String(localized: "Saved location") : name
    }
}

extension GolemioStationsResponse {
    /// Keeps only the watched station. Almost half of Prague's stations have
    /// another one within 50 m, whose bins must not be mixed in.
    func limited(to location: WatchedLocation) -> GolemioStationsResponse {
        guard let stationId = location.stationId else { return self }
        return GolemioStationsResponse(features: features.filter { $0.properties.id == stationId })
    }
}

// MARK: - Watched locations and selection

/// The watched locations plus which one is on screen. A value type, so all the
/// rules (no duplicates, always a valid selection) are testable in isolation.
struct WatchedLocations: Codable, Equatable {
    private(set) var all: [WatchedLocation] = []
    private(set) var selectedId: String?

    init(all: [WatchedLocation] = [], selectedId: String? = nil) {
        for location in all where !self.all.contains(where: { $0.id == location.id }) {
            self.all.append(location)
        }
        self.selectedId = selectedId
    }

    /// The location viewed last; the first one if that is unknown or was removed.
    var selected: WatchedLocation? {
        all.first { $0.id == selectedId } ?? all.first
    }

    func contains(id: String) -> Bool {
        all.contains { $0.id == id }
    }

    mutating func select(id: String) {
        guard contains(id: id) else { return }
        selectedId = id
    }

    /// Adds a location (if new) without changing what is on screen, except that
    /// the very first one becomes the selection.
    mutating func add(_ location: WatchedLocation) {
        guard !contains(id: location.id) else { return }
        all.append(location)
        if all.count == 1 { selectedId = location.id }
    }

    /// Replaces a location in place, e.g. an old map point by the stations around
    /// it. If it was on screen, the first replacement is selected.
    mutating func replace(id: String, with replacements: [WatchedLocation]) {
        guard !replacements.isEmpty, let index = all.firstIndex(where: { $0.id == id }) else { return }
        let selection = selected?.id == id ? replacements[0].id : selectedId
        var updated = all
        updated.replaceSubrange(index...index, with: replacements)
        self = WatchedLocations(all: updated, selectedId: selection)
    }

    /// Removes a location. If it was on screen, the first remaining one is selected.
    mutating func remove(id: String) {
        let wasSelected = selected?.id == id
        all.removeAll { $0.id == id }
        if wasSelected { selectedId = all.first?.id }
    }
}

// MARK: - Persistence

/// Persists the watched locations in `UserDefaults`.
class LocationStorage {
    private enum Keys {
        static let watched = "watched_locations"
        // Single location stored by versions up to 1.1.
        static let legacyLatitude = "saved_latitude"
        static let legacyLongitude = "saved_longitude"
    }

    private let userDefaults: UserDefaults

    init(userDefaults: UserDefaults = .standard) {
        self.userDefaults = userDefaults
    }

    func load() -> WatchedLocations {
        if let data = userDefaults.data(forKey: Keys.watched),
           let decoded = try? JSONDecoder().decode(WatchedLocations.self, from: data) {
            return decoded
        }
        // Carry over the single location of older versions.
        let latitude = userDefaults.double(forKey: Keys.legacyLatitude)
        let longitude = userDefaults.double(forKey: Keys.legacyLongitude)
        guard latitude != 0 || longitude != 0 else { return WatchedLocations() }
        var locations = WatchedLocations()
        locations.add(WatchedLocation(
            stationId: nil,
            name: "",
            coordinate: CLLocationCoordinate2D(latitude: latitude, longitude: longitude)
        ))
        return locations
    }

    func save(_ locations: WatchedLocations) {
        userDefaults.set(try? JSONEncoder().encode(locations), forKey: Keys.watched)
    }
}
