import XCTest
import MapKit
@testable import popelnice

final class StationClustererTests: XCTestCase {

    /// About as many points as Prague has stations, spread over a similar area.
    private func manyPoints(count: Int = 7_300) -> [MKMapPoint] {
        var generator = SplitMix(state: 42)
        return (0..<count).map { _ in
            MKMapPoint(x: 145_000_000 + Double.random(in: 0..<300_000, using: &generator),
                       y: 90_900_000 + Double.random(in: 0..<200_000, using: &generator))
        }
    }

    private struct SplitMix: RandomNumberGenerator {
        var state: UInt64
        mutating func next() -> UInt64 {
            state &+= 0x9E3779B97F4A7C15
            var z = state
            z = (z ^ (z >> 30)) &* 0xBF58476D1CE4E5B9
            z = (z ^ (z >> 27)) &* 0x94D049BB133111EB
            return z ^ (z >> 31)
        }
    }

    func testEveryPointIsInExactlyOneGroup() {
        let points = manyPoints()
        var clusterer = StationClusterer(points: points)
        for radius in [64.0, 1_024, 16_384] {
            XCTAssertEqual(clusterer.clusters(radius: radius).flatMap { $0 }.sorted(), Array(points.indices))
        }
    }

    func testGroupsAreCompactAndKeepTheirDistance() {
        let points = manyPoints(count: 1_500)
        let radius = 8_192.0
        var clusterer = StationClusterer(points: points)
        let groups = clusterer.clusters(radius: radius)
        func distance(_ a: Int, _ b: Int) -> Double {
            hypot(points[a].x - points[b].x, points[a].y - points[b].y)
        }
        for group in groups {
            XCTAssertTrue(group.allSatisfy { distance($0, group[0]) < radius })
        }
        let firsts = groups.map { $0[0] }
        for (i, a) in firsts.enumerated() {
            XCTAssertTrue(firsts[(i + 1)...].allSatisfy { distance(a, $0) >= radius })
        }
    }

    func testPointsOnTheSameSpotStayTogether() {
        let spot = MKMapPoint(x: 1_000, y: 1_000)
        var clusterer = StationClusterer(points: [spot, spot, MKMapPoint(x: 1_100, y: 1_000)])
        XCTAssertEqual(clusterer.clusters(radius: 1), [[0, 1], [2]])
    }

    func testNoPoints() {
        var clusterer = StationClusterer(points: [])
        XCTAssertTrue(clusterer.clusters(radius: 64).isEmpty)
    }

    func testRadiusKeepsMarkersApartOnScreenAtAnyZoom() {
        for scale in [0.3, 1, 7.5, 280, 9_000] {
            let onScreen = StationClusterer.radius(mapPointsPerScreenPoint: scale) / scale
            XCTAssertGreaterThanOrEqual(onScreen, StationClusterer.minimumSpacing)
            XCTAssertLessThan(onScreen, StationClusterer.minimumSpacing * 2)
        }
    }

    func testRadiusSurvivesInvalidZoom() {
        for scale in [0, -1, .nan, .infinity] {
            XCTAssertEqual(StationClusterer.radius(mapPointsPerScreenPoint: scale), 1)
        }
    }

    /// With the whole city in view, the map must get hundreds of markers, not thousands.
    func testWholeCityNeedsFewMarkers() {
        var clusterer = StationClusterer(points: manyPoints())
        let radius = StationClusterer.radius(mapPointsPerScreenPoint: 300_000 / 390)
        XCTAssertLessThan(clusterer.clusters(radius: radius).count, 300)
    }
}
