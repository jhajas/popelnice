import XCTest
import SwiftUI
import CoreLocation
@testable import popelnice

// MARK: - Waste Collection Schedule (Golemio cleaning_frequency / last_pick) Tests
final class WasteCollectionTests: XCTestCase {

    // MARK: - Mapping from Golemio

    func testCollectionSchedulesAreBuiltForEveryContainer() throws {
        let schedules = try GolemioFixtures.decodedResponse().collectionSchedules

        // Includes the unmonitored glass container (no sensor, but still collected).
        XCTAssertEqual(schedules.map(\.id), ["golemio:14156", "golemio:37223", "golemio:45999"])

        let paper = schedules[0].properties
        XCTAssertEqual(paper.ulice, "Vinohradská 1971/38")
        XCTAssertEqual(paper.stanovisteNazev, "0002/ 016")
        XCTAssertEqual(paper.komodita, "Papír")
        XCTAssertEqual(paper.objem, 2150)
        XCTAssertEqual(paper.pocet, 1)
        XCTAssertEqual(paper.cyklus, "Po, St, Pá, So, Ne")
        XCTAssertEqual(paper.typ, "2150 Reflex SV")
        XCTAssertEqual(paper.nextCollectionDate, GolemioDateParser.calendarDay("2026-11-22"))
        XCTAssertEqual(paper.lastCollectionDate, ISO8601DateFormatter().date(from: "2026-11-20T11:28:47Z"))
    }

    func testScheduleWithoutNextPickOrLastPick() throws {
        let glass = try GolemioFixtures.decodedResponse().collectionSchedules[2].properties

        XCTAssertEqual(glass.komodita, "Barevné sklo")
        XCTAssertNil(glass.nextCollectionDate)
        XCTAssertNil(glass.lastCollectionDate)
        XCTAssertEqual(glass.cyklus, "–")
        XCTAssertTrue(glass.followingCollectionDates.isEmpty)
    }

    func testFollowingCollectionDatesIsAlwaysEmpty() {
        // Golemio only reports the single next pickup.
        let properties = GolemioFixtures.makeScheduleProperties(nextPick: Date())
        XCTAssertTrue(properties.followingCollectionDates.isEmpty)
    }

    func testWasteTypeColorsDifferPerCommodity() {
        let paper = WasteType.hexColor(forTrashTypeId: 5)
        let glass = WasteType.hexColor(forTrashTypeId: 1)
        let yellow = WasteType.hexColor(forTrashTypeId: WasteType.multikomoditniSberId)
        XCTAssertEqual(paper, "#0000FF")
        XCTAssertEqual(yellow, "#FFBB19")
        XCTAssertNotEqual(paper, glass)
        // Unknown types fall back to a neutral color instead of crashing.
        XCTAssertEqual(WasteType.hexColor(forTrashTypeId: 999), WasteType.hexColor(forTrashTypeId: 0))
    }

    // MARK: - ViewModel matching

    func testScheduleInfoMatchesBinByContainerId() {
        let viewModel = TrashBinViewModel(
            apiService: MockTrashBinAPIService(),
            locationStorage: LocationStorage(userDefaults: MockUserDefaults()),
            reportService: MockContainerReportService()
        )

        let scheduleFeature = WasteCollectionFeature(
            id: "golemio:1",
            properties: GolemioFixtures.makeScheduleProperties(komodita: "Papír"),
            geometry: Geometry(type: "Point", coordinates: [0, 0])
        )
        viewModel.collectionSchedules = [scheduleFeature]

        let bin = GolemioFixtures.makeFeature(id: "golemio:1", komodita: "Papír")
        let match = viewModel.scheduleInfo(for: bin)
        XCTAssertNotNil(match)
        XCTAssertEqual(match?.properties.komodita, "Papír")

        // Another container of the same commodity must not borrow this schedule.
        let otherPaperBin = GolemioFixtures.makeFeature(id: "golemio:2", komodita: "Papír")
        XCTAssertNil(viewModel.scheduleInfo(for: otherPaperBin))
    }

    // MARK: - Networking error handling

    private func makeSession(status: Int, body: String) -> MockURLSession {
        let session = MockURLSession()
        session.mockData = Data(body.utf8)
        session.mockResponse = HTTPURLResponse(
            url: URL(string: "https://api.golemio.cz/v2/sortedwastestations")!,
            statusCode: status,
            httpVersion: nil,
            headerFields: nil
        )
        return session
    }

    func testFetchTrashBinsSurfacesServerErrorForNon2xxStatus() {
        let expectation = XCTestExpectation(description: "Server error surfaced for non-2xx status")

        let apiService = GolemioFixtures.apiService(session: makeSession(status: 500, body: "Internal Server Error"))
        apiService.fetchTrashBins(from: TrashBinAPIService.API.baseURL) { result in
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

    func testFetchTrashBinsSurfacesUnauthorizedFor401() {
        let expectation = XCTestExpectation(description: "Unauthorized surfaced for 401")

        let apiService = GolemioFixtures.apiService(session: makeSession(status: 401, body: "{\"error_message\":\"Unauthorized\"}"))
        apiService.fetchTrashBins(from: TrashBinAPIService.API.baseURL) { result in
            if case .failure(let error) = result, case .unauthorized? = error as? APIError {
                expectation.fulfill()
            } else {
                XCTFail("Expected .unauthorized, got \(result)")
            }
        }

        wait(for: [expectation], timeout: 1.0)
    }

    func testFetchTrashBinsSurfacesDecodingErrorForHTMLResponse() {
        let expectation = XCTestExpectation(description: "Decoding error surfaced for HTML body")

        let apiService = GolemioFixtures.apiService(session: makeSession(status: 200, body: "<html><body>Gateway error</body></html>"))
        apiService.fetchTrashBins(from: TrashBinAPIService.API.baseURL) { result in
            if case .failure(let error) = result, case .decodingError? = error as? APIError {
                expectation.fulfill()
            } else {
                XCTFail("Expected .decodingError, got \(result)")
            }
        }

        wait(for: [expectation], timeout: 1.0)
    }

    func testFetchTrashBinsSendsAccessTokenHeader() {
        let expectation = XCTestExpectation(description: "Request carries X-Access-Token")
        let session = makeSession(status: 200, body: GolemioFixtures.stationsJSON)

        GolemioFixtures.apiService(session: session).fetchTrashBins(from: TrashBinAPIService.API.baseURL) { result in
            if case .failure(let error) = result { XCTFail("Unexpected error \(error)") }
            expectation.fulfill()
        }

        wait(for: [expectation], timeout: 1.0)
        XCTAssertEqual(session.lastRequest?.value(forHTTPHeaderField: "X-Access-Token"), GolemioFixtures.testAPIKey)
    }

    func testAPIErrorDescriptions() {
        XCTAssertEqual(APIError.invalidURL.errorDescription, "Invalid URL configuration")
        XCTAssertEqual(APIError.noData.errorDescription, "No data received from server")
        XCTAssertNotNil(APIError.serverError(statusCode: 404, message: "").errorDescription)
        XCTAssertNotNil(APIError.serverError(statusCode: 0, message: "").errorDescription)
        XCTAssertTrue(APIError.serverError(statusCode: 404, message: "").errorDescription!.contains("404"))
        XCTAssertEqual(APIError.missingAPIKey.errorDescription, "Golemio API key is not configured")
        XCTAssertEqual(APIError.unauthorized.errorDescription, "Golemio API key was rejected")
    }
}
