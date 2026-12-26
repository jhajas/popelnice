import Foundation
import SwiftUI
import MapKit

// MARK: - Golemio API response (wire format)
//
// Decodable mirror of `GET https://api.golemio.cz/v2/sortedwastestations`.
// Golemio returns a GeoJSON FeatureCollection of *stations* (stanoviště); each
// station holds several *containers*. Fill level (from IoT sensors) and the
// pickup schedule are both reported per container, so a single request replaces
// the two MEPNET WFS layers (`odse-bar-i` + `odse-i`) the app used before.
//
// Almost every field is optional: Golemio omits keys for containers without a
// sensor (`last_measurement`) or without a known schedule (`next_pick`), and a
// single missing key must not make the whole response fail to decode.

struct GolemioStationsResponse: Decodable {
    let features: [GolemioStation]
}

struct GolemioStation: Decodable {
    let geometry: Geometry
    let properties: GolemioStationProperties
}

struct GolemioStationProperties: Decodable {
    let id: Int
    let name: String?
    let stationNumber: String?
    let district: String?
    let isMonitored: Bool?
    let accessibility: GolemioAccessibility?
    let containers: [GolemioContainer]

    enum CodingKeys: String, CodingKey {
        case id, name, district, containers, accessibility
        case stationNumber = "station_number"
        case isMonitored = "is_monitored"
    }
}

/// Who may use the station: 1 "volně" (public), 2 "obyvatelům domu" (residents).
struct GolemioAccessibility: Decodable {
    static let residentsOnlyId = 2
    let id: Int
}

struct GolemioContainer: Decodable {
    let containerId: Int?
    let ksnkoId: Int?
    let containerType: String?
    let trashType: GolemioTrashType
    let cleaningFrequency: GolemioCleaningFrequency?
    let lastMeasurement: GolemioMeasurement?
    /// ISO 8601 UTC timestamp of the last pickup, e.g. "2026-11-20T11:28:47.000Z".
    let lastPick: String?
    let isMonitored: Bool?

    enum CodingKeys: String, CodingKey {
        case containerId = "container_id"
        case ksnkoId = "ksnko_id"
        case containerType = "container_type"
        case trashType = "trash_type"
        case cleaningFrequency = "cleaning_frequency"
        case lastMeasurement = "last_measurement"
        case lastPick = "last_pick"
        case isMonitored = "is_monitored"
    }

    /// Stable identifier for the container. Golemio uses the city's KSNKO register
    /// ID as the primary key; `container_id` is the same value today.
    var identifier: Int? { ksnkoId ?? containerId }
}

struct GolemioTrashType: Decodable {
    let id: Int
    let description: String
}

struct GolemioCleaningFrequency: Decodable {
    let frequency: Int?
    /// Czech weekday abbreviations, e.g. "Po, St, Pá".
    let pickDays: String?
    /// Next scheduled pickup as a Prague-local calendar date, e.g. "2026-11-22".
    let nextPick: String?

    enum CodingKeys: String, CodingKey {
        case frequency
        case pickDays = "pick_days"
        case nextPick = "next_pick"
    }
}

struct GolemioMeasurement: Decodable {
    let percentCalculated: Int?
    /// ISO 8601 UTC timestamp, e.g. "2026-11-21T05:28:49.000Z".
    let measuredAtUTC: String?
    /// When the sensor model predicts the container will be full (ISO 8601 UTC).
    let predictionUTC: String?

    enum CodingKeys: String, CodingKey {
        case percentCalculated = "percent_calculated"
        case measuredAtUTC = "measured_at_utc"
        case predictionUTC = "prediction_utc"
    }
}

// MARK: - Lossy decoding of external data
//
// The response is untrusted input: one malformed station or container (e.g. a
// missing `trash_type`) must not make the whole response fail to decode, so the
// arrays below are decoded element by element and bad elements are skipped.

/// Wraps an element so that a decoding failure yields `nil` instead of throwing.
private struct LossyElement<Element: Decodable>: Decodable {
    let value: Element?

    init(from decoder: Decoder) throws {
        value = try? Element(from: decoder)
    }
}

extension GolemioStationsResponse {
    private enum CodingKeys: String, CodingKey { case features }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        features = try container.decode([LossyElement<GolemioStation>].self, forKey: .features)
            .compactMap(\.value)
    }
}

extension GolemioStationProperties {
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(Int.self, forKey: .id)
        name = try container.decodeIfPresent(String.self, forKey: .name)
        stationNumber = try container.decodeIfPresent(String.self, forKey: .stationNumber)
        district = try container.decodeIfPresent(String.self, forKey: .district)
        isMonitored = try container.decodeIfPresent(Bool.self, forKey: .isMonitored)
        accessibility = try? container.decodeIfPresent(GolemioAccessibility.self, forKey: .accessibility)
        containers = (try container.decodeIfPresent([LossyElement<GolemioContainer>].self, forKey: .containers) ?? [])
            .compactMap(\.value)
    }
}

// MARK: - Golemio → app model mapping

enum GolemioDateParser {
    private static let isoWithFractional: ISO8601DateFormatter = {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter
    }()

    private static let isoPlain: ISO8601DateFormatter = {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        return formatter
    }()

    private static let calendarDate: DateFormatter = {
        let formatter = DateFormatter()
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "Europe/Prague")
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter
    }()

    /// Parses an ISO 8601 timestamp with or without fractional seconds.
    static func timestamp(_ string: String?) -> Date? {
        guard let string, !string.isEmpty else { return nil }
        return isoWithFractional.date(from: string) ?? isoPlain.date(from: string)
    }

    /// Parses a "yyyy-MM-dd" calendar date as midnight in Prague.
    static func calendarDay(_ string: String?) -> Date? {
        guard let string, !string.isEmpty else { return nil }
        return calendarDate.date(from: string)
    }
}

extension GolemioStationsResponse {
    /// Containers that have a sensor reading, as the bins shown in the fill-level UI.
    var trashBins: [Feature] {
        features.flatMap { station in
            station.properties.containers.compactMap { container in
                Feature(container: container, station: station)
            }
        }
    }

    /// Pickup schedule for every container (monitored or not).
    var collectionSchedules: [WasteCollectionFeature] {
        features.flatMap { station in
            station.properties.containers.compactMap { container in
                WasteCollectionFeature(container: container, station: station)
            }
        }
    }
}

// MARK: - App model: fill level

/// A single sensor-equipped waste container. Built from a Golemio container
/// plus its parent station (see `GolemioStationsResponse.trashBins`).
struct Feature: Identifiable {
    /// Stable ID (`"golemio:<ksnko_id>"`), also used as the CloudKit key for
    /// crowd-sourced reports (`ContainerReport.containerIdentifier`).
    let id: String
    let properties: TrashBinProperties
    let geometry: Geometry

    init(id: String, properties: TrashBinProperties, geometry: Geometry) {
        self.id = id
        self.properties = properties
        self.geometry = geometry
    }

    /// Returns `nil` for containers without an identifier or without a sensor reading.
    init?(container: GolemioContainer, station: GolemioStation) {
        guard
            let identifier = container.identifier,
            let measurement = container.lastMeasurement,
            let percent = measurement.percentCalculated
        else { return nil }

        self.id = Feature.identifier(for: identifier)
        self.geometry = station.geometry
        self.properties = TrashBinProperties(
            containerId: identifier,
            trashTypeId: container.trashType.id,
            komodita: container.trashType.description,
            containerType: container.containerType ?? "",
            objem: TrashBinProperties.volume(fromContainerType: container.containerType),
            stationName: station.properties.name ?? "",
            // Sensor-derived values can fall outside 0–100 % (overfull bins, sensor
            // glitches); clamp so charts and thresholds only see valid percentages.
            fillLevel: TrashBinProperties.clampedPercent(percent),
            measuredAt: GolemioDateParser.timestamp(measurement.measuredAtUTC),
            predictedFullAt: GolemioDateParser.timestamp(measurement.predictionUTC)
        )
    }

    static func identifier(for containerId: Int) -> String {
        "golemio:\(containerId)"
    }
}

struct Geometry: Codable {
    let type: String
    let coordinates: [Double]
}

struct TrashBinProperties {
    let containerId: Int
    /// Golemio `trash_type.id` — used to pick the container's color.
    let trashTypeId: Int
    /// Human readable waste type, e.g. "Papír", "Barevné sklo".
    let komodita: String
    /// e.g. "2150 Reflex SV"
    let containerType: String
    /// Container volume in liters (parsed from `containerType`), 0 if unknown.
    let objem: Int
    let stationName: String
    /// Latest sensor fill level, 0–100 %.
    let fillLevel: Int
    let measuredAt: Date?
    let predictedFullAt: Date?

    /// Latest fill level.
    var latestFillLevel: Int { fillLevel }

    /// Whether the fill level is critical (over 75%).
    var isCritical: Bool { latestFillLevel > 75 }

    var color: Color { Color(hex: WasteType.hexColor(forTrashTypeId: trashTypeId)) }

    /// Short label identifying a container within a station, for lists.
    var displayName: String {
        containerType.isEmpty ? "#\(containerId)" : "\(containerType) · #\(containerId)"
    }

    /// Whether this bin represents "Multikomoditní sběr" (combined recyclables,
    /// shown as yellow containers). These bins also get crowd-sourced
    /// `ContainerReport`s (see `ContainerReport.swift`).
    var isMultikomoditniSber: Bool {
        trashTypeId == WasteType.multikomoditniSberId ||
        komodita
            .folding(options: .diacriticInsensitive, locale: Locale(identifier: "cs_CZ"))
            .lowercased()
            .contains("multikomodit")
    }


    /// Clamps an untrusted percentage to 0...100.
    static func clampedPercent(_ value: Int) -> Int {
        min(max(value, 0), 100)
    }

    /// Extracts the leading liter count from a Golemio container type such as
    /// "2150 Reflex SV" or "1100 normální HV".
    static func volume(fromContainerType type: String?) -> Int {
        guard let type else { return 0 }
        return Int(type.prefix(while: \.isNumber)) ?? 0
    }
}

/// Golemio `trash_type` IDs and the colors the app uses for them
/// (matching the colors Prague's waste map uses for each commodity).
enum WasteType {
    static let multikomoditniSberId = 9

    static func hexColor(forTrashTypeId id: Int) -> String {
        switch id {
        case 1: return "#009600" // Barevné sklo
        case 2: return "#FF0000" // Elektrozařízení
        case 3: return "#4C7C87" // Kovy
        case 5: return "#0000FF" // Papír
        case 7: return "#DCFFDC" // Čiré sklo
        case 8: return "#C002D1" // Jedlé tuky a oleje
        case 9: return "#FFBB19" // Multikomoditní sběr
        default: return "#8E8E93" // neznámý / other
        }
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

// MARK: - App model: collection schedule

/// Pickup schedule for one container.
struct WasteCollectionFeature: Identifiable {
    /// Same value as the matching `Feature.id`.
    let id: String
    let properties: WasteCollectionProperties
    let geometry: Geometry

    init(id: String, properties: WasteCollectionProperties, geometry: Geometry) {
        self.id = id
        self.properties = properties
        self.geometry = geometry
    }

    init?(container: GolemioContainer, station: GolemioStation) {
        guard let identifier = container.identifier else { return nil }
        self.id = Feature.identifier(for: identifier)
        self.geometry = station.geometry
        self.properties = WasteCollectionProperties(
            ulice: station.properties.name ?? "",
            stanovisteNazev: station.properties.stationNumber ?? "",
            komodita: container.trashType.description,
            trashTypeId: container.trashType.id,
            objem: TrashBinProperties.volume(fromContainerType: container.containerType),
            pocet: 1,
            cyklus: container.cleaningFrequency?.pickDays ?? "–",
            typ: container.containerType ?? "",
            nextPick: GolemioDateParser.calendarDay(container.cleaningFrequency?.nextPick),
            lastPick: GolemioDateParser.timestamp(container.lastPick)
        )
    }
}

struct WasteCollectionProperties {
    /// Station address, e.g. "Vinohradská 1971/38".
    let ulice: String
    /// Station number, e.g. "0002/ 016".
    let stanovisteNazev: String
    let komodita: String
    let trashTypeId: Int
    let objem: Int
    let pocet: Int
    /// Pickup weekdays, e.g. "Po, St, Pá".
    let cyklus: String
    let typ: String
    let nextPick: Date?
    let lastPick: Date?

    /// The next scheduled collection date.
    var nextCollectionDate: Date? { nextPick }

    /// Date of the previous collection, if known.
    var lastCollectionDate: Date? { lastPick }

    /// Golemio only reports the single next pickup, so there are no further dates.
    var followingCollectionDates: [Date] { [] }

    var color: Color { Color(hex: WasteType.hexColor(forTrashTypeId: trashTypeId)) }
}
