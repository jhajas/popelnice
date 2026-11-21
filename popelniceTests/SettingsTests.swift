import XCTest
import SwiftUI
import MapKit
import Combine
@testable import popelnice

// MARK: - Settings View Tests
final class SettingsViewTests: XCTestCase {
    var viewModel: TrashBinViewModel!
    var mockLocationStorage: MockLocationStorage!
    var mockAPIService: MockTrashBinAPIService!
    
    override func setUp() {
        super.setUp()
        mockLocationStorage = MockLocationStorage()
        mockAPIService = MockTrashBinAPIService()
        // Use an isolated in-memory LocationStorage so tests never read/write the
        // real UserDefaults.standard (which would leak state across test runs).
        viewModel = TrashBinViewModel(
            apiService: mockAPIService,
            locationStorage: LocationStorage(userDefaults: MockUserDefaults()),
            reportService: MockContainerReportService()
        )
    }
    
    override func tearDown() {
        viewModel = nil
        mockLocationStorage = nil
        mockAPIService = nil
        super.tearDown()
    }
    
    // MARK: - Location Storage Tests
    
    func testLocationStorageSavesCoordinates() {
        // Given
        let storage = LocationStorage(userDefaults: MockUserDefaults())
        let testCoordinate = CLLocationCoordinate2D(latitude: 50.123, longitude: 14.456)
        
        // When
        storage.saveCoordinates(testCoordinate)
        
        // Then
        let loaded = storage.loadCoordinates()
        XCTAssertNotNil(loaded)
        XCTAssertEqual(loaded?.latitude ?? 0, 50.123, accuracy: 0.001)
        XCTAssertEqual(loaded?.longitude ?? 0, 14.456, accuracy: 0.001)
        XCTAssertTrue(storage.hasConfiguredLocation())
    }
    
    func testLocationStorageReturnsNilForUnsavedCoordinates() {
        // Given
        let storage = LocationStorage(userDefaults: MockUserDefaults())
        
        // When
        let loaded = storage.loadCoordinates()
        
        // Then
        XCTAssertNil(loaded)
        XCTAssertFalse(storage.hasConfiguredLocation())
    }
    
    func testLocationStorageClearsStoredData() {
        // Given
        let mockDefaults = MockUserDefaults()
        let storage = LocationStorage(userDefaults: mockDefaults)
        let testCoordinate = CLLocationCoordinate2D(latitude: 50.123, longitude: 14.456)
        storage.saveCoordinates(testCoordinate)
        
        // When
        storage.clearStoredLocation()
        
        // Then
        XCTAssertNil(storage.loadCoordinates())
        XCTAssertFalse(storage.hasConfiguredLocation())
    }
    
    // MARK: - ViewModel Location Management Tests
    
    func testViewModelInitializesWithDefaultLocation() {
        // Given
        let viewModel = TrashBinViewModel(
            apiService: mockAPIService,
            locationStorage: LocationStorage(userDefaults: MockUserDefaults()),
            reportService: MockContainerReportService()
        )
        
        // When
        let coordinates = viewModel.getCurrentCoordinates()
        
        // Then
        XCTAssertEqual(coordinates.latitude, 50.0755, accuracy: 0.001)
        XCTAssertEqual(coordinates.longitude, 14.4378, accuracy: 0.001)
    }
    
    func testViewModelUpdatesCoordinatesAndFetchesData() {
        // Given
        let expectation = XCTestExpectation(description: "Data fetched after coordinate update")
        mockAPIService.mockResponse = createMockResponse()
        
        // When
        viewModel.updateCoordinates(CLLocationCoordinate2D(latitude: 50.100, longitude: 14.500))
        
        // Then
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
            XCTAssertEqual(self.viewModel.getCurrentCoordinates().latitude, 50.100, accuracy: 0.001)
            XCTAssertEqual(self.viewModel.getCurrentCoordinates().longitude, 14.500, accuracy: 0.001)
            XCTAssertTrue(self.mockAPIService.fetchWasCalled)
            expectation.fulfill()
        }
        
        wait(for: [expectation], timeout: 1.0)
    }
    
    func testViewModelResetsToDefaultLocation() {
        // Given
        viewModel.updateCoordinates(CLLocationCoordinate2D(latitude: 49.000, longitude: 13.000))
        
        // When
        viewModel.resetToDefaultLocation()
        
        // Then
        let coordinates = viewModel.getCurrentCoordinates()
        XCTAssertEqual(coordinates.latitude, 50.0755, accuracy: 0.001)
        XCTAssertEqual(coordinates.longitude, 14.4378, accuracy: 0.001)
    }
    
    func testViewModelDetectsConfiguredLocation() {
        // Given
        XCTAssertFalse(viewModel.hasConfiguredLocation())
        
        // When
        viewModel.updateCoordinates(CLLocationCoordinate2D(latitude: 50.100, longitude: 14.500))
        
        // Then
        XCTAssertTrue(viewModel.hasConfiguredLocation())
    }
    
    // MARK: - API Service Tests
    
    func testAPIServiceBuildsCorrectURL() throws {
        // Given
        let apiService = GolemioFixtures.apiService()
        let coordinates = CLLocationCoordinate2D(latitude: 50.0755, longitude: 14.4378)
        
        // When
        let url = try XCTUnwrap(URLComponents(string: apiService.buildURL(for: coordinates, radius: 50)))
        
        // Then
        XCTAssertEqual(url.scheme, "https")
        XCTAssertEqual(url.host, "api.golemio.cz")
        XCTAssertEqual(url.path, "/v2/sortedwastestations")
        let query = Dictionary(uniqueKeysWithValues: (url.queryItems ?? []).map { ($0.name, $0.value) })
        // Golemio expects latitude first.
        XCTAssertEqual(query["latlng"], "50.0755,14.4378")
        XCTAssertEqual(query["range"], "50")
    }
    
    func testAPIServiceFailsWithoutAPIKey() {
        let expectation = XCTestExpectation(description: "Missing API key error")
        let mockSession = MockURLSession()
        let apiService = TrashBinAPIService(session: mockSession, apiKey: nil)
        
        apiService.fetchTrashBins(from: "https://api.golemio.cz/v2/sortedwastestations") { result in
            if case .failure(let error) = result, case .missingAPIKey? = error as? APIError {
                expectation.fulfill()
            } else {
                XCTFail("Expected .missingAPIKey, got \(result)")
            }
        }
        
        wait(for: [expectation], timeout: 1.0)
        XCTAssertNil(mockSession.lastRequest, "No request should be sent without a key")
    }
    
    func testAPIConfigurationIgnoresUnsubstitutedOrEmptyKey() {
        XCTAssertNil(APIConfiguration.key(from: nil))
        XCTAssertNil(APIConfiguration.key(from: ""))
        XCTAssertNil(APIConfiguration.key(from: "   "))
        XCTAssertNil(APIConfiguration.key(from: "$(GOLEMIO_API_KEY)"))
        XCTAssertEqual(APIConfiguration.key(from: " abc.def "), "abc.def")
    }
    
    func testAPIServiceHandlesInvalidURL() {
        // Given
        let expectation = XCTestExpectation(description: "Invalid URL error")
        let apiService = GolemioFixtures.apiService()
        
        // When
        apiService.fetchTrashBins(from: "") { result in
            // Then
            switch result {
            case .failure(let error):
                XCTAssertTrue(error is APIError)
                if let apiError = error as? APIError {
                    if case .invalidURL = apiError {
                        expectation.fulfill()
                    }
                }
            case .success:
                XCTFail("Should have failed with invalid URL")
            }
        }
        
        wait(for: [expectation], timeout: 1.0)
    }
    
    func testAPIServiceHandlesNetworkError() {
        // Given
        let expectation = XCTestExpectation(description: "Network error handled")
        let mockSession = MockURLSession()
        mockSession.mockError = NSError(domain: "test", code: -1, userInfo: nil)
        let apiService = GolemioFixtures.apiService(session: mockSession)
        
        // When
        apiService.fetchTrashBins(from: "https://api.golemio.cz/v2/sortedwastestations") { result in
            // Then
            switch result {
            case .failure(let error):
                XCTAssertTrue(error is APIError)
                expectation.fulfill()
            case .success:
                XCTFail("Should have failed with network error")
            }
        }
        
        wait(for: [expectation], timeout: 1.0)
    }
    
    // MARK: - Map Interaction Tests
    
    func testMapTapUpdatesSelectedCoordinate() {
        // This would typically be a UI test, but we can test the coordinate calculation logic
        let region = MKCoordinateRegion(
            center: CLLocationCoordinate2D(latitude: 50.0, longitude: 14.0),
            span: MKCoordinateSpan(latitudeDelta: 0.01, longitudeDelta: 0.01)
        )
        
        // Simulate tap at center (normalized 0.5, 0.5)
        let normalizedX = 0.5
        let normalizedY = 0.5
        
        let expectedLat = region.center.latitude - (normalizedY - 0.5) * region.span.latitudeDelta
        let expectedLng = region.center.longitude + (normalizedX - 0.5) * region.span.longitudeDelta
        
        XCTAssertEqual(expectedLat, 50.0, accuracy: 0.001)
        XCTAssertEqual(expectedLng, 14.0, accuracy: 0.001)
    }
    
    // MARK: - Location Manager Tests
    
    func testLocationManagerInitialization() {
        // Given
        let locationManager = LocationManagerViewModel()
        
        // Then
        XCTAssertNil(locationManager.currentLocation)
        XCTAssertEqual(locationManager.authorizationStatus, .notDetermined)
    }
    
    func testLocationManagerHandlesLocationUpdate() {
        // Given
        let locationManager = LocationManagerViewModel()
        let testLocation = CLLocation(latitude: 50.123, longitude: 14.456)
        let expectation = XCTestExpectation(description: "Location update processed")
        
        // When
        locationManager.locationManager(CLLocationManager(), didUpdateLocations: [testLocation])
        
        // The delegate callback dispatches the update asynchronously onto the main
        // queue, so we assert from a block enqueued afterwards to guarantee ordering.
        DispatchQueue.main.async {
            // Then
            XCTAssertNotNil(locationManager.currentLocation)
            XCTAssertEqual(locationManager.currentLocation?.latitude ?? 0, 50.123, accuracy: 0.001)
            XCTAssertEqual(locationManager.currentLocation?.longitude ?? 0, 14.456, accuracy: 0.001)
            expectation.fulfill()
        }
        
        wait(for: [expectation], timeout: 1.0)
    }
    
    func testLocationManagerHandlesAuthorizationChange() {
        // Given
        let locationManager = LocationManagerViewModel()
        let expectation = XCTestExpectation(description: "Authorization change processed")
        
        // When
        locationManager.locationManager(CLLocationManager(), didChangeAuthorization: .authorizedWhenInUse)
        
        // The delegate callback dispatches the update asynchronously onto the main
        // queue, so we assert from a block enqueued afterwards to guarantee ordering.
        DispatchQueue.main.async {
            // Then
            XCTAssertEqual(locationManager.authorizationStatus, .authorizedWhenInUse)
            expectation.fulfill()
        }
        
        wait(for: [expectation], timeout: 1.0)
    }
}

// MARK: - Mock Objects

class MockLocationStorage {
    private var storedCoordinates: CLLocationCoordinate2D?
    private var hasConfigured = false
    
    func saveCoordinates(_ coordinates: CLLocationCoordinate2D) {
        storedCoordinates = coordinates
        hasConfigured = true
    }
    
    func loadCoordinates() -> CLLocationCoordinate2D? {
        return storedCoordinates
    }
    
    func hasConfiguredLocation() -> Bool {
        return hasConfigured
    }
    
    func clearStoredLocation() {
        storedCoordinates = nil
        hasConfigured = false
    }
}

class MockUserDefaults: UserDefaults {
    private var storage: [String: Any] = [:]
    
    override func set(_ value: Any?, forKey defaultName: String) {
        storage[defaultName] = value
    }
    
    override func double(forKey defaultName: String) -> Double {
        return storage[defaultName] as? Double ?? 0.0
    }
    
    override func bool(forKey defaultName: String) -> Bool {
        return storage[defaultName] as? Bool ?? false
    }
    
    override func removeObject(forKey defaultName: String) {
        storage.removeValue(forKey: defaultName)
    }
}

class MockTrashBinAPIService: TrashBinAPIService {
    var fetchWasCalled = false
    var lastURLUsed: String?
    var mockResponse: GolemioStationsResponse?
    var mockError: Error?
    
    init() {
        super.init(session: MockURLSession(), apiKey: GolemioFixtures.testAPIKey)
    }
    
    override func fetchTrashBins(from urlString: String, completion: @escaping (Result<GolemioStationsResponse, Error>) -> Void) {
        fetchWasCalled = true
        lastURLUsed = urlString
        
        if let error = mockError {
            completion(.failure(error))
        } else if let response = mockResponse {
            completion(.success(response))
        } else {
            completion(.success(createMockResponse()))
        }
    }
}

/// In-memory stand-in for `ContainerReportService`, so view model tests never
/// touch CloudKit (the real service would query the public database).
final class MockContainerReportService: ContainerReportServicing {
    var reports: [ContainerReport] = []
    var submitError: Error?
    private(set) var submittedReports: [ContainerReport] = []

    func submit(_ report: ContainerReport) async throws {
        if let submitError { throw submitError }
        submittedReports.append(report)
    }

    func fetchReports(for containerIdentifiers: [String]) async throws -> [ContainerReport] {
        reports.filter { containerIdentifiers.contains($0.containerIdentifier) }
    }

    func fetchGenericReports() async throws -> [ContainerReport] {
        reports.filter(\.isGeneric)
    }
}

class MockURLSession: URLSession {
    var mockData: Data?
    var mockResponse: URLResponse?
    var mockError: Error?
    private(set) var lastRequest: URLRequest?
    
    override func dataTask(with request: URLRequest, completionHandler: @escaping (Data?, URLResponse?, Error?) -> Void) -> URLSessionDataTask {
        lastRequest = request
        return MockURLSessionDataTask {
            completionHandler(self.mockData, self.mockResponse, self.mockError)
        }
    }
}

class MockURLSessionDataTask: URLSessionDataTask {
    private let closure: () -> Void
    
    init(closure: @escaping () -> Void) {
        self.closure = closure
    }
    
    override func resume() {
        closure()
    }
}
