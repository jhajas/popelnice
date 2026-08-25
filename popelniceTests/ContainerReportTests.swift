import XCTest
import CloudKit
@testable import popelnice

/// Tests for `ContainerReport` (CloudKit model conversion) and
/// `TrashBinProperties.isMultikomoditniSber` (multikomoditní/yellow-container detection).
final class ContainerReportTests: XCTestCase {

    // MARK: - isMultikomoditniSber detection

    private func makeProperties(komodita: String) throws -> TrashBinProperties {
        let json = """
        {
            "ogc_fid": 1,
            "inventarni_cislo": "TEST",
            "naplnenost_1": 0,
            "naplnenost_2": 0,
            "naplnenost_3": 0,
            "naplnenost_4": 0,
            "naplnenost_5": 0,
            "naplnenost_6": 0,
            "naplnenost_7": 0,
            "timestamp_svozu_1": "",
            "timestamp_svozu_2": "",
            "timestamp_svozu_3": "",
            "timestamp_svozu_4": "",
            "timestamp_svozu_5": "",
            "timestamp_svozu_6": "",
            "timestamp_svozu_7": "",
            "komodita_odpad_separovany_tid": 1,
            "komodita": "\(komodita)",
            "zkratka": "m",
            "barva": "#FFBB19",
            "barva_outline": "#FFFFFF",
            "objem": 1100
        }
        """
        return try JSONDecoder().decode(TrashBinProperties.self, from: json.data(using: .utf8)!)
    }

    func testIsMultikomoditniSberDetectsExactMatch() throws {
        let properties = try makeProperties(komodita: "Multikomoditní sběr")
        XCTAssertTrue(properties.isMultikomoditniSber)
    }

    func testIsMultikomoditniSberIsCaseAndDiacriticInsensitive() throws {
        let properties = try makeProperties(komodita: "MULTIKOMODITNI SBER")
        XCTAssertTrue(properties.isMultikomoditniSber)
    }

    func testIsMultikomoditniSberIsFalseForOtherCommodities() throws {
        let properties = try makeProperties(komodita: "Papír")
        XCTAssertFalse(properties.isMultikomoditniSber)
    }

    // MARK: - ContainerReport CloudKit conversion

    func testMakeRecordRoundTripsThroughInitRecord() {
        let reportedAt = Date(timeIntervalSince1970: 1_735_000_000)
        let original = ContainerReport(
            id: nil,
            containerIdentifier: "bin-123",
            cisloPopisne: nil,
            fillLevel: 42,
            reportedAt: reportedAt,
            isGeneric: false
        )

        let record = original.makeRecord()
        let decoded = ContainerReport(record: record)

        XCTAssertNotNil(decoded)
        XCTAssertEqual(decoded?.containerIdentifier, "bin-123")
        XCTAssertEqual(decoded?.fillLevel, 42)
        XCTAssertEqual(decoded?.reportedAt, reportedAt)
        XCTAssertEqual(decoded?.isGeneric, false)
        XCTAssertNil(decoded?.cisloPopisne)
    }

    func testMakeRecordIncludesCisloPopisneForGenericBins() {
        let original = ContainerReport(
            id: nil,
            containerIdentifier: ContainerReport.genericIdentifier(for: "1234/5"),
            cisloPopisne: "1234/5",
            fillLevel: 80,
            reportedAt: Date(),
            isGeneric: true
        )

        let record = original.makeRecord()
        let decoded = ContainerReport(record: record)

        XCTAssertEqual(decoded?.cisloPopisne, "1234/5")
        XCTAssertEqual(decoded?.isGeneric, true)
        XCTAssertEqual(decoded?.containerIdentifier, "generic:1234/5")
    }

    func testInitFromRecordReturnsNilWhenRequiredFieldsMissing() {
        let record = CKRecord(recordType: ContainerReport.recordType)
        // Missing containerIdentifier, fillLevel, reportedAt entirely.
        XCTAssertNil(ContainerReport(record: record))
    }

    func testGenericIdentifierFormat() {
        XCTAssertEqual(ContainerReport.genericIdentifier(for: "1234/5"), "generic:1234/5")
    }
}
