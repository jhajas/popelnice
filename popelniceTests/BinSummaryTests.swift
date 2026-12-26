import XCTest
@testable import popelnice

/// Tests for the shared logic behind the Apple Watch app (`Shared/BinSummary.swift`,
/// `Shared/LocationSync.swift`).
final class BinSummaryTests: XCTestCase {

    private func report(_ id: String, _ level: Int, _ date: Date) -> ContainerReport {
        ContainerReport(id: nil, containerIdentifier: id, cisloPopisne: nil, fillLevel: level, reportedAt: date, isGeneric: false)
    }

    private func summary(
        id: String = "golemio:1",
        trashTypeId: Int,
        sensor: Int? = nil,
        measuredAt: Date? = nil,
        report: ContainerReport? = nil
    ) -> BinSummary {
        BinSummary(
            id: id, trashTypeId: trashTypeId, komodita: "K\(trashTypeId)", stationName: "S",
            sensorFillLevel: sensor, measuredAt: measuredAt, nextPick: nil, latestReport: report
        )
    }

    // MARK: Mapping

    func testSummariesIncludeUnmonitoredContainersAndPutPlasticFirst() throws {
        let summaries = try GolemioFixtures.decodedResponse().binSummaries()

        XCTAssertEqual(summaries.map(\.id), ["golemio:37223", "golemio:14156", "golemio:45999"])
        XCTAssertTrue(summaries[0].isPlastic)
        XCTAssertEqual(summaries[1].sensorFillLevel, 14)
        XCTAssertEqual(summaries[1].nextPick, GolemioDateParser.calendarDay("2026-11-22"))
        // Glass without a sensor is still listed, just without a level.
        XCTAssertNil(summaries[2].sensorFillLevel)
        XCTAssertNil(summaries[2].displayedFill)
    }

    func testReportsAreAttachedById() throws {
        let date = Date(timeIntervalSinceNow: -60)
        let summaries = try GolemioFixtures.decodedResponse()
            .binSummaries(reports: ["golemio:37223": report("golemio:37223", 50, date)])
        XCTAssertEqual(summaries.first { $0.id == "golemio:37223" }?.displayedFill?.level, 50)
    }

    // MARK: Displayed fill

    func testMultikomoditniIgnoresSensorZero() {
        let bin = summary(trashTypeId: WasteType.multikomoditniSberId, sensor: 0, measuredAt: Date())
        XCTAssertNil(bin.displayedFill)

        let reported = summary(trashTypeId: 9, sensor: 0, measuredAt: Date(), report: report("golemio:1", 75, Date(timeIntervalSinceNow: -3600)))
        XCTAssertEqual(reported.displayedFill, .init(level: 75, date: reported.latestReport?.reportedAt, source: .community))
    }

    func testPlastPrefersNewerOfSensorAndReport() {
        let now = Date()
        let older = now.addingTimeInterval(-3600)

        let newerReport = summary(trashTypeId: WasteType.plastId, sensor: 20, measuredAt: older, report: report("golemio:1", 90, now))
        XCTAssertEqual(newerReport.displayedFill?.source, .community)
        XCTAssertEqual(newerReport.displayedFill?.level, 90)

        let newerSensor = summary(trashTypeId: WasteType.plastId, sensor: 20, measuredAt: now, report: report("golemio:1", 90, older))
        XCTAssertEqual(newerSensor.displayedFill?.source, .sensor)
        XCTAssertEqual(newerSensor.displayedFill?.level, 20)
    }

    func testNonPlasticAlwaysUsesSensor() {
        let paper = summary(trashTypeId: 5, sensor: 40, measuredAt: Date(timeIntervalSinceNow: -7200), report: report("golemio:1", 100, Date()))
        XCTAssertFalse(paper.isPlastic)
        XCTAssertEqual(paper.displayedFill?.source, .sensor)
        XCTAssertEqual(paper.displayedFill?.level, 40)
    }

    // MARK: Sorting

    func testSortingPlasticFirstThenFullest() {
        let sorted = BinSummary.sorted([
            summary(id: "golemio:1", trashTypeId: 5, sensor: 90, measuredAt: Date()),
            summary(id: "golemio:2", trashTypeId: 6, sensor: 10, measuredAt: Date()),
            summary(id: "golemio:3", trashTypeId: 1, sensor: 30, measuredAt: Date()),
            summary(id: "golemio:4", trashTypeId: 9),
        ])
        XCTAssertEqual(sorted.map(\.id), ["golemio:2", "golemio:4", "golemio:1", "golemio:3"])
    }

    // MARK: Latest reports

    func testLatestReportsKeepsNewestValidRequestedReport() {
        let now = Date()
        let reports = [
            report("golemio:1", 10, now.addingTimeInterval(-600)),
            report("golemio:1", 80, now.addingTimeInterval(-60)),
            report("golemio:1", 150, now),                     // invalid level
            report("golemio:1", 30, now.addingTimeInterval(3600 * 24)), // future-dated
            report("golemio:2", 50, now),                       // not requested
        ]
        let latest = BinSummary.latestReports(reports, for: ["golemio:1"])
        XCTAssertEqual(latest.count, 1)
        XCTAssertEqual(latest["golemio:1"]?.fillLevel, 80)
    }

    func testQuickReportLevelsAreValid() {
        XCTAssertEqual(BinSummary.quickReportLevels.count, 5)
        XCTAssertTrue(BinSummary.quickReportLevels.allSatisfy(ContainerReport.isValidFillLevel))
    }

    // MARK: Location sync

    func testLocationSyncRoundTripsWatchedLocations() throws {
        let prague = WatchedLocation(stationId: 3155, name: "Vinohradská 1971/38", coordinate: .init(latitude: 50.0774, longitude: 14.4391))
        let locations = WatchedLocations(all: [prague], selectedId: prague.id)
        let context = try XCTUnwrap(LocationSync.context(for: locations))
        XCTAssertEqual(LocationSync.locations(from: context), locations)
    }

    func testLocationSyncDropsImplausibleLocationsAndMalformedContext() throws {
        let nowhere = WatchedLocation(stationId: 1, name: "", coordinate: .init(latitude: 0, longitude: 0))
        let context = try XCTUnwrap(LocationSync.context(for: WatchedLocations(all: [nowhere])))
        XCTAssertEqual(LocationSync.locations(from: context)?.all, [])
        XCTAssertNil(LocationSync.locations(from: [:]))
        XCTAssertNil(LocationSync.locations(from: ["watchedLocations": Data("x".utf8)]))
    }
}
