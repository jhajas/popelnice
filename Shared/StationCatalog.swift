import Foundation
import CoreLocation

/// One of the city's waste stations, as offered on the location picker map.
struct StationSummary: Identifiable, Equatable {
    let id: Int
    let name: String
    let coordinate: CLLocationCoordinate2D
    /// Whether at least one container reports its fill level.
    let hasSensor: Bool
    /// Whether only residents of the building may use it ("obyvatelům domu").
    let isResidentsOnly: Bool
    /// Distinct waste types collected here, e.g. ["Papír", "Barevné sklo"].
    let wasteTypes: [String]

    var watchedLocation: WatchedLocation {
        WatchedLocation(stationId: id, name: name, coordinate: coordinate)
    }

    static func == (lhs: StationSummary, rhs: StationSummary) -> Bool {
        lhs.id == rhs.id
    }

    /// `nil` for stations without a usable position.
    init?(station: GolemioStation) {
        let position = station.geometry.coordinates
        guard position.count >= 2 else { return nil }
        let point = GeoPoint(latitude: position[1], longitude: position[0])
        guard point.isPlausible else { return nil }

        id = station.properties.id
        name = station.properties.name ?? ""
        coordinate = CLLocationCoordinate2D(latitude: point.latitude, longitude: point.longitude)
        hasSensor = station.properties.containers.contains { $0.lastMeasurement?.percentCalculated != nil }
        isResidentsOnly = station.properties.accessibility?.id == GolemioAccessibility.residentsOnlyId
        wasteTypes = station.properties.containers.reduce(into: [String]()) { result, container in
            let type = container.trashType.description
            if !result.contains(type) { result.append(type) }
        }
    }
}

extension TrashBinAPIService {
    /// Golemio returns at most this many stations per request.
    static let maxPageSize = 10_000

    /// Fetches every waste station in Prague (about 7,300), page by page.
    func fetchAllStations() async throws -> [StationSummary] {
        var stations: [StationSummary] = []
        var offset = 0
        while true {
            let url = "\(API.baseURL)?limit=\(Self.maxPageSize)&offset=\(offset)"
            let page: [GolemioStation] = try await withCheckedThrowingContinuation { continuation in
                fetchTrashBins(from: url) { continuation.resume(with: $0.map(\.features)) }
            }
            stations += page.compactMap(StationSummary.init)
            guard page.count == Self.maxPageSize else { return stations }
            offset += Self.maxPageSize
        }
    }
}
