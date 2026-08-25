import Foundation
import SwiftUI
import MapKit


// MARK: - Main response structure
struct TrashBinResponse: Codable {
    let type: String
    let name: String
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
    
    /// Whether this bin represents "Multikomoditní sběr" (combined recyclables,
    /// shown as yellow containers). The city API always reports a fill level of 0%
    /// for this commodity, so `latestFillLevel`/`naplnenost*`/`timeSeriesData` should
    /// not be shown to users for these bins — use crowd-sourced `ContainerReport`s
    /// (see `ContainerReport.swift`) instead.
    var isMultikomoditniSber: Bool {
        komodita
            .folding(options: .diacriticInsensitive, locale: Locale(identifier: "cs_CZ"))
            .lowercased()
            .contains("multikomodit")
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

// MARK: - Waste collection schedule (odse-i layer)
/// Response returned by the "odse-i" WFS layer, which contains the
/// collection schedule (past/next pickup dates) for each container at a location.
struct WasteCollectionResponse: Codable {
    let type: String
    let name: String
    let features: [WasteCollectionFeature]
}

struct WasteCollectionFeature: Codable, Identifiable {
    let type: String
    let properties: WasteCollectionProperties
    let geometry: Geometry
    let id: String
}

struct WasteCollectionProperties: Codable {
    let ogcFid: Int
    let ulice: String
    let stanovisteNazev: String
    let komodita: String
    let mestskaCast: Int
    let objem: Int
    let pocet: Int
    let barva: String
    let outlineColor: String
    let cyklus: String
    let typ: String
    /// Raw comma-separated list of upcoming collection dates, e.g. "26. 08. 2026, 02. 09. 2026"
    let budVyvoz: String
    /// Raw date of the previous collection, e.g. "19. 08. 2026"
    let minulyVyvoz: String

    enum CodingKeys: String, CodingKey {
        case ogcFid = "ogc_fid"
        case ulice
        case stanovisteNazev = "stanoviste_nazev"
        case komodita
        case mestskaCast = "mestska_cast"
        case objem
        case pocet
        case barva
        case outlineColor = "outlinecolor"
        case cyklus
        case typ
        case budVyvoz = "bud_vyvoz"
        case minulyVyvoz = "minuly_vyvoz"
    }

    private static let dateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "dd. MM. yyyy"
        formatter.locale = Locale(identifier: "cs_CZ")
        formatter.timeZone = TimeZone(identifier: "Europe/Prague")
        return formatter
    }()

    /// All upcoming collection dates parsed from `budVyvoz`, sorted chronologically.
    var upcomingCollectionDates: [Date] {
        budVyvoz
            .split(separator: ",")
            .compactMap { Self.dateFormatter.date(from: $0.trimmingCharacters(in: .whitespaces)) }
            .sorted()
    }

    /// Date of the previous collection, if available.
    var lastCollectionDate: Date? {
        let trimmed = minulyVyvoz.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { return nil }
        return Self.dateFormatter.date(from: trimmed)
    }

    /// The next scheduled collection date (today or later). Falls back to the
    /// first known upcoming date if all of them are already in the past.
    var nextCollectionDate: Date? {
        let today = Calendar.current.startOfDay(for: Date())
        let dates = upcomingCollectionDates
        return dates.first(where: { $0 >= today }) ?? dates.first
    }

    /// Additional upcoming dates after the next one.
    var followingCollectionDates: [Date] {
        Array(upcomingCollectionDates.dropFirst())
    }

    var color: Color {
        Color(hex: barva)
    }
}

