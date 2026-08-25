import XCTest
import SwiftUI
@testable import popelnice

final class PopelniceAppTests: XCTestCase {
    var viewModel: TrashBinViewModel!
    
    override func setUp() {
        super.setUp()
        viewModel = TrashBinViewModel()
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
    
    func testTrashBinPropertiesParsing() {
        // Create sample JSON for testing
        let json = """
        {
            "ogc_fid": 25558,
            "inventarni_cislo": "S0012074TPV3200SV4622",
            "naplnenost_1": 57,
            "naplnenost_2": 55,
            "naplnenost_3": 52,
            "naplnenost_4": 52,
            "naplnenost_5": 52,
            "naplnenost_6": 50,
            "naplnenost_7": 76,
            "timestamp_svozu_1": "23. 4. 2025 16:10",
            "timestamp_svozu_2": "23. 4. 2025 20:10",
            "timestamp_svozu_3": "24. 4. 2025 0:10",
            "timestamp_svozu_4": "24. 4. 2025 4:10",
            "timestamp_svozu_5": "24. 4. 2025 8:10",
            "timestamp_svozu_6": "24. 4. 2025 12:10",
            "timestamp_svozu_7": "24. 4. 2025 16:10",
            "komodita_odpad_separovany_tid": 1,
            "komodita": "Papír",
            "zkratka": "p",
            "barva": "#0000FF",
            "barva_outline": "#FFFFFF",
            "objem": 3200
        }
        """
        
        let data = json.data(using: .utf8)!
        let decoder = JSONDecoder()
        
        do {
            let properties = try decoder.decode(TrashBinProperties.self, from: data)
            
            // Test parsed values
            XCTAssertEqual(properties.komodita, "Papír")
            XCTAssertEqual(properties.objem, 3200)
            XCTAssertEqual(properties.ogcFid, 25558)
            XCTAssertEqual(properties.naplnenost7, 76)
            XCTAssertEqual(properties.barva, "#0000FF")
            
            // Test computed properties
            XCTAssertEqual(properties.latestFillLevel, 76)
            XCTAssertTrue(properties.isCritical) // Should be true as naplnenost_7 is 76 > 75
            
            // Test time series data formation
            let timeSeriesData = properties.timeSeriesData
            XCTAssertEqual(timeSeriesData.count, 7)
            
            // First entry should be from timestamp_svozu_1
            let formatter = DateFormatter()
            formatter.dateFormat = "dd. M. yyyy HH:mm"
            let expectedFirstDate = formatter.date(from: "23. 4. 2025 16:10")
            XCTAssertEqual(timeSeriesData.first?.date, expectedFirstDate)
            XCTAssertEqual(timeSeriesData.first?.fillLevel, 57)
            
        } catch {
            XCTFail("Failed to decode JSON: \(error)")
        }
    }
    
    func testTrashBinResponseParsing() {
        // Create sample JSON for testing a full response
        let json = """
        {
          "type": "FeatureCollection",
          "name": "odse-bar-i",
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
                "ogc_fid": 25558,
                "inventarni_cislo": "S0012074TPV3200SV4622",
                "naplnenost_1": 57,
                "naplnenost_2": 55,
                "naplnenost_3": 52,
                "naplnenost_4": 52,
                "naplnenost_5": 52,
                "naplnenost_6": 50,
                "naplnenost_7": 66,
                "timestamp_svozu_1": "23. 4. 2025 16:10",
                "timestamp_svozu_2": "23. 4. 2025 20:10",
                "timestamp_svozu_3": "24. 4. 2025 0:10",
                "timestamp_svozu_4": "24. 4. 2025 4:10",
                "timestamp_svozu_5": "24. 4. 2025 8:10",
                "timestamp_svozu_6": "24. 4. 2025 12:10",
                "timestamp_svozu_7": "24. 4. 2025 16:10",
                "komodita_odpad_separovany_tid": 1,
                "komodita": "Papír",
                "zkratka": "p",
                "barva": "#0000FF",
                "barva_outline": "#FFFFFF",
                "objem": 3200
              },
              "geometry": {
                "type": "Point",
                "coordinates": [-743357.675894, -1051765.3631]
              },
              "id": "odse-bar-i:25558"
            }
          ]
        }
        """
        
        let data = json.data(using: .utf8)!
        let decoder = JSONDecoder()
        
        do {
            let response = try decoder.decode(TrashBinResponse.self, from: data)
            
            // Test parsed values
            XCTAssertEqual(response.type, "FeatureCollection")
            XCTAssertEqual(response.name, "odse-bar-i")
            XCTAssertEqual(response.features.count, 1)
            
            // Test feature properties
            let feature = response.features.first!
            XCTAssertEqual(feature.id, "odse-bar-i:25558")
            XCTAssertEqual(feature.properties.komodita, "Papír")
            XCTAssertFalse(feature.properties.isCritical) // 66 < 75
            
            // Test geometry
            XCTAssertEqual(feature.geometry.type, "Point")
            XCTAssertEqual(feature.geometry.coordinates.count, 2)
            XCTAssertEqual(feature.geometry.coordinates[0], -743357.675894)
            XCTAssertEqual(feature.geometry.coordinates[1], -1051765.3631)
            
        } catch {
            XCTFail("Failed to decode JSON: \(error)")
        }
    }
    
    func testViewModelInitialState() {
        // Test initial state
        XCTAssertTrue(viewModel.isLoading) // Should start loading
        XCTAssertNil(viewModel.errorMessage)
        XCTAssertNil(viewModel.selectedBin)
        
        // Since network calls are async, we don't test their results here
    }
    
    func testViewModelSelection() {
        // Create a mock feature
        let properties = TrashBinProperties(
            ogcFid: 1,
            inventarniCislo: "test",
            naplnenost1: 10, naplnenost2: 20, naplnenost3: 30,
            naplnenost4: 40, naplnenost5: 50, naplnenost6: 60, naplnenost7: 70,
            timestampSvozu1: "23. 4. 2025 16:10",
            timestampSvozu2: "23. 4. 2025 20:10",
            timestampSvozu3: "24. 4. 2025 0:10",
            timestampSvozu4: "24. 4. 2025 4:10",
            timestampSvozu5: "24. 4. 2025 8:10",
            timestampSvozu6: "24. 4. 2025 12:10",
            timestampSvozu7: "24. 4. 2025 16:10",
            komoditaOdpadSeparovanyTid: 1,
            komodita: "Test", zkratka: "t",
            barva: "#FF0000", barvaOutline: "#FFFFFF",
            objem: 1000
        )
        
        let geometry = Geometry(type: "Point", coordinates: [0, 0])
        let testFeature = Feature(type: "Feature", properties: properties, geometry: geometry, id: "test:1")
        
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
        
        override class func canInit(with request: URLRequest) -> Bool {
            return true
        }
        
        override class func canonicalRequest(for request: URLRequest) -> URLRequest {
            return request
        }
        
        override func startLoading() {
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
                statusCode: 200,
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
        
        // Configure mock data
        let mockJson = """
        {
          "type": "FeatureCollection",
          "name": "odse-bar-i",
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
                "ogc_fid": 25558,
                "inventarni_cislo": "S0012074TPV3200SV4622",
                "naplnenost_1": 57,
                "naplnenost_2": 55,
                "naplnenost_3": 52,
                "naplnenost_4": 52,
                "naplnenost_5": 52,
                "naplnenost_6": 50,
                "naplnenost_7": 66,
                "timestamp_svozu_1": "23. 4. 2025 16:10",
                "timestamp_svozu_2": "23. 4. 2025 20:10",
                "timestamp_svozu_3": "24. 4. 2025 0:10",
                "timestamp_svozu_4": "24. 4. 2025 4:10",
                "timestamp_svozu_5": "24. 4. 2025 8:10",
                "timestamp_svozu_6": "24. 4. 2025 12:10",
                "timestamp_svozu_7": "24. 4. 2025 16:10",
                "komodita_odpad_separovany_tid": 1,
                "komodita": "Papír",
                "zkratka": "p",
                "barva": "#0000FF",
                "barva_outline": "#FFFFFF",
                "objem": 3200
              },
              "geometry": {
                "type": "Point",
                "coordinates": [-743357.675894, -1051765.3631]
              },
              "id": "odse-bar-i:25558"
            }
          ]
        }
        """
        
        MockURLProtocol.mockData = mockJson.data(using: .utf8)
        MockURLProtocol.mockError = nil
        
        // Configure URLSession with mock
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [MockURLProtocol.self]
        let mockSession = URLSession(configuration: config)
        
        // Create view model using an API service backed by the mock session, and an
        // isolated in-memory location store so it never touches UserDefaults.standard.
        let testViewModel = TrashBinViewModel(
            apiService: TrashBinAPIService(session: mockSession),
            locationStorage: LocationStorage(userDefaults: MockUserDefaults())
        )
        
        // Observer changes in published properties
        let cancellable = testViewModel.$isLoading
            .sink { isLoading in
                if !isLoading {
                    // Check if data loaded successfully
                    XCTAssertEqual(testViewModel.trashBins.count, 1)
                    XCTAssertEqual(testViewModel.trashBins.first?.properties.komodita, "Papír")
                    XCTAssertNil(testViewModel.errorMessage)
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
        MockURLProtocol.mockError = MockError()
        
        // Configure URLSession with mock
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [MockURLProtocol.self]
        let mockSession = URLSession(configuration: config)
        
        // Create view model using an API service backed by the mock session, and an
        // isolated in-memory location store so it never touches UserDefaults.standard.
        let testViewModel = TrashBinViewModel(
            apiService: TrashBinAPIService(session: mockSession),
            locationStorage: LocationStorage(userDefaults: MockUserDefaults())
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
        // Sample data for testing
        let properties1 = TrashBinProperties(
            ogcFid: 1,
            inventarniCislo: "test1",
            naplnenost1: 10, naplnenost2: 20, naplnenost3: 30,
            naplnenost4: 40, naplnenost5: 50, naplnenost6: 60, naplnenost7: 70,
            timestampSvozu1: "23. 4. 2025 16:10",
            timestampSvozu2: "23. 4. 2025 20:10",
            timestampSvozu3: "24. 4. 2025 0:10",
            timestampSvozu4: "24. 4. 2025 4:10",
            timestampSvozu5: "24. 4. 2025 8:10",
            timestampSvozu6: "24. 4. 2025 12:10",
            timestampSvozu7: "24. 4. 2025 16:10",
            komoditaOdpadSeparovanyTid: 1,
            komodita: "Papír", zkratka: "p",
            barva: "#0000FF", barvaOutline: "#FFFFFF",
            objem: 3200
        )
        
        let properties2 = TrashBinProperties(
            ogcFid: 2,
            inventarniCislo: "test2",
            naplnenost1: 15, naplnenost2: 25, naplnenost3: 35,
            naplnenost4: 45, naplnenost5: 55, naplnenost6: 65, naplnenost7: 80, // Critical level
            timestampSvozu1: "23. 4. 2025 16:10",
            timestampSvozu2: "23. 4. 2025 20:10",
            timestampSvozu3: "24. 4. 2025 0:10",
            timestampSvozu4: "24. 4. 2025 4:10",
            timestampSvozu5: "24. 4. 2025 8:10",
            timestampSvozu6: "24. 4. 2025 12:10",
            timestampSvozu7: "24. 4. 2025 16:10",
            komoditaOdpadSeparovanyTid: 3,
            komodita: "Sklo", zkratka: "s",
            barva: "#009600", barvaOutline: "#FFFFFF",
            objem: 2500
        )
        
        let geometry = Geometry(type: "Point", coordinates: [0, 0])
        
        let feature1 = Feature(type: "Feature", properties: properties1, geometry: geometry, id: "test:1")
        let feature2 = Feature(type: "Feature", properties: properties2, geometry: geometry, id: "test:2")
        
        // Create a view model with test data
        let viewModel = TrashBinViewModel()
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
