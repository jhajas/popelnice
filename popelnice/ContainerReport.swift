import Foundation
import CloudKit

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

    /// Builds the stable `containerIdentifier` used for a generic bin with the given
    /// "číslo popisné".
    static func genericIdentifier(for cisloPopisne: String) -> String {
        "generic:\(cisloPopisne)"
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
    }

    /// CloudKit record type name. Must match the schema deployed to the CloudKit
    /// Dashboard (Development schema is created automatically on first save; remember
    /// to deploy it to Production before release).
    static let recordType = "ContainerReport"

    /// Decodes a `ContainerReport` from a fetched `CKRecord`. Returns `nil` if any
    /// required field is missing/malformed.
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
        self.reportedAt = reportedAt
        self.isGeneric = (record[Field.isGeneric] as? Int ?? 0) == 1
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
        return record
    }
}

// MARK: - Errors

/// Errors surfaced by `ContainerReportService`.
enum ContainerReportError: LocalizedError {
    case iCloudAccountUnavailable
    case saveFailed(Error)
    case fetchFailed(Error)

    var errorDescription: String? {
        switch self {
        case .iCloudAccountUnavailable:
            return String(localized: "Sign in to iCloud to share a report with other users.")
        case .saveFailed(let error):
            return String(localized: "Failed to save report:") + " " + error.localizedDescription
        case .fetchFailed(let error):
            return String(localized: "Failed to load reports:") + " " + error.localizedDescription
        }
    }
}

// MARK: - Service

/// Reads/writes crowd-sourced `ContainerReport`s using CloudKit's **public** database,
/// so reports are shared between all users of the app rather than kept private to a
/// single iCloud account.
///
/// Notes:
/// - Reading public-database records works even for users signed out of iCloud.
/// - Writing (submitting a report) requires the device to be signed into iCloud;
///   CloudKit has no separate "anonymous" write mode.
final class ContainerReportService {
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

    /// Fetches all reports for generic (non-API) bins (most recent first).
    func fetchGenericReports() async throws -> [ContainerReport] {
        let predicate = NSPredicate(format: "%K == 1", Field.isGeneric)
        return try await fetchReports(matching: predicate)
    }

    private func fetchReports(matching predicate: NSPredicate) async throws -> [ContainerReport] {
        let query = CKQuery(recordType: ContainerReport.recordType, predicate: predicate)
        query.sortDescriptors = [NSSortDescriptor(key: Field.reportedAt, ascending: false)]

        do {
            var reports: [ContainerReport] = []
            var (matchResults, cursor) = try await database.records(matching: query)
            reports.append(contentsOf: matchResults.compactMap { try? $0.1.get() }.compactMap(ContainerReport.init))

            while let currentCursor = cursor {
                let (nextResults, nextCursor) = try await database.records(continuingMatchFrom: currentCursor)
                reports.append(contentsOf: nextResults.compactMap { try? $0.1.get() }.compactMap(ContainerReport.init))
                cursor = nextCursor
            }

            return reports
        } catch {
            throw ContainerReportError.fetchFailed(error)
        }
    }

    private enum Field {
        static let containerIdentifier = "containerIdentifier"
        static let isGeneric = "isGeneric"
        static let reportedAt = "reportedAt"
    }
}
