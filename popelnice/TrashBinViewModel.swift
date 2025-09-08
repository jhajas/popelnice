import Foundation
import SwiftUI
import MapKit

// ViewModel for handling data fetching and processing
class TrashBinViewModel: ObservableObject {
    @Published var trashBins: [Feature] = []
    @Published var isLoading = false
    @Published var errorMessage: String?
    @Published var selectedBin: Feature?
    
    private let baseApiUrl = "https://webgis.mepnet.cz/services/mapserver/common/paod/gservice?typeName=odse-bar-i&service=WFS&request=GetFeature&outputFormat=json&version=1.1.0&srsName=EPSG:4326&cql_filter=DWITHIN(geom%2CPOINT("
    private let urlSuffix = ")%2C50%2Cmeters)"
    
    // Default coordinates (Prague)
    @Published private var currentCoordinates = CLLocationCoordinate2D(latitude: 50.0755, longitude: 14.4378)
    
    // UserDefaults keys
    private let latitudeKey = "saved_latitude"
    private let longitudeKey = "saved_longitude"
    
    init() {
        loadSavedCoordinates()
        fetchData()
    }
    
    private func loadSavedCoordinates() {
        let latitude = UserDefaults.standard.double(forKey: latitudeKey)
        let longitude = UserDefaults.standard.double(forKey: longitudeKey)
        
        // Check if coordinates were previously saved (default values are 0.0)
        if latitude != 0.0 && longitude != 0.0 {
            currentCoordinates = CLLocationCoordinate2D(latitude: latitude, longitude: longitude)
        }
    }
    
    private func saveCoordinates() {
        UserDefaults.standard.set(currentCoordinates.latitude, forKey: latitudeKey)
        UserDefaults.standard.set(currentCoordinates.longitude, forKey: longitudeKey)
        UserDefaults.standard.set(true, forKey: "has_configured_location")
    }
    
    func hasConfiguredLocation() -> Bool {
        return UserDefaults.standard.bool(forKey: "has_configured_location")
    }
    
    func getCurrentCoordinates() -> CLLocationCoordinate2D {
        return currentCoordinates
    }
    
    func updateCoordinates(_ newCoordinates: CLLocationCoordinate2D) {
        currentCoordinates = newCoordinates
        saveCoordinates()
        fetchData() // Automatically fetch new data with updated coordinates
    }
    
    private func buildApiUrl() -> String {
        // Use WGS84 coordinates directly - no conversion needed!
        let coordinatesString = "\(currentCoordinates.longitude)%20\(currentCoordinates.latitude)"
        return baseApiUrl + coordinatesString + urlSuffix
    }
    
    func fetchData() {
        isLoading = true
        errorMessage = nil
        
        let apiUrl = buildApiUrl()
        
        // Debug: Print the API URL being used
        print("🔗 API URL: \(apiUrl)")
        
        guard let url = URL(string: apiUrl) else {
            self.errorMessage = "Invalid URL"
            self.isLoading = false
            print("❌ Invalid URL")
            return
        }
        
        URLSession.shared.dataTask(with: url) { [weak self] data, response, error in
            DispatchQueue.main.async {
                guard let self = self else { return }
                self.isLoading = false
                
                if let error = error {
                    self.errorMessage = "Network error: \(error.localizedDescription)"
                    print("❌ Network error: \(error.localizedDescription)")
                    return
                }
                
                // Debug: Print HTTP response details
                if let httpResponse = response as? HTTPURLResponse {
                    print("📡 HTTP Status Code: \(httpResponse.statusCode)")
                    print("📡 Response Headers: \(httpResponse.allHeaderFields)")
                }
                
                guard let data = data else {
                    self.errorMessage = "No data received"
                    print("❌ No data received")
                    return
                }
                
                // Debug: Print raw data information
                print("📦 Data received: \(data.count) bytes")
                
                // Debug: Print raw JSON string
                if let jsonString = String(data: data, encoding: .utf8) {
                    print("📄 Raw JSON Response:")
                    // Print first 1000 characters to avoid console overflow
                    let preview = jsonString.prefix(1000)
                    print(preview)
                    if jsonString.count > 1000 {
                        print("... (truncated, total: \(jsonString.count) characters)")
                    }
                }
                
                do {
                    let decoder = JSONDecoder()
                    let response = try decoder.decode(TrashBinResponse.self, from: data)
                    self.trashBins = response.features
                    
                } catch {
                    self.errorMessage = "Parsing error: \(error.localizedDescription)"
                    
                    // Debug: More detailed error information
                    if let decodingError = error as? DecodingError {
                        switch decodingError {
                        case .dataCorrupted(let context):
                            print("❌ Data corrupted: \(context)")
                        case .keyNotFound(let key, let context):
                            print("❌ Key '\(key)' not found: \(context.debugDescription)")
                            print("❌ Coding path: \(context.codingPath)")
                        case .typeMismatch(let type, let context):
                            print("❌ Type mismatch for type \(type): \(context.debugDescription)")
                            print("❌ Coding path: \(context.codingPath)")
                        case .valueNotFound(let type, let context):
                            print("❌ Value not found for type \(type): \(context.debugDescription)")
                            print("❌ Coding path: \(context.codingPath)")
                        @unknown default:
                            print("❌ Unknown decoding error")
                        }
                    }
                }
            }
        }.resume()
    }
    
    func selectBin(_ bin: Feature) {
        self.selectedBin = bin
    }
    
    func clearSelection() {
        self.selectedBin = nil
    }
    
    // Debug method to get current API URL
    func getCurrentApiUrl() -> String {
        return buildApiUrl()
    }
}
