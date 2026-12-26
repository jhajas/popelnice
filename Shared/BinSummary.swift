import Foundation

// MARK: - Compact per-container summary
//
// A flattened, glanceable view of one container at a station, used by the
// Apple Watch app. Unlike `Feature` (sensor-equipped containers only), it is
// built for *every* container Golemio returns, because plastic containers
// without a sensor are exactly the ones users should be able to report on.

struct BinSummary: Identifiable, Equatable {
    /// Same `"golemio:<ksnko_id>"` value as `Feature.id`, so crowd-sourced
    /// `ContainerReport`s are shared between the iPhone and the watch.
    let id: String
    let trashTypeId: Int
    let komodita: String
    let stationName: String
    /// Latest sensor reading, `nil` when the container has no sensor.
    let sensorFillLevel: Int?
    let measuredAt: Date?
    let nextPick: Date?
    /// Latest valid crowd-sourced report for this container, if any.
    var latestReport: ContainerReport?

    /// Plastic waste goes into the yellow containers: either the classic
    /// "Plast" ones or "Multikomoditní sběr" (plastic + cartons + metal).
    var isPlastic: Bool { WasteType.isPlastic(trashTypeId: trashTypeId) }

    /// Commodity name short enough for a watch row ("Multikomoditní sběr"
    /// doesn't fit on one line).
    var shortName: String {
        trashTypeId == WasteType.multikomoditniSberId ? "Multikomodita" : komodita
    }

    /// The value to show to the user and where it came from.
    ///
    /// - "Multikomoditní sběr": the city always reports 0 %, so only reports count.
    /// - Other plastic containers: whichever of report/sensor is more recent.
    /// - Everything else: the sensor reading.
    var displayedFill: DisplayedFill? {
        let sensor = sensorFillLevel.map { DisplayedFill(level: $0, date: measuredAt, source: .sensor) }
        let report = latestReport.map { DisplayedFill(level: $0.fillLevel, date: $0.reportedAt, source: .community) }

        if trashTypeId == WasteType.multikomoditniSberId { return report }
        guard isPlastic, let report else { return sensor }
        guard let sensor, let sensorDate = sensor.date else { return report }
        return (report.date ?? .distantPast) >= sensorDate ? report : sensor
    }

    struct DisplayedFill: Equatable {
        enum Source: Equatable { case sensor, community }
        let level: Int
        let date: Date?
        let source: Source
    }
}

extension WasteType {
    static let plastId = 6

    static func isPlastic(trashTypeId id: Int) -> Bool {
        id == plastId || id == multikomoditniSberId
    }
}

// MARK: - Building summaries

extension GolemioStationsResponse {
    /// One `BinSummary` per container with an identifier, plastic containers
    /// first, then the rest sorted from fullest to emptiest.
    func binSummaries(reports: [String: ContainerReport] = [:]) -> [BinSummary] {
        let summaries = features.flatMap { station in
            station.properties.containers.compactMap { container -> BinSummary? in
                guard let identifier = container.identifier else { return nil }
                let id = Feature.identifier(for: identifier)
                let measurement = container.lastMeasurement
                return BinSummary(
                    id: id,
                    trashTypeId: container.trashType.id,
                    komodita: container.trashType.description,
                    stationName: station.properties.name ?? "",
                    sensorFillLevel: measurement?.percentCalculated.map(TrashBinProperties.clampedPercent),
                    measuredAt: GolemioDateParser.timestamp(measurement?.measuredAtUTC),
                    nextPick: GolemioDateParser.calendarDay(container.cleaningFrequency?.nextPick),
                    latestReport: reports[id]
                )
            }
        }
        return BinSummary.sorted(summaries)
    }
}

extension BinSummary {
    /// Plastic first (so reporting is one tap away), then by displayed fill
    /// level descending, then by name for a stable order.
    static func sorted(_ summaries: [BinSummary]) -> [BinSummary] {
        summaries.sorted { lhs, rhs in
            if lhs.isPlastic != rhs.isPlastic { return lhs.isPlastic }
            let lhsLevel = lhs.displayedFill?.level ?? -1
            let rhsLevel = rhs.displayedFill?.level ?? -1
            if lhsLevel != rhsLevel { return lhsLevel > rhsLevel }
            if lhs.komodita != rhs.komodita { return lhs.komodita < rhs.komodita }
            return lhs.id < rhs.id
        }
    }

    /// Keeps only the newest valid report per container whose ID is in `ids`.
    static func latestReports(_ reports: [ContainerReport], for ids: Set<String>) -> [String: ContainerReport] {
        reports
            .filter { $0.isValid() && !$0.isGeneric && ids.contains($0.containerIdentifier) }
            .reduce(into: [String: ContainerReport]()) { result, report in
                if let existing = result[report.containerIdentifier], existing.reportedAt >= report.reportedAt { return }
                result[report.containerIdentifier] = report
            }
    }

    /// Quick-report choices offered on the watch (one tap each).
    static let quickReportLevels = [0, 25, 50, 75, 100]
}
