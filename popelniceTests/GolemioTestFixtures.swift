import Foundation
@testable import popelnice

/// Shared test data in the shape returned by Golemio's
/// `GET /v2/sortedwastestations` (trimmed from a real response).
enum GolemioFixtures {
    /// Dummy key so tests never use (or need) the real key from `Secrets.xcconfig`.
    static let testAPIKey = "test-api-key"

    /// One station with three containers:
    /// - Papír (ksnko 14156): sensor reading 14 %, next pick 2026-11-22
    /// - Multikomoditní sběr (ksnko 37223): sensor reading 80 %
    /// - Barevné sklo (ksnko 45999): no sensor and no `next_pick`
    static let stationsJSON = """
    {
      "type": "FeatureCollection",
      "features": [
        {
          "type": "Feature",
          "geometry": { "type": "Point", "coordinates": [14.439124935915572, 50.07743138452639] },
          "properties": {
            "accessibility": { "description": "volně", "id": 1 },
            "district": "praha-2",
            "id": 3155,
            "is_monitored": true,
            "name": "Vinohradská 1971/38",
            "station_number": "0002/ 016",
            "updated_at": "2026-11-21T06:25:13.070Z",
            "containers": [
              {
                "cleaning_frequency": {
                  "duration": "P5W", "frequency": 5, "id": 15,
                  "pick_days": "Po, St, Pá, So, Ne", "next_pick": "2026-11-22"
                },
                "container_type": "2150 Reflex SV",
                "trash_type": { "description": "Papír", "id": 5 },
                "last_measurement": {
                  "measured_at_utc": "2026-11-21T05:28:49.000Z",
                  "percent_calculated": 14,
                  "prediction_utc": "2026-11-22T22:15:19.000Z"
                },
                "last_pick": "2026-11-20T11:28:47.000Z",
                "ksnko_id": 14156,
                "container_id": 14156,
                "sensor_code": "14156",
                "sensor_supplier": "Sensority",
                "sensor_id": "Sensority_2778811763",
                "is_monitored": true
              },
              {
                "cleaning_frequency": {
                  "duration": "P3W", "frequency": 3, "id": 13,
                  "pick_days": "Po, St, Pá", "next_pick": "2026-11-23"
                },
                "container_type": "2150 Reflex SV",
                "trash_type": { "description": "Multikomoditní sběr", "id": 9 },
                "last_measurement": {
                  "measured_at_utc": "2026-11-21T05:29:15.000Z",
                  "percent_calculated": 80,
                  "prediction_utc": "2026-11-25T17:21:09.000Z"
                },
                "last_pick": "2026-11-20T11:29:46.000Z",
                "ksnko_id": 37223,
                "container_id": 37223,
                "is_monitored": true
              },
              {
                "cleaning_frequency": { "duration": "P1W", "frequency": 1, "id": 11 },
                "container_type": "1100 normální HV",
                "trash_type": { "description": "Barevné sklo", "id": 1 },
                "ksnko_id": 45999,
                "container_id": 45999,
                "is_monitored": false
              }
            ]
          }
        }
      ]
    }
    """

    static var stationsData: Data { Data(stationsJSON.utf8) }

    static func decodedResponse() throws -> GolemioStationsResponse {
        try JSONDecoder().decode(GolemioStationsResponse.self, from: stationsData)
    }

    /// An API service that never touches the network and uses a dummy key.
    static func apiService(session: URLSession = MockURLSession()) -> TrashBinAPIService {
        TrashBinAPIService(session: session, apiKey: testAPIKey)
    }

    static func makeProperties(
        containerId: Int = 1,
        trashTypeId: Int = 5,
        komodita: String = "Papír",
        fillLevel: Int = 0,
        measuredAt: Date? = nil,
        objem: Int = 1100
    ) -> TrashBinProperties {
        TrashBinProperties(
            containerId: containerId,
            trashTypeId: trashTypeId,
            komodita: komodita,
            containerType: "\(objem) test",
            objem: objem,
            stationName: "Test 1",
            fillLevel: fillLevel,
            measuredAt: measuredAt,
            predictedFullAt: nil
        )
    }

    static func makeFeature(
        id: String = "golemio:1",
        komodita: String = "Papír",
        trashTypeId: Int = 5,
        fillLevel: Int = 0,
        measuredAt: Date? = nil,
        objem: Int = 1100
    ) -> Feature {
        Feature(
            id: id,
            properties: makeProperties(
                containerId: Int(id.split(separator: ":").last ?? "") ?? 0,
                trashTypeId: trashTypeId,
                komodita: komodita,
                fillLevel: fillLevel,
                measuredAt: measuredAt,
                objem: objem
            ),
            geometry: Geometry(type: "Point", coordinates: [14.4, 50.0])
        )
    }

    static func makeScheduleProperties(
        komodita: String = "Papír",
        nextPick: Date? = nil,
        lastPick: Date? = nil
    ) -> WasteCollectionProperties {
        WasteCollectionProperties(
            ulice: "Test 1",
            stanovisteNazev: "0001",
            komodita: komodita,
            trashTypeId: 5,
            objem: 1100,
            pocet: 1,
            cyklus: "Po, St, Pá",
            typ: "1100 test",
            nextPick: nextPick,
            lastPick: lastPick
        )
    }
}

/// Mock response used by `MockTrashBinAPIService`.
func createMockResponse() -> GolemioStationsResponse {
    // The fixture is a compile-time constant, so decoding can't fail at runtime.
    // swiftlint:disable:next force_try
    try! GolemioFixtures.decodedResponse()
}
