import XCTest
@testable import popelnice

/// Tests for `NextCollectionAggregator`, the logic behind the main screen's
/// "Next Collection" section.
final class NextCollectionTests: XCTestCase {

    private var calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Prague")!
        return calendar
    }()

    /// 2026-11-21 10:00 Prague time.
    private lazy var today: Date = calendar.date(from: DateComponents(year: 2026, month: 11, day: 21, hour: 10))!

    private func day(_ offset: Int) -> Date {
        calendar.date(byAdding: .day, value: offset, to: calendar.startOfDay(for: today))!
    }

    private func schedule(_ id: String, komodita: String, trashTypeId: Int = 5, next: Date?) -> WasteCollectionFeature {
        WasteCollectionFeature(
            id: id,
            properties: WasteCollectionProperties(
                ulice: "Test 1", stanovisteNazev: "0001", komodita: komodita,
                trashTypeId: trashTypeId, objem: 1100, pocet: 1, cyklus: "Po",
                typ: "1100 test", nextPick: next, lastPick: nil
            ),
            geometry: Geometry(type: "Point", coordinates: [14.4, 50.0])
        )
    }

    private func nextCollections(_ schedules: [WasteCollectionFeature]) -> [NextCollectionItem] {
        NextCollectionAggregator.nextCollections(from: schedules, today: today, calendar: calendar)
    }

    func testTakesEarliestDatePerWasteType() {
        let items = nextCollections([
            schedule("1", komodita: "Papír", next: day(3)),
            schedule("2", komodita: "Papír", next: day(1)),
        ])
        XCTAssertEqual(items, [NextCollectionItem(komodita: "Papír", trashTypeId: 5, date: day(1))])
    }

    func testSortsByDateThenName() {
        let items = nextCollections([
            schedule("1", komodita: "Papír", next: day(2)),
            schedule("2", komodita: "Kovy", trashTypeId: 3, next: day(5)),
            schedule("3", komodita: "Barevné sklo", trashTypeId: 1, next: day(2)),
        ])
        XCTAssertEqual(items.map(\.komodita), ["Barevné sklo", "Papír", "Kovy"])
    }

    func testIncludesTodayButSkipsPastAndMissingDates() {
        let items = nextCollections([
            schedule("1", komodita: "Papír", next: day(0)),
            schedule("2", komodita: "Kovy", next: day(-1)),
            schedule("3", komodita: "Plast", next: nil),
        ])
        XCTAssertEqual(items.map(\.komodita), ["Papír"])
        XCTAssertEqual(items.first?.date, day(0))
    }

    func testFallsBackToLaterContainerWhenOneIsStale() {
        let items = nextCollections([
            schedule("1", komodita: "Papír", next: day(-3)),
            schedule("2", komodita: "Papír", next: day(4)),
        ])
        XCTAssertEqual(items.first?.date, day(4))
    }

    func testEmptyWhenNoSchedules() {
        XCTAssertTrue(nextCollections([]).isEmpty)
    }

    func testBuildsFromGolemioFixture() throws {
        let schedules = try GolemioFixtures.decodedResponse().collectionSchedules
        let items = nextCollections(schedules)
        // Glass has no next_pick, so only paper (22.11.) and multikomoditní (23.11.) remain.
        XCTAssertEqual(items.map(\.komodita), ["Papír", "Multikomoditní sběr"])
        XCTAssertEqual(items.first?.date, GolemioDateParser.calendarDay("2026-11-22"))
    }
}
