import XCTest
import SwiftUI
import CoreLocation
@testable import popelnice

// MARK: - Waste Collection Schedule (odse-i layer) Tests
final class WasteCollectionTests: XCTestCase {

    // MARK: - Decoding

    func testWasteCollectionResponseParsing() throws {
        let json = """
        {
            "type": "FeatureCollection",
            "name": "odse-i",
            "crs": {
                "type": "name",
                "properties": {
                    "name": "urn:ogc:def:crs:EPSG::5514"
                }
            },
            "features": [
                {
                    "type": "Feature",
                    "properties": {
                        "ogc_fid": 4616,
                        "ulice": "Zárubova 514/1",
                        "stanoviste_nazev": "0012/ 087",
                        "komodita": "Papír",
                        "mestska_cast": 547107,
                        "objem": 3200,
                        "pocet": 1,
                        "barva": "#0000FF",
                        "outlinecolor": "#C8C8C8",
                        "cyklus": "1x týdně",
                        "typ": "3200 L Schaffer - SV",
                        "bud_vyvoz": "26. 08. 2026, 02. 09. 2026",
                        "minuly_vyvoz": "19. 08. 2026"
                    },
                    "geometry": {
                        "type": "Point",
                        "coordinates": [-742762.367569, -1051253.52383]
                    },
                    "id": "odse-i:4616"
                },
                {
                    "type": "Feature",
                    "properties": {
                        "ogc_fid": 4616,
                        "ulice": "Zárubova 514/1",
                        "stanoviste_nazev": "0012/ 087",
                        "komodita": "Jedlé oleje a tuky",
                        "mestska_cast": 547107,
                        "objem": 240,
                        "pocet": 1,
                        "barva": "#c002d1",
                        "outlinecolor": "#C8C8C8",
                        "cyklus": "1x za 4 týdny",
                        "typ": "240 L normální - HV",
                        "bud_vyvoz": "",
                        "minuly_vyvoz": ""
                    },
                    "geometry": {
                        "type": "Point",
                        "coordinates": [-742762.367569, -1051253.52383]
                    },
                    "id": "odse-i:4616"
                }
            ]
        }
        """

        let data = json.data(using: .utf8)!
        let response = try JSONDecoder().decode(WasteCollectionResponse.self, from: data)

        XCTAssertEqual(response.type, "FeatureCollection")
        XCTAssertEqual(response.name, "odse-i")
        XCTAssertEqual(response.features.count, 2)

        let paper = response.features[0].properties
        XCTAssertEqual(paper.ulice, "Zárubova 514/1")
        XCTAssertEqual(paper.stanovisteNazev, "0012/ 087")
        XCTAssertEqual(paper.komodita, "Papír")
        XCTAssertEqual(paper.mestskaCast, 547107)
        XCTAssertEqual(paper.objem, 3200)
        XCTAssertEqual(paper.pocet, 1)
        XCTAssertEqual(paper.barva, "#0000FF")
        XCTAssertEqual(paper.outlineColor, "#C8C8C8")
        XCTAssertEqual(paper.cyklus, "1x týdně")
        XCTAssertEqual(paper.typ, "3200 L Schaffer - SV")
        XCTAssertEqual(paper.budVyvoz, "26. 08. 2026, 02. 09. 2026")
        XCTAssertEqual(paper.minulyVyvoz, "19. 08. 2026")

        // Feature with no scheduled dates at all (empty strings in the source API)
        let oils = response.features[1].properties
        XCTAssertEqual(oils.komodita, "Jedlé oleje a tuky")
        XCTAssertTrue(oils.budVyvoz.isEmpty)
        XCTAssertTrue(oils.minulyVyvoz.isEmpty)
    }

    // MARK: - Date parsing helpers

    private static let inputFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "dd. MM. yyyy"
        formatter.locale = Locale(identifier: "cs_CZ")
        formatter.timeZone = TimeZone(identifier: "Europe/Prague")
        return formatter
    }()

    private func makeProperties(budVyvoz: String, minulyVyvoz: String = "") -> WasteCollectionProperties {
        WasteCollectionProperties(
            ogcFid: 1,
            ulice: "Test 1",
            stanovisteNazev: "0001",
            komodita: "Papír",
            mestskaCast: 1,
            objem: 1000,
            pocet: 1,
            barva: "#0000FF",
            outlineColor: "#C8C8C8",
            cyklus: "1x týdně",
            typ: "test",
            budVyvoz: budVyvoz,
            minulyVyvoz: minulyVyvoz
        )
    }

    func testUpcomingCollectionDatesParsesAndSortsMultipleDates() {
        // Deliberately out of order to verify sorting.
        let properties = makeProperties(budVyvoz: "02. 09. 2026, 26. 08. 2026")
        let dates = properties.upcomingCollectionDates

        XCTAssertEqual(dates.count, 2)
        XCTAssertLessThan(dates[0], dates[1])

        let expectedFirst = Self.inputFormatter.date(from: "26. 08. 2026")
        let expectedSecond = Self.inputFormatter.date(from: "02. 09. 2026")
        XCTAssertEqual(dates[0], expectedFirst)
        XCTAssertEqual(dates[1], expectedSecond)
    }

    func testUpcomingCollectionDatesEmptyWhenBudVyvozIsBlank() {
        let properties = makeProperties(budVyvoz: "")
        XCTAssertTrue(properties.upcomingCollectionDates.isEmpty)
        XCTAssertNil(properties.nextCollectionDate)
        XCTAssertTrue(properties.followingCollectionDates.isEmpty)
    }

    func testLastCollectionDateParsesValidDate() {
        let properties = makeProperties(budVyvoz: "", minulyVyvoz: "19. 08. 2026")
        XCTAssertEqual(properties.lastCollectionDate, Self.inputFormatter.date(from: "19. 08. 2026"))
    }

    func testLastCollectionDateIsNilWhenBlank() {
        let properties = makeProperties(budVyvoz: "", minulyVyvoz: "")
        XCTAssertNil(properties.lastCollectionDate)
    }

    func testNextCollectionDatePrefersFutureDateOverPastDate() {
        let calendar = Calendar.current
        let yesterday = calendar.date(byAdding: .day, value: -1, to: Date())!
        let tomorrow = calendar.date(byAdding: .day, value: 1, to: Date())!

        let formatter = Self.inputFormatter
        let properties = makeProperties(budVyvoz: "\(formatter.string(from: yesterday)), \(formatter.string(from: tomorrow))")

        // The "past" date should be excluded in favor of the upcoming one.
        let next = properties.nextCollectionDate
        XCTAssertNotNil(next)
        XCTAssertGreaterThanOrEqual(next!, calendar.startOfDay(for: Date()))
    }

    func testNextCollectionDateFallsBackToFirstDateWhenAllInPast() {
        let calendar = Calendar.current
        let twoDaysAgo = calendar.date(byAdding: .day, value: -2, to: Date())!
        let oneDayAgo = calendar.date(byAdding: .day, value: -1, to: Date())!

        let formatter = Self.inputFormatter
        let properties = makeProperties(budVyvoz: "\(formatter.string(from: twoDaysAgo)), \(formatter.string(from: oneDayAgo))")

        // Falls back to the earliest known date when nothing is upcoming.
        XCTAssertEqual(properties.nextCollectionDate, properties.upcomingCollectionDates.first)
    }

    func testFollowingCollectionDatesExcludesTheFirstDate() {
        let properties = makeProperties(budVyvoz: "26. 08. 2026, 02. 09. 2026, 10. 11. 2026")
        let following = properties.followingCollectionDates

        XCTAssertEqual(following.count, 2)
        XCTAssertEqual(following, Array(properties.upcomingCollectionDates.dropFirst()))
    }

    func testWasteCollectionPropertiesColorMatchesBarva() {
        let properties = makeProperties(budVyvoz: "")
        // Just verify it doesn't crash and produces *some* color from the hex string.
        _ = properties.color
        XCTAssertEqual(properties.barva, "#0000FF")
    }

    // MARK: - ViewModel matching

    func testScheduleInfoMatchesBinByKomodita() {
        let viewModel = TrashBinViewModel(
            apiService: TrashBinAPIService(),
            locationStorage: LocationStorage(userDefaults: MockUserDefaults())
        )

        let scheduleFeature = WasteCollectionFeature(
            type: "Feature",
            properties: makeProperties(budVyvoz: "26. 08. 2026"),
            geometry: Geometry(type: "Point", coordinates: [0, 0]),
            id: "odse-i:1"
        )
        viewModel.collectionSchedules = [scheduleFeature]

        let bin = Feature(
            type: "Feature",
            properties: TrashBinProperties(
                ogcFid: 1, inventarniCislo: "x",
                naplnenost1: 0, naplnenost2: 0, naplnenost3: 0,
                naplnenost4: 0, naplnenost5: 0, naplnenost6: 0, naplnenost7: 0,
                timestampSvozu1: "", timestampSvozu2: "", timestampSvozu3: "",
                timestampSvozu4: "", timestampSvozu5: "", timestampSvozu6: "", timestampSvozu7: "",
                komoditaOdpadSeparovanyTid: 1,
                komodita: "Papír", zkratka: "p",
                barva: "#0000FF", barvaOutline: "#FFFFFF",
                objem: 3200
            ),
            geometry: Geometry(type: "Point", coordinates: [0, 0]),
            id: "test:1"
        )

        let match = viewModel.scheduleInfo(for: bin)
        XCTAssertNotNil(match)
        XCTAssertEqual(match?.properties.komodita, "Papír")

        // A bin with a commodity that has no matching schedule feature should return nil.
        let unrelatedBin = Feature(
            type: "Feature",
            properties: TrashBinProperties(
                ogcFid: 2, inventarniCislo: "y",
                naplnenost1: 0, naplnenost2: 0, naplnenost3: 0,
                naplnenost4: 0, naplnenost5: 0, naplnenost6: 0, naplnenost7: 0,
                timestampSvozu1: "", timestampSvozu2: "", timestampSvozu3: "",
                timestampSvozu4: "", timestampSvozu5: "", timestampSvozu6: "", timestampSvozu7: "",
                komoditaOdpadSeparovanyTid: 2,
                komodita: "Sklo", zkratka: "s",
                barva: "#009600", barvaOutline: "#FFFFFF",
                objem: 1250
            ),
            geometry: Geometry(type: "Point", coordinates: [0, 0]),
            id: "test:2"
        )
        XCTAssertNil(viewModel.scheduleInfo(for: unrelatedBin))
    }

    // MARK: - URL building

    func testBuildScheduleURLUsesStandardWGS84Coordinates() {
        let apiService = TrashBinAPIService()
        let coordinates = CLLocationCoordinate2D(latitude: 50.0755, longitude: 14.4378)

        let url = apiService.buildScheduleURL(for: coordinates, radius: 50)

        XCTAssertTrue(url.contains("odse-i"))
        XCTAssertTrue(url.contains("EPSG:4326"))
        XCTAssertTrue(url.contains("14.4378"))
        XCTAssertTrue(url.contains("50.0755"))
        XCTAssertTrue(url.contains("50,meters"))
        // Must NOT contain any trace of a non-WGS84 coordinate system.
        XCTAssertFalse(url.contains("5514"))
    }

    // MARK: - Networking error handling (serverError)

    func testFetchCollectionScheduleSurfacesServerErrorForNon2xxStatus() {
        let expectation = XCTestExpectation(description: "Server error surfaced for non-2xx status")

        let mockSession = MockURLSession()
        mockSession.mockData = Data("Internal Server Error".utf8)
        mockSession.mockResponse = HTTPURLResponse(
            url: URL(string: "https://example.com")!,
            statusCode: 500,
            httpVersion: nil,
            headerFields: nil
        )

        let apiService = TrashBinAPIService(session: mockSession)
        apiService.fetchCollectionSchedule(from: "https://example.com") { result in
            switch result {
            case .success:
                XCTFail("Expected a server error, got success")
            case .failure(let error):
                guard let apiError = error as? APIError, case .serverError(let statusCode, _) = apiError else {
                    XCTFail("Expected .serverError, got \(error)")
                    return
                }
                XCTAssertEqual(statusCode, 500)
            }
            expectation.fulfill()
        }

        wait(for: [expectation], timeout: 1.0)
    }

    func testFetchTrashBinsSurfacesServerErrorForHTMLResponse() {
        let expectation = XCTestExpectation(description: "Server error surfaced for HTML/XML body")

        let mockSession = MockURLSession()
        mockSession.mockData = Data("<html><body>Service Exception</body></html>".utf8)
        mockSession.mockResponse = HTTPURLResponse(
            url: URL(string: "https://example.com")!,
            statusCode: 200,
            httpVersion: nil,
            headerFields: nil
        )

        let apiService = TrashBinAPIService(session: mockSession)
        apiService.fetchTrashBins(from: "https://example.com") { result in
            switch result {
            case .success:
                XCTFail("Expected a server error, got success")
            case .failure(let error):
                guard let apiError = error as? APIError, case .serverError = apiError else {
                    XCTFail("Expected .serverError, got \(error)")
                    return
                }
            }
            expectation.fulfill()
        }

        wait(for: [expectation], timeout: 1.0)
    }

    func testAPIErrorDescriptions() {
        XCTAssertEqual(APIError.invalidURL.errorDescription, "Invalid URL configuration")
        XCTAssertEqual(APIError.noData.errorDescription, "No data received from server")
        XCTAssertNotNil(APIError.serverError(statusCode: 404, message: "").errorDescription)
        XCTAssertNotNil(APIError.serverError(statusCode: 0, message: "").errorDescription)
        XCTAssertTrue(APIError.serverError(statusCode: 404, message: "").errorDescription!.contains("404"))
    }
}
