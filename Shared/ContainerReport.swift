import Foundation
import CloudKit
import CoreLocation

/// A single crowd-sourced fill-level report shared between all users of the app via
/// CloudKit's public database.
///
/// Used for two purposes:
/// 1. Reporting real fill levels for "Multikomoditní sběr" (yellow) containers, whose
///    fill level always comes back as 0% from the city API and therefore isn't shown
///    to users as-is (see `TrashBinProperties.isMultikomoditniSber`).
/// 2. Reporting fill levels for generic containers that aren't part of the city API at
///    all, identified only by their "číslo popisné" (building registration number).
struct ContainerReport: Identifiable, Equatable {
    /// CloudKit record name; `nil` for a report that hasn't been saved yet.
    var id: String?
    /// Stable identifier of the container this report is about.
    /// - For API-tracked (multikomoditní) bins: the underlying `Feature.id`.
    /// - For generic bins: `ContainerReport.genericIdentifier(for:)`.
    let containerIdentifier: String
    /// "Číslo popisné" (building registration number), only set for generic bins.
    let cisloPopisne: String?
    /// Reported fill level, 0...100.
    let fillLevel: Int
    /// When the report was submitted.
    let reportedAt: Date
    /// Whether this report is for a generic (non-API) bin rather than a multikomoditní one.
    let isGeneric: Bool
    /// Where the bin is. Required for generic bins: "číslo popisné" is only
    /// unique within a cadastral area, so the location is what ties a report
    /// to the right building and lets the app show only nearby bins.
    var location: GeoPoint? = nil

    /// Builds the stable `containerIdentifier` used for a generic bin with the given
    /// "číslo popisné".
    static func genericIdentifier(for cisloPopisne: String) -> String {
        "\(genericPrefix)\(cisloPopisne)"
    }

    static let genericPrefix = "generic:"

    /// Generic bins are shown when they were reported within this distance of
    /// the location selected in the app.
    static let genericBinRadiusMeters: CLLocationDistance = 100
}

/// A latitude/longitude pair (`CLLocationCoordinate2D` isn't `Equatable`).
struct GeoPoint: Equatable {
    let latitude: Double
    let longitude: Double

    init(latitude: Double, longitude: Double) {
        self.latitude = latitude
        self.longitude = longitude
    }

    init(_ coordinate: CLLocationCoordinate2D) {
        self.init(latitude: coordinate.latitude, longitude: coordinate.longitude)
    }

    var clLocation: CLLocation { CLLocation(latitude: latitude, longitude: longitude) }

    /// Distance in meters to `coordinate`.
    func distance(to coordinate: CLLocationCoordinate2D) -> CLLocationDistance {
        clLocation.distance(from: CLLocation(latitude: coordinate.latitude, longitude: coordinate.longitude))
    }

    /// Finite and roughly within Czechia (the app only covers Prague).
    var isPlausible: Bool {
        (48.0...51.5).contains(latitude) && (12.0...19.0).contains(longitude)
    }
}

// MARK: - Validation
//
// Reports live in CloudKit's *public* database: any signed-in iCloud user can
// create records with arbitrary field values (bypassing this app entirely), so
// every value is validated both before submitting and after reading.

extension ContainerReport {
    static let fillLevelRange = 0...100
    static let maxCisloPopisneLength = 16
    static let maxContainerIdentifierLength = 64
    /// Clock skew tolerated before a report is considered future-dated. A
    /// future-dated report would otherwise stay the "latest" one forever.
    static let maxFutureSkew: TimeInterval = 10 * 60

    private static let cisloPopisneCharacters = CharacterSet(charactersIn: "0123456789abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ/- ")
    private static let containerIdentifierCharacters = CharacterSet(charactersIn: "0123456789abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ:_-")

    static func isValidFillLevel(_ value: Int) -> Bool {
        fillLevelRange.contains(value)
    }

    /// Returns the trimmed "číslo popisné" if it is acceptable (1–16 ASCII
    /// letters/digits, "/", "-" or spaces, containing at least one digit), or
    /// `nil` otherwise.
    static func normalizedCisloPopisne(_ raw: String) -> String? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              trimmed.count <= maxCisloPopisneLength,
              trimmed.unicodeScalars.allSatisfy(cisloPopisneCharacters.contains),
              trimmed.unicodeScalars.contains(where: CharacterSet.decimalDigits.contains)
        else { return nil }
        return trimmed
    }

    /// Whether all fields hold sane values. Used for both outgoing reports and
    /// records read back from the public database.
    func isValid(now: Date = Date()) -> Bool {
        guard Self.isValidFillLevel(fillLevel),
              reportedAt <= now.addingTimeInterval(Self.maxFutureSkew),
              !containerIdentifier.isEmpty,
              containerIdentifier.count <= Self.maxContainerIdentifierLength,
              location?.isPlausible ?? true
        else { return false }

        if isGeneric {
            // Generic bins: identifier must be exactly "generic:<valid číslo popisné>".
            guard let cisloPopisne,
                  Self.normalizedCisloPopisne(cisloPopisne) == cisloPopisne,
                  containerIdentifier == Self.genericIdentifier(for: cisloPopisne)
            else { return false }
            return true
        }
        return cisloPopisne == nil
            && !containerIdentifier.hasPrefix(Self.genericPrefix)
            && containerIdentifier.unicodeScalars.allSatisfy(Self.containerIdentifierCharacters.contains)
    }
}

// MARK: - CloudKit conversion

extension ContainerReport {
    private enum Field {
        static let containerIdentifier = "containerIdentifier"
        static let cisloPopisne = "cisloPopisne"
        static let fillLevel = "fillLevel"
        static let reportedAt = "reportedAt"
        static let isGeneric = "isGeneric"
        static let location = "location"
    }

    /// CloudKit record type name. Must match the schema deployed to the CloudKit
    /// Dashboard (Development schema is created automatically on first save; remember
    /// to deploy it to Production before release).
    static let recordType = "ContainerReport"

    /// Decodes a `ContainerReport` from a fetched `CKRecord`. Returns `nil` if any
    /// required field is missing/malformed or fails validation (records in the
    /// public database may have been written by anyone, not just this app).
    init?(record: CKRecord) {
        guard
            let containerIdentifier = record[Field.containerIdentifier] as? String,
            let fillLevel = record[Field.fillLevel] as? Int,
            let reportedAt = record[Field.reportedAt] as? Date
        else { return nil }

        self.id = record.recordID.recordName
        self.containerIdentifier = containerIdentifier
        self.cisloPopisne = record[Field.cisloPopisne] as? String
        self.fillLevel = fillLevel
        // Prefer the server-assigned creation date over the client-supplied
        // `reportedAt`, which a crafted record could set arbitrarily.
        self.reportedAt = record.creationDate ?? reportedAt
        self.isGeneric = (record[Field.isGeneric] as? Int ?? 0) == 1
        self.location = (record[Field.location] as? CLLocation).map { GeoPoint($0.coordinate) }

        guard isValid() else { return nil }
    }

    /// Builds a new `CKRecord` ready to be saved to CloudKit's public database.
    func makeRecord() -> CKRecord {
        let record = CKRecord(recordType: Self.recordType)
        record[Field.containerIdentifier] = containerIdentifier as CKRecordValue
        record[Field.fillLevel] = fillLevel as CKRecordValue
        record[Field.reportedAt] = reportedAt as CKRecordValue
        record[Field.isGeneric] = (isGeneric ? 1 : 0) as CKRecordValue
        if let cisloPopisne {
            record[Field.cisloPopisne] = cisloPopisne as CKRecordValue
        }
        if let location {
            record[Field.location] = location.clLocation
        }
        return record
    }
}

// MARK: - Errors

/// Errors surfaced by `ContainerReportService`.
enum ContainerReportError: LocalizedError {
    case iCloudAccountUnavailable
    case invalidFillLevel
    case invalidCisloPopisne
    case saveFailed(Error)
    case fetchFailed(Error)

    var errorDescription: String? {
        switch self {
        case .iCloudAccountUnavailable:
            return String(localized: "Sign in to iCloud to share a report with other users.")
        case .invalidFillLevel:
            return String(localized: "Fill level must be between 0 and 100.")
        case .invalidCisloPopisne:
            return String(localized: "Enter a valid building registration number (digits and letters, max. 16 characters).")
        case .saveFailed(let error):
            return String(localized: "Failed to save report:") + " " + Self.userFacingReason(for: error)
        case .fetchFailed(let error):
            return String(localized: "Failed to load reports:") + " " + Self.userFacingReason(for: error)
        }
    }

    /// Maps an underlying (CloudKit) error to a short, user-facing reason. Raw
    /// `CKError` descriptions contain server messages, container IDs and request
    /// UUIDs, which are internals that shouldn't be shown in the UI.
    static func userFacingReason(for error: Error) -> String {
        switch (error as? CKError)?.code {
        case .notAuthenticated?:
            return String(localized: "Sign in to iCloud to share a report with other users.")
        case .networkUnavailable?, .networkFailure?:
            return String(localized: "Check your internet connection and try again.")
        default:
            return String(localized: "Please try again later.")
        }
    }
}

// MARK: - Service

/// Abstraction over `ContainerReportService` so the view model can be tested
/// without touching CloudKit (tests inject an in-memory mock).
protocol ContainerReportServicing: AnyObject {
    func submit(_ report: ContainerReport) async throws
    func fetchReports(for containerIdentifiers: [String]) async throws -> [ContainerReport]
    /// Generic-bin reports within `radius` meters of `coordinates`.
    func fetchGenericReports(near coordinates: CLLocationCoordinate2D, radius: CLLocationDistance) async throws -> [ContainerReport]
}

/// Reads/writes crowd-sourced `ContainerReport`s using CloudKit's **public** database,
/// so reports are shared between all users of the app rather than kept private to a
/// single iCloud account.
///
/// Notes:
/// - Reading public-database records works even for users signed out of iCloud.
/// - Writing (submitting a report) requires the device to be signed into iCloud;
///   CloudKit has no separate "anonymous" write mode.
/// - Abuse: any signed-in iCloud user can create records here, so reports are
///   validated on write *and* read (`ContainerReport.isValid`) and fetches are
///   capped at `maxFetchedRecords`. Keep the record type's security roles in the
///   CloudKit Dashboard at "Authenticated: create, Creator: write" so nobody can
///   modify or delete other users' records.
final class ContainerReportService: ContainerReportServicing {
    /// Upper bound on records downloaded per query, so a flood of (spam) records
    /// can't make every client page through an unbounded result set.
    static let maxFetchedRecords = 500

    private let container: CKContainer
    private var database: CKDatabase { container.publicCloudDatabase }

    init(container: CKContainer = .default()) {
        self.container = container
    }

    /// Whether the current device is signed into iCloud (required to *submit* a
    /// report; fetching existing reports works even when signed out).
    func isAccountAvailable() async -> Bool {
        (try? await container.accountStatus()) == .available
    }

    /// Submits a new report, shared publicly with all users of the app.
    func submit(_ report: ContainerReport) async throws {
        guard ContainerReport.isValidFillLevel(report.fillLevel) else {
            throw ContainerReportError.invalidFillLevel
        }
        guard report.isValid() else {
            throw ContainerReportError.invalidCisloPopisne
        }
        guard await isAccountAvailable() else {
            throw ContainerReportError.iCloudAccountUnavailable
        }
        do {
            _ = try await database.save(report.makeRecord())
        } catch {
            throw ContainerReportError.saveFailed(error)
        }
    }

    /// Fetches all reports for the given container identifiers (most recent first).
    func fetchReports(for containerIdentifiers: [String]) async throws -> [ContainerReport] {
        guard !containerIdentifiers.isEmpty else { return [] }
        let predicate = NSPredicate(format: "%K IN %@", Field.containerIdentifier, containerIdentifiers)
        return try await fetchReports(matching: predicate)
    }

    /// Fetches reports for generic (non-API) bins within `radius` meters of
    /// `coordinates` (most recent first). Reports without a location never match.
    func fetchGenericReports(near coordinates: CLLocationCoordinate2D, radius: CLLocationDistance) async throws -> [ContainerReport] {
        let center = CLLocation(latitude: coordinates.latitude, longitude: coordinates.longitude)
        let predicate = NSPredicate(
            format: "%K == 1 AND distanceToLocation:fromLocation:(%K, %@) < %f",
            Field.isGeneric, Field.location, center, radius
        )
        return try await fetchReports(matching: predicate)
    }

    private func fetchReports(matching predicate: NSPredicate) async throws -> [ContainerReport] {
        let query = CKQuery(recordType: ContainerReport.recordType, predicate: predicate)
        query.sortDescriptors = [NSSortDescriptor(key: Field.reportedAt, ascending: false)]

        do {
            var reports: [ContainerReport] = []
            var (matchResults, cursor) = try await database.records(matching: query)
            reports.append(contentsOf: matchResults.compactMap { try? $0.1.get() }.compactMap(ContainerReport.init))

            while let currentCursor = cursor, reports.count < Self.maxFetchedRecords {
                let (nextResults, nextCursor) = try await database.records(continuingMatchFrom: currentCursor)
                reports.append(contentsOf: nextResults.compactMap { try? $0.1.get() }.compactMap(ContainerReport.init))
                cursor = nextCursor
            }

            return Array(reports.prefix(Self.maxFetchedRecords))
        } catch {
            throw ContainerReportError.fetchFailed(error)
        }
    }

    private enum Field {
        static let containerIdentifier = "containerIdentifier"
        static let isGeneric = "isGeneric"
        static let reportedAt = "reportedAt"
        static let location = "location"
    }
}
