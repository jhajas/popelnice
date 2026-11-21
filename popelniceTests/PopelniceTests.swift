import XCTest
import SwiftUI
@testable import popelnice

final class PopelniceAppTests: XCTestCase {
    var viewModel: TrashBinViewModel!
    
    override func setUp() {
        super.setUp()
        viewModel = TrashBinViewModel(
            apiService: MockTrashBinAPIService(),
            locationStorage: LocationStorage(userDefaults: MockUserDefaults()),
            reportService: MockContainerReportService()
        )
    }
    
    override func tearDown() {
        viewModel = nil
        super.tearDown()
    }
    
    func testColorFromHex() {
        // Test color parsing from hex
        let blueColor = Color(hex: "#0000FF")
        let greenColor = Color(hex: "#009600")
        let yellowColor = Color(hex: "#FFBB19")
        
        // We can't directly compare colors, but we can check that they're not equal
        XCTAssertNotEqual(blueColor, greenColor)
        XCTAssertNotEqual(blueColor, yellowColor)
        XCTAssertNotEqual(greenColor, yellowColor)
    }
    
    func testGolemioResponseParsing() throws {
        let response = try GolemioFixtures.decodedResponse()

        XCTAssertEqual(response.features.count, 1)
        let station = response.features[0]
        XCTAssertEqual(station.properties.id, 3155)
        XCTAssertEqual(station.properties.name, "Vinohradská 1971/38")
        XCTAssertEqual(station.properties.stationNumber, "0002/ 016")
        XCTAssertEqual(station.properties.district, "praha-2")
        XCTAssertEqual(station.properties.containers.count, 3)
        XCTAssertEqual(station.geometry.coordinates[0], 14.439124935915572, accuracy: 1e-9)
        XCTAssertEqual(station.geometry.coordinates[1], 50.07743138452639, accuracy: 1e-9)

        let paper = station.properties.containers[0]
        XCTAssertEqual(paper.identifier, 14156)
        XCTAssertEqual(paper.trashType.description, "Papír")
        XCTAssertEqual(paper.lastMeasurement?.percentCalculated, 14)
        XCTAssertEqual(paper.cleaningFrequency?.nextPick, "2026-11-22")

        // Container without a sensor or schedule still decodes.
        let glass = station.properties.containers[2]
        XCTAssertNil(glass.lastMeasurement)
        XCTAssertNil(glass.cleaningFrequency?.nextPick)
        XCTAssertNil(glass.lastPick)
    }

    func testTrashBinsIncludeOnlyContainersWithSensorReadings() throws {
        let bins = try GolemioFixtures.decodedResponse().trashBins

        XCTAssertEqual(bins.map(\.id), ["golemio:14156", "golemio:37223"])

        let paper = bins[0].properties
        XCTAssertEqual(paper.komodita, "Papír")
        XCTAssertEqual(paper.objem, 2150)
        XCTAssertEqual(paper.containerType, "2150 Reflex SV")
        XCTAssertEqual(paper.latestFillLevel, 14)
        XCTAssertFalse(paper.isCritical)
        XCTAssertEqual(paper.measuredAt, ISO8601DateFormatter().date(from: "2026-11-21T05:28:49Z"))

        // Golemio only exposes the latest reading, so the series has one point.
        XCTAssertEqual(paper.timeSeriesData.count, 1)
        XCTAssertEqual(paper.timeSeriesData.first?.fillLevel, 14)

        XCTAssertTrue(bins[1].properties.isMultikomoditniSber)
        XCTAssertTrue(bins[1].properties.isCritical) // 80 % > 75 %
    }

    func testResponseFailsToDecodeOnMalformedJSON() {
        XCTAssertThrowsError(try JSONDecoder().decode(GolemioStationsResponse.self, from: Data("{\"features\": 1}".utf8)))
    }

    func testVolumeParsingFromContainerType() {
        XCTAssertEqual(TrashBinProperties.volume(fromContainerType: "3350 Atomium Reflex SV"), 3350)
        XCTAssertEqual(TrashBinProperties.volume(fromContainerType: "240 normální HV"), 240)
        XCTAssertEqual(TrashBinProperties.volume(fromContainerType: "Reflex"), 0)
        XCTAssertEqual(TrashBinProperties.volume(fromContainerType: nil), 0)
    }

    func testDateParserHandlesFractionalAndPlainTimestamps() {
        XCTAssertNotNil(GolemioDateParser.timestamp("2026-11-21T05:28:49.000Z"))
        XCTAssertNotNil(GolemioDateParser.timestamp("2026-11-21T05:28:49Z"))
        XCTAssertNil(GolemioDateParser.timestamp("21. 11. 2026"))
        XCTAssertNil(GolemioDateParser.timestamp(nil))
    }

    func testDateParserReadsCalendarDayAsPragueMidnight() throws {
        let date = try XCTUnwrap(GolemioDateParser.calendarDay("2026-11-22"))
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try XCTUnwrap(TimeZone(identifier: "Europe/Prague"))
        let parts = calendar.dateComponents([.year, .month, .day, .hour], from: date)
        XCTAssertEqual(parts.year, 2026)
        XCTAssertEqual(parts.month, 11)
        XCTAssertEqual(parts.day, 22)
        XCTAssertEqual(parts.hour, 0)
    }

    func testViewModelInitialState() {
        // Test initial state
        XCTAssertTrue(viewModel.isLoading) // Should start loading
        XCTAssertNil(viewModel.errorMessage)
        XCTAssertNil(viewModel.selectedBin)
        
        // Since network calls are async, we don't test their results here
    }
    
    func testViewModelSelection() {
        let testFeature = GolemioFixtures.makeFeature(id: "test:1", komodita: "Test", fillLevel: 70)
        
        // Test selection
        viewModel.selectBin(testFeature)
        XCTAssertNotNil(viewModel.selectedBin)
        XCTAssertEqual(viewModel.selectedBin?.id, "test:1")
        
        // Test clearing selection
        viewModel.clearSelection()
        XCTAssertNil(viewModel.selectedBin)
    }
    
    // Mock network test using URLProtocol
    class MockURLProtocol: URLProtocol {
        static var mockData: Data?
        static var mockError: Error?
        static var mockStatusCode = 200
        static var lastRequest: URLRequest?
        
        override class func canInit(with request: URLRequest) -> Bool {
            return true
        }
        
        override class func canonicalRequest(for request: URLRequest) -> URLRequest {
            return request
        }
        
        override func startLoading() {
            MockURLProtocol.lastRequest = request
            if let error = MockURLProtocol.mockError {
                self.client?.urlProtocol(self, didFailWithError: error)
                return
            }
            
            // Per the URLProtocolClient contract, the response must be reported
            // *before* any data, otherwise the URL Loading System has no context
            // to associate the data with and silently drops it.
            let data = MockURLProtocol.mockData ?? Data()
            let response = HTTPURLResponse(
                url: self.request.url!,
                statusCode: MockURLProtocol.mockStatusCode,
                httpVersion: "HTTP/1.1",
                headerFields: nil
            )!
            
            self.client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            self.client?.urlProtocol(self, didLoad: data)
            self.client?.urlProtocolDidFinishLoading(self)
        }
        
        override func stopLoading() {}
    }
    
    func testNetworkFetchSuccess() {
        let expectation = XCTestExpectation(description: "Network fetch succeeds")
        
        MockURLProtocol.mockData = GolemioFixtures.stationsData
        MockURLProtocol.mockStatusCode = 200
        MockURLProtocol.mockError = nil
        
        // Configure URLSession with mock
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [MockURLProtocol.self]
        let mockSession = URLSession(configuration: config)
        
        // Create view model using an API service backed by the mock session, and an
        // isolated in-memory location store so it never touches UserDefaults.standard.
        let testViewModel = TrashBinViewModel(
            apiService: GolemioFixtures.apiService(session: mockSession),
            locationStorage: LocationStorage(userDefaults: MockUserDefaults()),
            reportService: MockContainerReportService()
        )
        
        // Observer changes in published properties
        let cancellable = testViewModel.$isLoading
            .sink { isLoading in
                if !isLoading {
                    // Check if data loaded successfully
                    XCTAssertEqual(testViewModel.trashBins.count, 2)
                    XCTAssertEqual(testViewModel.trashBins.first?.properties.komodita, "Papír")
                    // Schedules include the unmonitored container too.
                    XCTAssertEqual(testViewModel.collectionSchedules.count, 3)
                    XCTAssertNil(testViewModel.errorMessage)
                    // The request must authenticate with the API key header.
                    let request = MockURLProtocol.lastRequest
                    XCTAssertEqual(request?.value(forHTTPHeaderField: "X-Access-Token"), GolemioFixtures.testAPIKey)
                    XCTAssertEqual(request?.url?.host, "api.golemio.cz")
                    expectation.fulfill()
                }
            }
        
        // Note: TrashBinViewModel.init() already triggers an initial fetchData()
        // call; we rely on that single fetch here rather than calling fetchData()
        // again, to avoid racing two overlapping request/isLoading cycles.
        
        wait(for: [expectation], timeout: 5.0)
    }
    
    func testNetworkFetchError() {
        let expectation = XCTestExpectation(description: "Network fetch fails")
        
        // Configure mock error
        struct MockError: Error {}
        MockURLProtocol.mockData = nil
        MockURLProtocol.mockStatusCode = 200
        MockURLProtocol.mockError = MockError()
        
        // Configure URLSession with mock
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [MockURLProtocol.self]
        let mockSession = URLSession(configuration: config)
        
        // Create view model using an API service backed by the mock session, and an
        // isolated in-memory location store so it never touches UserDefaults.standard.
        let testViewModel = TrashBinViewModel(
            apiService: GolemioFixtures.apiService(session: mockSession),
            locationStorage: LocationStorage(userDefaults: MockUserDefaults()),
            reportService: MockContainerReportService()
        )
        
        // Observer changes in published properties
        let cancellable = testViewModel.$isLoading
            .sink { isLoading in
                if !isLoading {
                    // Check if error was properly handled
                    XCTAssertNotNil(testViewModel.errorMessage)
                    XCTAssertTrue(testViewModel.trashBins.isEmpty)
                    expectation.fulfill()
                }
            }
        
        // Note: TrashBinViewModel.init() already triggers an initial fetchData()
        // call; we rely on that single fetch here rather than calling fetchData()
        // again, to avoid racing two overlapping request/isLoading cycles.
        
        wait(for: [expectation], timeout: 5.0)
    }
}

// Mock test for UI components
@available(iOS 16.0, *)
class PopelniceAppUITests: XCTestCase {
    
    func testBarChartRendering() {
        let feature1 = GolemioFixtures.makeFeature(id: "test:1", komodita: "Papír", fillLevel: 70)
        let feature2 = GolemioFixtures.makeFeature(id: "test:2", komodita: "Sklo", trashTypeId: 1, fillLevel: 80) // Critical level
        
        // Create a view model with test data
        let viewModel = TrashBinViewModel(
            apiService: MockTrashBinAPIService(),
            locationStorage: LocationStorage(userDefaults: MockUserDefaults()),
            reportService: MockContainerReportService()
        )
        viewModel.trashBins = [feature1, feature2]
        
        // Assertions about the view model state
        XCTAssertEqual(viewModel.trashBins.count, 2)
        XCTAssertEqual(viewModel.trashBins[0].properties.komodita, "Papír")
        XCTAssertEqual(viewModel.trashBins[1].properties.komodita, "Sklo")
        
        // Check critical levels
        XCTAssertFalse(viewModel.trashBins[0].properties.isCritical) // 70% is not critical
        XCTAssertTrue(viewModel.trashBins[1].properties.isCritical) // 80% is critical (> 75%)
    }
}
