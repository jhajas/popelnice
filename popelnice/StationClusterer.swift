import MapKit

/// Groups stations that would overlap on the map at a given zoom.
///
/// `MKMapView` can cluster by itself, but handing it all of Prague's stations
/// (about 7,300) blocks the main thread for several seconds. Grouping them here
/// means the map only ever gets the few markers that are on screen.
struct StationClusterer {
    /// Markers are kept between this distance and twice as far apart, in screen points.
    static let minimumSpacing = 32.0

    private struct Cell: Hashable {
        let x: Int
        let y: Int
    }

    private let points: [MKMapPoint]
    private var cache: [Double: [[Int]]] = [:]

    init(points: [MKMapPoint]) {
        self.points = points
    }

    /// The grouping distance for a zoom level, in map points. Rounded to a power
    /// of two, so that groups stay put while panning or zooming slightly.
    static func radius(mapPointsPerScreenPoint scale: Double) -> Double {
        guard scale.isFinite, scale > 0 else { return 1 }
        return exp2(ceil(log2(scale * minimumSpacing)))
    }

    /// Indices of `points` grouped so that every point is within `radius` of the
    /// first one in its group, and those first ones are at least `radius` apart.
    mutating func clusters(radius: Double) -> [[Int]] {
        if let cached = cache[radius] { return cached }

        var groups: [[Int]] = []
        var groupsByCell: [Cell: [Int]] = [:]
        for (index, point) in points.enumerated() {
            let cell = Cell(x: Int((point.x / radius).rounded(.down)), y: Int((point.y / radius).rounded(.down)))
            var nearest: (group: Int, distance: Double)?
            for x in (cell.x - 1)...(cell.x + 1) {
                for y in (cell.y - 1)...(cell.y + 1) {
                    for group in groupsByCell[Cell(x: x, y: y)] ?? [] {
                        let first = points[groups[group][0]]
                        let distance = hypot(first.x - point.x, first.y - point.y)
                        if distance < radius, distance < nearest?.distance ?? .infinity {
                            nearest = (group, distance)
                        }
                    }
                }
            }
            if let nearest {
                groups[nearest.group].append(index)
            } else {
                groupsByCell[cell, default: []].append(groups.count)
                groups.append([index])
            }
        }
        cache[radius] = groups
        return groups
    }
}
