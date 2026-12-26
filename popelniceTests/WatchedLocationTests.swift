import XCTest
import CoreLocation
@testable import popelnice

/// Several watched locations: rules, persistence, switching and the station catalog.
final class WatchedLocationTests: XCTestCase {
    private func location(_ id: Int, latitude: Double = 50.08) -> WatchedLocation {
        WatchedLocation(stationId: id, name: "S\(id)", coordinate: .init(latitude: latitude, longitude: 14.44))
    }

    private func stationsResponse(ids: [Int]) throws -> GolemioStationsResponse {
        let features = ids.map { id in
            """
            {"geometry": {"type": "Point", "coordinates": [14.44, 50.08]},
             "properties": {"id": \(id), "name": "S\(id)", "accessibility": {"id": 2, "description": "obyvatelům domu"},
              "containers": [
                {"ksnko_id": \(id), "trash_type": {"id": 5, "description": "Papír"},
                 "last_measurement": {"percent_calculated": 10, "measured_at_utc": "2026-11-21T05:28:49.000Z"}},
                {"ksnko_id": \(id + 1000), "trash_type": {"id": 5, "description": "Papír"}}]}}
            """
        }
        return try JSONDecoder().decode(
            GolemioStationsResponse.self,
            from: Data("{\"features\": [\(features.joined(separator: ","))]}".utf8)
        )
    }

    // MARK: Rules

    func testFirstLocationIsSelectedAndLaterOnesDoNotTakeOver() {
        var locations = WatchedLocations()
        locations.add(location(1))
        locations.add(location(2))
        locations.add(location(1)) // duplicate
        XCTAssertEqual(locations.all.map(\.stationId), [1, 2])
        XCTAssertEqual(locations.selected?.stationId, 1)
    }

    func testRemovingSelectedLocationFallsBackToAnother() {
        var locations = WatchedLocations(all: [location(1), location(2), location(3)], selectedId: "station:2")
        locations.remove(id: "station:3")
        XCTAssertEqual(locations.selected?.stationId, 2)
        locations.remove(id: "station:2")
        XCTAssertEqual(locations.selected?.stationId, 1)
        locations.remove(id: "station:1")
        XCTAssertNil(locations.selected)
    }

    func testSelectingUnknownLocationIsIgnored() {
        var locations = WatchedLocations(all: [location(1)], selectedId: "station:1")
        locations.select(id: "station:9")
        XCTAssertEqual(locations.selected?.stationId, 1)
    }

    // MARK: Persistence

    func testLastViewedLocationIsRestored() {
        let defaults = MockUserDefaults()
        let locations = WatchedLocations(all: [location(1), location(2)], selectedId: "station:2")
        LocationStorage(userDefaults: defaults).save(locations)
        XCTAssertEqual(LocationStorage(userDefaults: defaults).load(), locations)
    }

    func testSingleLocationOfOlderVersionIsCarriedOver() {
        let defaults = MockUserDefaults()
        defaults.set(50.123, forKey: "saved_latitude")
        defaults.set(14.456, forKey: "saved_longitude")
        let loaded = LocationStorage(userDefaults: defaults).load()
        XCTAssertEqual(loaded.all.count, 1)
        XCTAssertNil(loaded.selected?.stationId)
        XCTAssertEqual(loaded.selected?.latitude, 50.123)
    }

    func testNothingStoredMeansNoLocations() {
        XCTAssertTrue(LocationStorage(userDefaults: MockUserDefaults()).load().all.isEmpty)
    }

    // MARK: View model

    private func makeViewModel(_ api: MockTrashBinAPIService, defaults: MockUserDefaults = MockUserDefaults()) -> TrashBinViewModel {
        TrashBinViewModel(
            apiService: api,
            locationStorage: LocationStorage(userDefaults: defaults),
            reportService: MockContainerReportService()
        )
    }

    private func waitForMainQueue() {
        let done = expectation(description: "Main queue drained")
        DispatchQueue.main.async { done.fulfill() }
        wait(for: [done], timeout: 1)
    }

    func testOnlyBinsOfTheWatchedStationAreShown() throws {
        let api = MockTrashBinAPIService()
        api.mockResponse = try stationsResponse(ids: [1, 2]) // a neighbour within 50 m
        let viewModel = makeViewModel(api)
        viewModel.watch(location(2))
        waitForMainQueue()
        XCTAssertEqual(viewModel.trashBins.map(\.id), ["golemio:2"])
    }

    func testSwitchingLoadsPersistsAndNotifies() throws {
        let api = MockTrashBinAPIService()
        api.mockResponse = try stationsResponse(ids: [1, 2])
        let defaults = MockUserDefaults()
        let viewModel = makeViewModel(api, defaults: defaults)
        var synced: WatchedLocations?
        viewModel.watchedDidChange = { synced = $0 }
        viewModel.watch(location(1))
        viewModel.watch(location(2, latitude: 50.09))
        viewModel.selectLocation(id: "station:2")
        XCTAssertTrue(viewModel.trashBins.isEmpty) // nothing stale while loading
        waitForMainQueue()

        XCTAssertEqual(viewModel.trashBins.map(\.id), ["golemio:2"])
        XCTAssertTrue(try XCTUnwrap(api.lastURLUsed).contains("50.09"))
        XCTAssertEqual(synced, viewModel.watched)
        XCTAssertEqual(LocationStorage(userDefaults: defaults).load().selected?.stationId, 2)
    }

    func testLateResponseOfPreviousLocationIsIgnored() throws {
        let api = DeferredAPIService()
        let viewModel = TrashBinViewModel(
            apiService: api,
            locationStorage: LocationStorage(userDefaults: MockUserDefaults()),
            reportService: MockContainerReportService()
        )
        viewModel.watch(location(1))
        viewModel.watch(location(2))
        viewModel.selectLocation(id: "station:2")
        XCTAssertEqual(api.completions.count, 3) // launch, station 1, station 2

        let response = try stationsResponse(ids: [1, 2])
        api.completions[2](.success(response))
        api.completions[1](.success(response)) // arrives last
        waitForMainQueue()
        XCTAssertEqual(viewModel.trashBins.map(\.id), ["golemio:2"])
    }

    func testOldMapPointBecomesTheStationsAroundIt() throws {
        let api = MockTrashBinAPIService()
        api.mockResponse = try stationsResponse(ids: [5, 6])
        let defaults = MockUserDefaults()
        defaults.set(50.08, forKey: "saved_latitude")
        defaults.set(14.44, forKey: "saved_longitude")
        let viewModel = makeViewModel(api, defaults: defaults)
        waitForMainQueue()

        XCTAssertEqual(viewModel.watched.all.map(\.name), ["S5", "S6"])
        XCTAssertEqual(viewModel.watched.selected?.stationId, 5)
        XCTAssertEqual(viewModel.trashBins.map(\.id), ["golemio:5"])
        XCTAssertEqual(LocationStorage(userDefaults: defaults).load(), viewModel.watched)
    }

    // MARK: Station catalog

    func testStationSummary() throws {
        let station = try XCTUnwrap(stationsResponse(ids: [7]).features.first)
        let summary = try XCTUnwrap(StationSummary(station: station))
        XCTAssertEqual(summary.watchedLocation.id, "station:7")
        XCTAssertTrue(summary.hasSensor)
        XCTAssertTrue(summary.isResidentsOnly)
        XCTAssertEqual(summary.wasteTypes, ["Papír"])
    }

    @MainActor
    func testLoadStationsReportsErrorAndCanBeRetried() async throws {
        let api = MockTrashBinAPIService()
        api.mockError = APIError.noData
        let viewModel = makeViewModel(api)
        await viewModel.loadStations()
        XCTAssertNotNil(viewModel.stationsError)

        api.mockError = nil
        api.mockResponse = try stationsResponse(ids: [1, 2, 3])
        await viewModel.loadStations()
        XCTAssertNil(viewModel.stationsError)
        XCTAssertEqual(viewModel.stations.map(\.id), [1, 2, 3])
    }
}

/// Lets a test decide when and in which order responses arrive.
private final class DeferredAPIService: TrashBinAPIService {
    var completions: [(Result<GolemioStationsResponse, Error>) -> Void] = []

    init() {
        super.init(session: MockURLSession(), apiKey: GolemioFixtures.testAPIKey)
    }

    override func fetchTrashBins(from urlString: String, completion: @escaping (Result<GolemioStationsResponse, Error>) -> Void) {
        completions.append(completion)
    }
}
