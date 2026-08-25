import XCTest
import SwiftUI
@testable import popelnice

/// Tests for `BarChartAggregator`, the pure logic behind the fill-level overview
/// chart: grouping bins by commodity, taking the **minimum** fresh fill level per
/// group (instead of summing/stacking), and hiding stale readings that predate the
/// bin's last actual collection.
final class BarChartAggregatorTests: XCTestCase {

    private func makeFeature(
        id: String,
        komodita: String,
        naplnenost7: Int,
        barva: String = "#0000FF"
    ) -> Feature {
        let properties = TrashBinProperties(
            ogcFid: Int(id) ?? 0,
            inventarniCislo: id,
            naplnenost1: 0, naplnenost2: 0, naplnenost3: 0,
            naplnenost4: 0, naplnenost5: 0, naplnenost6: 0, naplnenost7: naplnenost7,
            timestampSvozu1: "", timestampSvozu2: "", timestampSvozu3: "",
            timestampSvozu4: "", timestampSvozu5: "", timestampSvozu6: "", timestampSvozu7: "",
            komoditaOdpadSeparovanyTid: 1,
            komodita: komodita,
            zkratka: "x",
            barva: barva,
            barvaOutline: "#FFFFFF",
            objem: 1100
        )
        return Feature(
            type: "Feature",
            properties: properties,
            geometry: Geometry(type: "Point", coordinates: [14.4, 50.0]),
            id: id
        )
    }

    // MARK: - Minimum aggregation (not sum)

    func testAggregateTakesMinimumNotSumForSameCommodity() {
        let binA = makeFeature(id: "1", komodita: "Papír", naplnenost7: 30)
        let binB = makeFeature(id: "2", komodita: "Papír", naplnenost7: 80)

        let result = BarChartAggregator.aggregate(bins: [binA, binB]) { $0.properties.naplnenost7 }

        XCTAssertEqual(result.count, 1)
        XCTAssertEqual(result.first?.fillLevel, 30, "Should show the minimum, not the sum (110) or average")
    }

    func testAggregateProducesOneBarPerCommodity() {
        let paperA = makeFeature(id: "1", komodita: "Papír", naplnenost7: 40)
        let paperB = makeFeature(id: "2", komodita: "Papír", naplnenost7: 20)
        let glass = makeFeature(id: "3", komodita: "Sklo", naplnenost7: 60)

        let result = BarChartAggregator.aggregate(bins: [paperA, paperB, glass]) { $0.properties.naplnenost7 }

        XCTAssertEqual(result.count, 2)
        XCTAssertEqual(result.first(where: { $0.komodita == "Papír" })?.fillLevel, 20)
        XCTAssertEqual(result.first(where: { $0.komodita == "Sklo" })?.fillLevel, 60)
    }

    func testAggregateMarksAboveSeventyFiveAsCritical() {
        let bin = makeFeature(id: "1", komodita: "Papír", naplnenost7: 90)
        let result = BarChartAggregator.aggregate(bins: [bin]) { $0.properties.naplnenost7 }
        XCTAssertEqual(result.first?.isCritical, true)
    }

    // MARK: - Omitting bins with no fresh value

    func testAggregateOmitsBinsWithNoFillLevel() {
        let bin = makeFeature(id: "1", komodita: "Papír", naplnenost7: 40)
        let result = BarChartAggregator.aggregate(bins: [bin]) { _ in nil }
        XCTAssertTrue(result.isEmpty, "A commodity group with no fresh readings shouldn't produce a bar")
    }

    func testAggregateKeepsGroupIfAtLeastOneBinIsFresh() {
        let staleBin = makeFeature(id: "1", komodita: "Papír", naplnenost7: 40)
        let freshBin = makeFeature(id: "2", komodita: "Papír", naplnenost7: 55)

        let result = BarChartAggregator.aggregate(bins: [staleBin, freshBin]) { bin in
            bin.id == "2" ? bin.properties.naplnenost7 : nil
        }

        XCTAssertEqual(result.count, 1)
        XCTAssertEqual(result.first?.fillLevel, 55)
    }

    // MARK: - isFresh

    func testIsFreshFalseWhenNoReadingAtAll() {
        XCTAssertFalse(BarChartAggregator.isFresh(readingDate: nil, lastCollectionDate: Date()))
        XCTAssertFalse(BarChartAggregator.isFresh(readingDate: nil, lastCollectionDate: nil))
    }

    func testIsFreshTrueWhenNoCollectionDateKnown() {
        XCTAssertTrue(BarChartAggregator.isFresh(readingDate: Date(), lastCollectionDate: nil))
    }

    func testIsFreshFalseWhenReadingPredatesLastCollection() {
        let lastCollection = Date()
        let staleReading = lastCollection.addingTimeInterval(-3600) // 1 hour earlier
        XCTAssertFalse(BarChartAggregator.isFresh(readingDate: staleReading, lastCollectionDate: lastCollection))
    }

    func testIsFreshTrueWhenReadingIsAfterLastCollection() {
        let lastCollection = Date()
        let freshReading = lastCollection.addingTimeInterval(3600) // 1 hour later
        XCTAssertTrue(BarChartAggregator.isFresh(readingDate: freshReading, lastCollectionDate: lastCollection))
    }

    func testIsFreshTrueWhenReadingExactlyMatchesLastCollection() {
        let date = Date()
        XCTAssertTrue(BarChartAggregator.isFresh(readingDate: date, lastCollectionDate: date))
    }
}
