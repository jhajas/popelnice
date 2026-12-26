import XCTest
import CloudKit
import Combine
@testable import popelnice

/// Tests for security hardening: API key scoping, redirect handling, validation of
/// untrusted API data and of crowd-sourced reports from CloudKit's public database.
final class SecurityTests: XCTestCase {

    // MARK: - API key is only sent to HTTPS api.golemio.cz

    func testIsAllowedAPIURLAcceptsOnlyHTTPSGolemioHost() {
        XCTAssertTrue(TrashBinAPIService.isAllowedAPIURL(URL(string: "https://api.golemio.cz/v2/sortedwastestations?latlng=1,2")))
        XCTAssertTrue(TrashBinAPIService.isAllowedAPIURL(URL(string: "https://API.golemio.cz/v2/x")))

        XCTAssertFalse(TrashBinAPIService.isAllowedAPIURL(nil))
        XCTAssertFalse(TrashBinAPIService.isAllowedAPIURL(URL(string: "http://api.golemio.cz/v2/x")))
        XCTAssertFalse(TrashBinAPIService.isAllowedAPIURL(URL(string: "https://evil.example.com/v2/x")))
        XCTAssertFalse(TrashBinAPIService.isAllowedAPIURL(URL(string: "https://api.golemio.cz.evil.example.com/")))
        XCTAssertFalse(TrashBinAPIService.isAllowedAPIURL(URL(string: "https://api.golemio.cz:8443/v2/x")))
    }

    func testRequestToForeignHostIsRejectedWithoutSendingKey() {
        let expectation = XCTestExpectation(description: "Foreign host rejected")
        let session = MockURLSession()
        let apiService = GolemioFixtures.apiService(session: session)

        apiService.fetchTrashBins(from: "https://evil.example.com/v2/sortedwastestations") { result in
            if case .failure(let error) = result, case .invalidURL? = error as? APIError {
                expectation.fulfill()
            } else {
                XCTFail("Expected .invalidURL, got \(result)")
            }
        }

        wait(for: [expectation], timeout: 1.0)
        XCTAssertNil(session.lastRequest, "No request (and no X-Access-Token) may be sent to another host")
    }

    func testRedirectGuardBlocksCrossHostRedirect() {
        let redirectGuard = GolemioRedirectGuard()
        // Created but never resumed, so no network traffic happens.
        let task = URLSession.shared.dataTask(with: URL(string: "https://api.golemio.cz/v2/sortedwastestations")!)
        let response = HTTPURLResponse(url: URL(string: "https://api.golemio.cz/v2/sortedwastestations")!, statusCode: 302, httpVersion: nil, headerFields: nil)!
        var redirected = URLRequest(url: URL(string: "https://evil.example.com/collect")!)
        redirected.setValue(GolemioFixtures.testAPIKey, forHTTPHeaderField: TrashBinAPIService.API.accessTokenHeader)

        var result: URLRequest? = URLRequest(url: URL(string: "https://placeholder.invalid")!)
        redirectGuard.urlSession(URLSession.shared, task: task, willPerformHTTPRedirection: response, newRequest: redirected) { result = $0 }
        XCTAssertNil(result, "Redirect to another host must be refused")
    }

    func testRedirectGuardAllowsSameHostHTTPSRedirect() {
        let redirectGuard = GolemioRedirectGuard()
        let task = URLSession.shared.dataTask(with: URL(string: "https://api.golemio.cz/v2/sortedwastestations")!)
        let response = HTTPURLResponse(url: URL(string: "https://api.golemio.cz/v2/sortedwastestations")!, statusCode: 301, httpVersion: nil, headerFields: nil)!
        let redirected = URLRequest(url: URL(string: "https://api.golemio.cz/v2/sortedwastestations/")!)

        var result: URLRequest?
        redirectGuard.urlSession(URLSession.shared, task: task, willPerformHTTPRedirection: response, newRequest: redirected) { result = $0 }
        XCTAssertEqual(result?.url, redirected.url)
    }

    func testDefaultSessionDoesNotCacheAndGuardsRedirects() {
        let session = TrashBinAPIService.defaultSession
        XCTAssertNil(session.configuration.urlCache)
        XCTAssertFalse(session.configuration.httpShouldSetCookies)
        XCTAssertTrue(session.delegate is GolemioRedirectGuard)
    }

    func testServerErrorBodyIsNotShownToUser() {
        let error = APIError.serverError(statusCode: 500, message: "<html>stack trace internal-detail</html>")
        XCTAssertFalse(error.errorDescription?.contains("internal-detail") ?? true)
    }

    // MARK: - Untrusted Golemio data

    func testOutOfRangeSensorPercentIsClamped() throws {
        let json = GolemioFixtures.stationsJSON
            .replacingOccurrences(of: "\"percent_calculated\": 14", with: "\"percent_calculated\": 250")
            .replacingOccurrences(of: "\"percent_calculated\": 80", with: "\"percent_calculated\": -30")
        let response = try JSONDecoder().decode(GolemioStationsResponse.self, from: Data(json.utf8))
        let levels = Dictionary(uniqueKeysWithValues: response.trashBins.map { ($0.id, $0.properties.fillLevel) })
        XCTAssertEqual(levels["golemio:14156"], 100)
        XCTAssertEqual(levels["golemio:37223"], 0)
    }

    func testMalformedContainerIsSkippedInsteadOfFailingWholeResponse() throws {
        // Drop the required `trash_type` from the Papír container only.
        let json = GolemioFixtures.stationsJSON
            .replacingOccurrences(of: "\"trash_type\": { \"description\": \"Papír\", \"id\": 5 },", with: "")
        let response = try JSONDecoder().decode(GolemioStationsResponse.self, from: Data(json.utf8))
        XCTAssertEqual(response.features.count, 1)
        XCTAssertEqual(response.collectionSchedules.map(\.id).sorted(), ["golemio:37223", "golemio:45999"])
    }

    func testMalformedStationIsSkipped() throws {
        let json = """
        { "type": "FeatureCollection", "features": [ { "type": "Feature", "properties": {} } ] }
        """
        let response = try JSONDecoder().decode(GolemioStationsResponse.self, from: Data(json.utf8))
        XCTAssertTrue(response.features.isEmpty)
    }

    // MARK: - Crowd-sourced report validation

    private func makeRecord(
        containerIdentifier: String = "golemio:1",
        cisloPopisne: String? = nil,
        fillLevel: Int = 50,
        reportedAt: Date = Date(timeIntervalSince1970: 1_735_000_000),
        isGeneric: Bool = false
    ) -> CKRecord {
        ContainerReport(
            id: nil,
            containerIdentifier: containerIdentifier,
            cisloPopisne: cisloPopisne,
            fillLevel: fillLevel,
            reportedAt: reportedAt,
            isGeneric: isGeneric
        ).makeRecord()
    }

    func testRecordWithOutOfRangeFillLevelIsRejected() {
        XCTAssertNil(ContainerReport(record: makeRecord(fillLevel: 101)))
        XCTAssertNil(ContainerReport(record: makeRecord(fillLevel: -1)))
        XCTAssertNotNil(ContainerReport(record: makeRecord(fillLevel: 100)))
    }

    func testFutureDatedRecordIsRejected() {
        XCTAssertNil(ContainerReport(record: makeRecord(reportedAt: Date().addingTimeInterval(24 * 3600))))
    }

    func testRecordWithBadIdentifierIsRejected() {
        XCTAssertNil(ContainerReport(record: makeRecord(containerIdentifier: String(repeating: "a", count: 65))))
        XCTAssertNil(ContainerReport(record: makeRecord(containerIdentifier: "golemio:1\u{202E}")))
        XCTAssertNil(ContainerReport(record: makeRecord(containerIdentifier: "")))
    }

    func testGenericRecordMustBeConsistent() {
        // Valid.
        XCTAssertNotNil(ContainerReport(record: makeRecord(containerIdentifier: "generic:1234/5", cisloPopisne: "1234/5", isGeneric: true)))
        // Identifier doesn't match číslo popisné.
        XCTAssertNil(ContainerReport(record: makeRecord(containerIdentifier: "generic:1", cisloPopisne: "1234/5", isGeneric: true)))
        // Invalid characters / too long.
        XCTAssertNil(ContainerReport(record: makeRecord(containerIdentifier: "generic:<b>1</b>", cisloPopisne: "<b>1</b>", isGeneric: true)))
        let long = String(repeating: "1", count: 17)
        XCTAssertNil(ContainerReport(record: makeRecord(containerIdentifier: "generic:\(long)", cisloPopisne: long, isGeneric: true)))
        // Missing číslo popisné.
        XCTAssertNil(ContainerReport(record: makeRecord(containerIdentifier: "generic:1", isGeneric: true)))
        // Non-generic report pretending to be generic.
        XCTAssertNil(ContainerReport(record: makeRecord(containerIdentifier: "generic:1", isGeneric: false)))
    }

    func testNormalizedCisloPopisne() {
        XCTAssertEqual(ContainerReport.normalizedCisloPopisne("  1234/5 "), "1234/5")
        XCTAssertEqual(ContainerReport.normalizedCisloPopisne("12a-3"), "12a-3")
        XCTAssertNil(ContainerReport.normalizedCisloPopisne(""))
        XCTAssertNil(ContainerReport.normalizedCisloPopisne("abc"), "Must contain a digit")
        XCTAssertNil(ContainerReport.normalizedCisloPopisne("12<script>"))
        XCTAssertNil(ContainerReport.normalizedCisloPopisne("12\n34"))
        XCTAssertNil(ContainerReport.normalizedCisloPopisne("١٢٣"), "Only ASCII digits")
        XCTAssertNil(ContainerReport.normalizedCisloPopisne(String(repeating: "9", count: 17)))
    }

    func testCloudKitErrorDetailsAreNotShownToUser() {
        let ckError = NSError(domain: CKError.errorDomain, code: CKError.Code.permissionFailure.rawValue, userInfo: [
            NSLocalizedDescriptionKey: "Permission Failure (10/2007); server message = internal-detail; uuid = 123"
        ])
        let message = ContainerReportError.saveFailed(ckError).errorDescription ?? ""
        XCTAssertFalse(message.contains("internal-detail"))
        XCTAssertFalse(message.isEmpty)

        let fetchMessage = ContainerReportError.fetchFailed(ckError).errorDescription ?? ""
        XCTAssertFalse(fetchMessage.contains("internal-detail"))
    }

    // MARK: - View model submit/read paths

    private func makeViewModel(reportService: MockContainerReportService) -> TrashBinViewModel {
        TrashBinViewModel(
            apiService: MockTrashBinAPIService(),
            locationStorage: LocationStorage(userDefaults: MockUserDefaults()),
            reportService: reportService
        )
    }

    @MainActor
    func testSubmitReportRejectsOutOfRangeFillLevel() async {
        let service = MockContainerReportService()
        let viewModel = makeViewModel(reportService: service)
        let bin = GolemioFixtures.makeFeature(id: "golemio:1", komodita: "Multikomoditní sběr", trashTypeId: 9)

        let success = await viewModel.submitReport(fillLevel: 150, for: bin)

        XCTAssertFalse(success)
        XCTAssertNotNil(viewModel.reportError)
        XCTAssertTrue(service.submittedReports.isEmpty)
    }

    @MainActor
    func testAddGenericBinRejectsInvalidCisloPopisne() async {
        let service = MockContainerReportService()
        let viewModel = makeViewModel(reportService: service)

        let success = await viewModel.addGenericBin(cisloPopisne: "<script>alert(1)</script>", fillLevel: 50)

        XCTAssertFalse(success)
        XCTAssertNotNil(viewModel.reportError)
        XCTAssertTrue(service.submittedReports.isEmpty)
    }

    @MainActor
    func testAddGenericBinTrimsAndSubmitsValidCisloPopisne() async {
        let service = MockContainerReportService()
        let viewModel = makeViewModel(reportService: service)

        let success = await viewModel.addGenericBin(cisloPopisne: " 1234/5 ", fillLevel: 40)

        XCTAssertTrue(success)
        XCTAssertEqual(service.submittedReports.first?.cisloPopisne, "1234/5")
        XCTAssertEqual(service.submittedReports.first?.containerIdentifier, "generic:1234/5")
    }

    @MainActor
    func testInvalidReportsFromPublicDatabaseAreIgnored() async {
        let service = MockContainerReportService()
        let now = Date()
        // The view model's default location (fresh `MockUserDefaults`).
        let here = GeoPoint(latitude: 50.0755, longitude: 14.4378)
        service.reports = [
            // Valid.
            ContainerReport(id: "a", containerIdentifier: "generic:1", cisloPopisne: "1", fillLevel: 30, reportedAt: now.addingTimeInterval(-60), isGeneric: true, location: here),
            // Future-dated report trying to stay "latest" forever.
            ContainerReport(id: "b", containerIdentifier: "generic:1", cisloPopisne: "1", fillLevel: 100, reportedAt: now.addingTimeInterval(365 * 24 * 3600), isGeneric: true, location: here),
            // Out-of-range fill level.
            ContainerReport(id: "c", containerIdentifier: "generic:2", cisloPopisne: "2", fillLevel: 9999, reportedAt: now, isGeneric: true, location: here),
        ]
        let viewModel = makeViewModel(reportService: service)

        let loaded = expectation(description: "Generic bins loaded")
        let cancellable = viewModel.$genericBins.dropFirst().sink { bins in
            if !bins.isEmpty { loaded.fulfill() }
        }
        await fulfillment(of: [loaded], timeout: 2.0)
        cancellable.cancel()

        XCTAssertEqual(viewModel.genericBins.compactMap(\.id), ["a"])
        XCTAssertEqual(viewModel.genericBins.first?.fillLevel, 30)
    }
}
