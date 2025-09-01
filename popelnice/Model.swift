import Foundation
import SwiftUI

// MARK: - Main response structure
struct TrashBinResponse: Codable {
    let type: String
    let name: String
    let crs: CRS
    let features: [Feature]
}

struct CRS: Codable {
    let type: String
    let properties: CRSProperties
}

struct CRSProperties: Codable {
    let name: String
}

struct Feature: Codable, Identifiable {
    let type: String
    let properties: TrashBinProperties
    let geometry: Geometry
    let id: String
    
    // For SwiftUI's List and identification
    var uniqueId: String {
        return id
    }
}

struct Geometry: Codable {
    let type: String
    let coordinates: [Double]
}

struct TrashBinProperties: Codable {
    let ogcFid: Int
    let inventarniCislo: String
    let naplnenost1, naplnenost2, naplnenost3, naplnenost4: Int
    let naplnenost5, naplnenost6, naplnenost7: Int
    let timestampSvozu1, timestampSvozu2, timestampSvozu3: String
    let timestampSvozu4, timestampSvozu5, timestampSvozu6, timestampSvozu7: String
    let komoditaOdpadSeparovanyTid: Int
    let komodita, zkratka, barva, barvaOutline: String
    let objem: Int
    
    // Get the latest fill level
    var latestFillLevel: Int {
        return naplnenost7
    }
    
    // Check if fill level is critical (over 75%)
    var isCritical: Bool {
        return latestFillLevel > 75
    }
    
    // Get color from hex string
    var color: Color {
        Color(hex: barva)
    }
    
    // Get time series data for charts
    var timeSeriesData: [(date: Date, fillLevel: Int)] {
        let formatter = DateFormatter()
        formatter.dateFormat = "dd. M. yyyy HH:mm"
        
        var result: [(date: Date, fillLevel: Int)] = []
        
        if let date1 = formatter.date(from: timestampSvozu1) {
            result.append((date1, naplnenost1))
        }
        if let date2 = formatter.date(from: timestampSvozu2) {
            result.append((date2, naplnenost2))
        }
        if let date3 = formatter.date(from: timestampSvozu3) {
            result.append((date3, naplnenost3))
        }
        if let date4 = formatter.date(from: timestampSvozu4) {
            result.append((date4, naplnenost4))
        }
        if let date5 = formatter.date(from: timestampSvozu5) {
            result.append((date5, naplnenost5))
        }
        if let date6 = formatter.date(from: timestampSvozu6) {
            result.append((date6, naplnenost6))
        }
        if let date7 = formatter.date(from: timestampSvozu7) {
            result.append((date7, naplnenost7))
        }
        
        return result.sorted(by: { $0.date < $1.date })
    }
    
    enum CodingKeys: String, CodingKey {
        case ogcFid = "ogc_fid"
        case inventarniCislo = "inventarni_cislo"
        case naplnenost1 = "naplnenost_1"
        case naplnenost2 = "naplnenost_2"
        case naplnenost3 = "naplnenost_3"
        case naplnenost4 = "naplnenost_4"
        case naplnenost5 = "naplnenost_5"
        case naplnenost6 = "naplnenost_6"
        case naplnenost7 = "naplnenost_7"
        case timestampSvozu1 = "timestamp_svozu_1"
        case timestampSvozu2 = "timestamp_svozu_2"
        case timestampSvozu3 = "timestamp_svozu_3"
        case timestampSvozu4 = "timestamp_svozu_4"
        case timestampSvozu5 = "timestamp_svozu_5"
        case timestampSvozu6 = "timestamp_svozu_6"
        case timestampSvozu7 = "timestamp_svozu_7"
        case komoditaOdpadSeparovanyTid = "komodita_odpad_separovany_tid"
        case komodita, zkratka
        case barva, barvaOutline = "barva_outline"
        case objem
    }
}

// Extend Color to support hex values
extension Color {
    init(hex: String) {
        let hex = hex.trimmingCharacters(in: CharacterSet.alphanumerics.inverted)
        var int: UInt64 = 0
        Scanner(string: hex).scanHexInt64(&int)
        let a, r, g, b: UInt64
        switch hex.count {
        case 3: // RGB (12-bit)
            (a, r, g, b) = (255, (int >> 8) * 17, (int >> 4 & 0xF) * 17, (int & 0xF) * 17)
        case 6: // RGB (24-bit)
            (a, r, g, b) = (255, int >> 16, int >> 8 & 0xFF, int & 0xFF)
        case 8: // ARGB (32-bit)
            (a, r, g, b) = (int >> 24, int >> 16 & 0xFF, int >> 8 & 0xFF, int & 0xFF)
        default:
            (a, r, g, b) = (255, 0, 0, 0)
        }
        self.init(.sRGB, red: Double(r) / 255, green: Double(g) / 255, blue: Double(b) / 255, opacity: Double(a) / 255)
    }
}

// ViewModel for handling data fetching and processing
class TrashBinViewModel: ObservableObject {
    @Published var trashBins: [Feature] = []
    @Published var isLoading = false
    @Published var errorMessage: String?
    @Published var selectedBin: Feature?
    
    private let apiUrl = "https://webgis.mepnet.cz/services/mapserver/common/paod/gservice?typeName=odse-bar-i&service=WFS&request=GetFeature&outputFormat=json&version=1.1.0&srsName=EPSG:5514&cql_filter=DWITHIN(geom%2CPOINT(-743358.450721466%20-1051765.599410029)%2C6%2Cmeters)"
    
    init() {
        fetchData()
    }
    
    func fetchData() {
        isLoading = true
        errorMessage = nil
        
        guard let url = URL(string: apiUrl) else {
            self.errorMessage = "Invalid URL"
            self.isLoading = false
            return
        }
        
        URLSession.shared.dataTask(with: url) { [weak self] data, response, error in
            DispatchQueue.main.async {
                guard let self = self else { return }
                self.isLoading = false
                
                if let error = error {
                    self.errorMessage = "Network error: \(error.localizedDescription)"
                    return
                }
                
                guard let data = data else {
                    self.errorMessage = "No data received"
                    return
                }
                
                do {
                    let decoder = JSONDecoder()
                    let response = try decoder.decode(TrashBinResponse.self, from: data)
                    self.trashBins = response.features
                } catch {
                    self.errorMessage = "Parsing error: \(error.localizedDescription)"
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
}
