import XCTest
import CloudKit
import CoreLocation
@testable import popelnice

/// Generic (číslo popisné) bins must only show up near the location selected
/// in the app, never as a list of every such bin in Prague.
final class GenericBinLocationTests: XCTestCase {
    /// Vinohradská 1971/38.
    private let vinohrady = CLLocationCoordinate2D(latitude: 50.07743, longitude: 14.43912)
    /// ~40 m from `vinohrady`.
    private let nextDoor = GeoPoint(latitude: 50.07775, longitude: 14.43935)
    /// Smíchov, ~3 km away.
    private let smichov = GeoPoint(latitude: 50.0706, longitude: 14.4036)

    private func generic(_ cislo: String, _ level: Int, at location: GeoPoint?, minutesAgo: Double = 1) -> ContainerReport {
        ContainerReport(
            id: UUID().uuidString,
            containerIdentifier: ContainerReport.genericIdentifier(for: cislo),
            cisloPopisne: cislo,
            fillLevel: level,
            reportedAt: Date(timeIntervalSinceNow: -minutesAgo * 60),
            isGeneric: true,
            location: location
        )
    }

    // MARK: Filtering

    func testOnlyBinsNearSelectedLocationAreShown() {
        let bins = TrashBinViewModel.genericBins(
            from: [
                generic("1971", 40, at: nextDoor),
                generic("212", 80, at: smichov),
                generic("5", 10, at: nil), // saved before locations were recorded
            ],
            near: vinohrady,
            radius: ContainerReport.genericBinRadiusMeters
        )
        XCTAssertEqual(bins.compactMap(\.cisloPopisne), ["1971"])
    }

    func testSameHouseNumberInAnotherDistrictDoesNotMix() {
        // "číslo popisné" repeats across cadastral areas.
        let bins = TrashBinViewModel.genericBins(
            from: [
                generic("100", 30, at: nextDoor, minutesAgo: 10),
                generic("100", 90, at: smichov, minutesAgo: 1), // newer, but elsewhere
            ],
            near: vinohrady,
            radius: ContainerReport.genericBinRadiusMeters
        )
        XCTAssertEqual(bins.count, 1)
        XCTAssertEqual(bins.first?.fillLevel, 30)
    }

    // MARK: View model

    private func makeViewModel(_ service: MockContainerReportService) -> TrashBinViewModel {
        TrashBinViewModel(
            apiService: MockTrashBinAPIService(),
            locationStorage: LocationStorage(userDefaults: MockUserDefaults()),
            reportService: service
        )
    }

    @MainActor
    func testAddedGenericBinRecordsSelectedLocation() async {
        let service = MockContainerReportService()
        let viewModel = makeViewModel(service)
        viewModel.watch(WatchedLocation(stationId: nil, name: "", coordinate: vinohrady))

        let success = await viewModel.addGenericBin(cisloPopisne: "1971", fillLevel: 50)

        XCTAssertTrue(success)
        XCTAssertEqual(service.submittedReports.first?.location, GeoPoint(vinohrady))
    }

    @MainActor
    func testViewModelHidesFarAwayBinsFromService() async {
        let service = MockContainerReportService()
        service.reports = [generic("1971", 40, at: nextDoor), generic("212", 80, at: smichov)]
        let storage = LocationStorage(userDefaults: MockUserDefaults())
        storage.save(WatchedLocations(all: [WatchedLocation(stationId: nil, name: "", coordinate: vinohrady)]))
        let viewModel = TrashBinViewModel(apiService: MockTrashBinAPIService(), locationStorage: storage, reportService: service)

        let loaded = expectation(description: "Generic bins loaded")
        let cancellable = viewModel.$genericBins.dropFirst().sink { if !$0.isEmpty { loaded.fulfill() } }
        await fulfillment(of: [loaded], timeout: 2.0)
        cancellable.cancel()

        XCTAssertEqual(viewModel.genericBins.compactMap(\.cisloPopisne), ["1971"])
    }

    @MainActor
    func testChangingLocationClearsPreviousGenericBins() {
        let viewModel = makeViewModel(MockContainerReportService())
        viewModel.genericBins = [generic("1971", 40, at: nextDoor)]

        viewModel.watch(WatchedLocation(stationId: 2, name: "Smíchov", coordinate: smichov.clLocation.coordinate))

        XCTAssertTrue(viewModel.genericBins.isEmpty)
    }

    // MARK: CloudKit record

    func testLocationRoundTripsThroughRecord() {
        let report = generic("1971", 40, at: nextDoor)
        let record = report.makeRecord()
        XCTAssertEqual((record["location"] as? CLLocation)?.coordinate.latitude, nextDoor.latitude)
        XCTAssertEqual(ContainerReport(record: record)?.location, nextDoor)
    }

    func testRecordWithImplausibleLocationIsRejected() {
        let record = generic("1971", 40, at: nextDoor).makeRecord()
        record["location"] = CLLocation(latitude: 0, longitude: 0)
        XCTAssertNil(ContainerReport(record: record))
    }
}
