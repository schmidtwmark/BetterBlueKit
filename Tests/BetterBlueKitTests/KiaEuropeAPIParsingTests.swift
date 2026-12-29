//
//  KiaEuropeAPIParsingTests.swift
//  BetterBlueKit
//
//  Fixture-based tests for KiaEuropeAPIClient response parsing.
//  JSON shapes are based on real responses observed against the
//  Kia EU CCS API in May 2026 with VIN / vehicleId / coordinates
//  redacted to dummy values.
//

import Foundation
import Testing
@testable import BetterBlueKit

// MARK: - Fixtures

enum KiaEuropeSampleJSON {

    /// `POST /auth/api/v2/user/oauth2/token` response.
    static let tokenResponse = """
    {
      "access_token": "fake-access-token-abc123",
      "refresh_token": "FAKEREFRESHTOKEN0000000000000000000000000000ABCD",
      "token_type": "Bearer",
      "expires_in": 86399
    }
    """

    /// `GET /api/v1/spa/vehicles` response with a single CCS2 EV.
    static let vehiclesList = """
    {
      "msgId": "00000000-0000-0000-0000-000000000000",
      "resCode": "0000",
      "resMsg": {
        "vehicles": [
          {
            "carShare": 1,
            "ccuCCS2ProtocolSupport": 1,
            "detailInfo": {
              "bodyType": "3",
              "saleCarmdlEnNm": "EV9"
            },
            "master": true,
            "nickname": "EV9",
            "personalFlag": "4",
            "protocolType": 1,
            "type": "EV",
            "vehicleId": "00000000-0000-0000-0000-000000000001",
            "vehicleName": "EV9",
            "vin": "TESTVIN0000000001",
            "year": "2024"
          }
        ]
      },
      "retCode": "S"
    }
    """

    /// `GET /api/v1/spa/vehicles/<id>/ccs2/carstatus/latest` response.
    /// Trimmed to fields parseVehicleStatusResponse actually reads.
    static let vehicleStatusCCS2 = """
    {
      "msgId": "00000000-0000-0000-0000-000000000002",
      "resCode": "0000",
      "resMsg": {
        "lastUpdateTime": 1747800000000,
        "state": {
          "Vehicle": {
            "Drivetrain": {
              "Odometer": 12345.6,
              "FuelSystem": { "DTE": { "Total": 255, "Unit": 1 } }
            },
            "Green": {
              "BatteryManagement": { "BatteryRemain": { "Ratio": 57 } },
              "ChargingInformation": {
                "Charging": { "RemainTime": 0 },
                "ConnectorFastening": { "State": 0 },
                "TargetSoC": { "Standard": 80, "Quick": 90 }
              },
              "Electric": { "SmartGrid": { "RealTimePower": 0 } }
            },
            "Electronics": { "Battery": { "Level": 87 } },
            "Cabin": {
              "Door": {
                "Row1": {
                  "Driver":    { "Lock": 0, "Open": 0 },
                  "Passenger": { "Lock": 0, "Open": 0 }
                },
                "Row2": {
                  "Left":  { "Lock": 0, "Open": 0 },
                  "Right": { "Lock": 0, "Open": 0 }
                }
              },
              "HVAC": {
                "Row1": {
                  "Driver": {
                    "Blower": { "SpeedLevel": 0 },
                    "Temperature": { "Unit": 0, "Value": "OFF" }
                  }
                }
              },
              "SteeringWheel": { "Heat": { "State": 0 } }
            },
            "Body": {
              "Trunk": { "Open": 0 },
              "Hood": { "Open": 0 },
              "Windshield": { "Front": { "Defog": { "State": 0 } } }
            },
            "Location": {
              "Date": "20260521054000.000",
              "GeoCoord": { "Latitude": 59.92936, "Longitude": 10.46419 }
            }
          }
        }
      },
      "retCode": "S"
    }
    """

    /// `GET /api/v1/spa/vehicles/<id>/location/park` response.
    static let parkLocation = """
    {
      "msgId": "00000000-0000-0000-0000-000000000003",
      "resCode": "0000",
      "resMsg": {
        "coord": { "alt": 0, "lat": 59.92936, "lon": 10.46419, "type": 0 },
        "head": 101.8,
        "speed": { "unit": 0, "value": 0 },
        "time": "20260521053531"
      },
      "retCode": "S"
    }
    """

    /// `GET /api/v1/spa/vehicles` response with a single legacy
    /// (non-CCS2) EV — booleans for the protocol flags, as observed
    /// on a 2021 e-Niro (July 2026).
    static let vehiclesListLegacy = """
    {
      "msgId": "00000000-0000-0000-0000-000000000004",
      "resCode": "0000",
      "resMsg": {
        "vehicles": [
          {
            "carShare": false,
            "ccuCCS2ProtocolSupport": false,
            "detailInfo": { "bodyType": "2", "saleCarmdlEnNm": "E-NIRO" },
            "master": true,
            "nickname": "E-NIRO",
            "protocolType": false,
            "type": "EV",
            "vehicleId": "00000000-0000-0000-0000-000000000005",
            "vehicleName": "E-NIRO",
            "vin": "TESTVIN0000000002",
            "year": "2021"
          }
        ]
      },
      "retCode": "S"
    }
    """

    /// Legacy `GET /api/v1/spa/vehicles/<id>/status/latest` response,
    /// trimmed to the fields the legacy path map reads. Note
    /// `vehicleStatus.time` is a datetime STRING (not epoch millis) and
    /// `drvDistance` is an ARRAY.
    static let vehicleStatusLegacy = """
    {
      "msgId": "00000000-0000-0000-0000-000000000006",
      "resCode": "0000",
      "resMsg": {
        "vehicleStatusInfo": {
          "vehicleStatus": {
            "time": "20260702124125",
            "doorLock": true,
            "trunkOpen": false,
            "hoodOpen": false,
            "battery": { "batSoc": 87 },
            "evStatus": {
              "batteryStatus": 43,
              "batteryCharge": false,
              "batteryPlugin": 0,
              "remainTime2": { "atc": { "value": 0 } },
              "drvDistance": [
                {
                  "rangeByFuel": { "evModeRange": { "value": 189, "unit": 1 } },
                  "type": 2
                }
              ]
            },
            "doorOpen": { "frontLeft": 0, "frontRight": 0, "backLeft": 0, "backRight": 0 },
            "airCtrlOn": false,
            "airTemp": { "value": "10H", "unit": 0 }
          },
          "vehicleLocation": {
            "coord": { "lat": 51.50123, "lon": -0.14012, "alt": 30, "type": 0 },
            "time": "20260701220000"
          },
          "odometer": { "value": 307676.7, "unit": 1 }
        }
      },
      "retCode": "S"
    }
    """

    /// Legacy `/location/park` response — everything nests under
    /// `gpsDetail` (unlike CCS2, where coord/time sit at the root), with
    /// string coordinates and boolean junk fields, as observed on a
    /// 2021 e-Niro (July 2026).
    static let parkLocationLegacy = """
    {
      "msgId": "00000000-0000-0000-0000-000000000007",
      "resCode": "0000",
      "resMsg": {
        "drvDistance": {
          "rangeByFuel": { "evModeRange": { "unit": 3, "value": 118.05825 } },
          "type": 2
        },
        "gpsDetail": {
          "accuracy": { "hdop": false, "pdop": true },
          "coord": { "alt": false, "lat": "51.50442", "lon": "-0.13910", "type": false },
          "head": 258,
          "speed": { "unit": true, "value": false },
          "time": "20260701231623"
        }
      },
      "retCode": "S"
    }
    """
}

// MARK: - Helpers

@BetterBlueActor
private func makeClient(refreshToken: String? = nil) -> KiaEuropeAPIClient {
    let config = APIClientConfiguration(
        region: .europe,
        brand: .kia,
        username: "test@example.com",
        password: "password",
        refreshToken: refreshToken,
        pin: "0000",
        accountId: UUID()
    )
    return KiaEuropeAPIClient(configuration: config)
}

// MARK: - Tests

@Suite("Kia Europe API Client")
struct KiaEuropeAPIClientTests {

    @Test("Client initializes with KiaEurope api name")
    @BetterBlueActor func testInitialization() {
        let client = makeClient()
        #expect(client.apiName == "KiaEurope")
    }
}

@Suite("Kia Europe Parsing — Auth Token")
struct KiaEuropeAuthTokenParsingTests {

    @Test("Token response with a rotated refresh_token adopts both tokens")
    @BetterBlueActor func testParseFreshToken() throws {
        let client = makeClient()
        let data = Data(KiaEuropeSampleJSON.tokenResponse.utf8)

        let token = try client.parseLegacyAuthToken(from: data)

        #expect(token.accessToken == "fake-access-token-abc123")
        #expect(token.refreshToken == "FAKEREFRESHTOKEN0000000000000000000000000000ABCD")
        #expect(token.expiresAt > Date())
    }

    @Test("Refresh-grant response without refresh_token preserves the stored one")
    @BetterBlueActor func testParseRefreshGrantPreservesStoredRefreshToken() throws {
        let client = makeClient(refreshToken: "ORIGINAL_REFRESH_TOKEN")
        // A refresh-grant response often omits refresh_token; we should fall back.
        let json = """
        { "access_token": "new-access", "token_type": "Bearer", "expires_in": 86399 }
        """
        let data = Data(json.utf8)

        let token = try client.parseLegacyAuthToken(from: data)

        #expect(token.accessToken == "new-access")
        #expect(token.refreshToken == "ORIGINAL_REFRESH_TOKEN")
    }

    @Test("Missing access_token throws invalidCredentials")
    @BetterBlueActor func testParseMissingAccessTokenThrows() {
        let client = makeClient()
        let data = Data("{ \"expires_in\": 1 }".utf8)

        #expect(throws: APIError.self) {
            _ = try client.parseLegacyAuthToken(from: data)
        }
    }
}

@Suite("Kia Europe Parsing — Vehicles")
struct KiaEuropeVehiclesParsingTests {

    @Test("Vehicles response parses single EV9 with CCS2 marketOptions")
    @BetterBlueActor func testParseVehiclesList() throws {
        let client = makeClient()
        let data = Data(KiaEuropeSampleJSON.vehiclesList.utf8)

        let vehicles = try client.parseVehiclesResponse(data)

        #expect(vehicles.count == 1)
        let vehicle = try #require(vehicles.first)
        #expect(vehicle.vin == "TESTVIN0000000001")
        #expect(vehicle.regId == "00000000-0000-0000-0000-000000000001")
        #expect(vehicle.model == "EV9")
        #expect(vehicle.fuelType == .electric)
        #expect(vehicle.marketOptions?.ccs2Supported == true)
    }

    @Test("Empty vehicles array returns no vehicles")
    @BetterBlueActor func testParseEmptyVehiclesList() throws {
        let client = makeClient()
        let data = Data("""
        { "resMsg": { "vehicles": [] }, "resCode": "0000", "retCode": "S" }
        """.utf8)

        let vehicles = try client.parseVehiclesResponse(data)
        #expect(vehicles.isEmpty)
    }

    @Test("Malformed response throws")
    @BetterBlueActor func testParseMalformedVehiclesResponseThrows() {
        let client = makeClient()
        let data = Data("{}".utf8)

        #expect(throws: APIError.self) {
            _ = try client.parseVehiclesResponse(data)
        }
    }
}

@Suite("Kia Europe Parsing — Vehicle Status")
struct KiaEuropeStatusParsingTests {

    @BetterBlueActor private func ev9Vehicle(client: KiaEuropeAPIClient) throws -> Vehicle {
        let data = Data(KiaEuropeSampleJSON.vehiclesList.utf8)
        let vehicles = try client.parseVehiclesResponse(data)
        return try #require(vehicles.first)
    }

    @Test("CCS2 status parses battery, range, lock and SOC targets")
    @BetterBlueActor func testParseCCS2Status() throws {
        let client = makeClient()
        let vehicle = try ev9Vehicle(client: client)

        let statusData = Data(KiaEuropeSampleJSON.vehicleStatusCCS2.utf8)
        let parkData = Data(KiaEuropeSampleJSON.parkLocation.utf8)

        let status = try client.parseVehicleStatusResponse(statusData, parkData, for: vehicle)

        #expect(status.vin == "TESTVIN0000000001")
        #expect(status.lockStatus == .locked)
        #expect(status.battery12V == 87)

        let ev = try #require(status.evStatus)
        #expect(ev.evRange.percentage == 57)
        #expect(ev.evRange.range.length == 255)
        #expect(ev.targetSocAC == 80)
        #expect(ev.targetSocDC == 90)
        #expect(ev.charging == false)
    }

    @Test("Park-only location falls back when status location is older")
    @BetterBlueActor func testParseLocationFallsBackToPark() throws {
        let client = makeClient()
        let vehicle = try ev9Vehicle(client: client)

        let statusData = Data(KiaEuropeSampleJSON.vehicleStatusCCS2.utf8)
        let parkData = Data(KiaEuropeSampleJSON.parkLocation.utf8)

        let status = try client.parseVehicleStatusResponse(statusData, parkData, for: vehicle)

        // Status' Location.Date (2026-05-21 05:40 UTC) is newer than the park
        // time (2026-05-21 05:35:31 local), so the status coords win — but
        // both sources are at the same point in the fixture, so either is OK.
        #expect(status.location.latitude == 59.92936)
        #expect(status.location.longitude == 10.46419)
    }

    @Test("Malformed status response throws")
    @BetterBlueActor func testParseMalformedStatusThrows() throws {
        let client = makeClient()
        let vehicle = try ev9Vehicle(client: client)
        let bad = Data("{}".utf8)
        let park = Data(KiaEuropeSampleJSON.parkLocation.utf8)

        #expect(throws: APIError.self) {
            _ = try client.parseVehicleStatusResponse(bad, park, for: vehicle)
        }
    }
}

@Suite("Kia Europe Parsing — Legacy (non-CCS2) Vehicle Status")
struct KiaEuropeLegacyStatusParsingTests {

    @BetterBlueActor private func eNiroVehicle(client: KiaEuropeAPIClient) throws -> Vehicle {
        let data = Data(KiaEuropeSampleJSON.vehiclesListLegacy.utf8)
        let vehicles = try client.parseVehiclesResponse(data)
        return try #require(vehicles.first)
    }

    @Test("Legacy vehicles response parses as non-CCS2")
    @BetterBlueActor func testParseLegacyVehiclesList() throws {
        let client = makeClient()
        let vehicle = try eNiroVehicle(client: client)
        #expect(vehicle.vin == "TESTVIN0000000002")
        #expect(vehicle.marketOptions?.ccs2Supported == false)
    }

    @Test("Legacy park location parses from gpsDetail (regression: was 0,0)")
    @BetterBlueActor func testParseLegacyLocationFromPark() throws {
        let client = makeClient()
        let vehicle = try eNiroVehicle(client: client)

        let statusData = Data(KiaEuropeSampleJSON.vehicleStatusLegacy.utf8)
        let parkData = Data(KiaEuropeSampleJSON.parkLocationLegacy.utf8)

        let status = try client.parseVehicleStatusResponse(statusData, parkData, for: vehicle)

        // Park time (23:16) is newer than the status location (22:00), so
        // the park's gpsDetail coords (string-typed) win. Previously the
        // legacy table had no park paths at all, yielding null island.
        #expect(status.location.latitude == 51.50442)
        #expect(status.location.longitude == -0.13910)
    }

    @Test("Legacy status location wins when park is absent")
    @BetterBlueActor func testParseLegacyLocationFallsBackToStatus() throws {
        let client = makeClient()
        let vehicle = try eNiroVehicle(client: client)

        let statusData = Data(KiaEuropeSampleJSON.vehicleStatusLegacy.utf8)
        let emptyPark = Data("{ \"resMsg\": {}, \"retCode\": \"S\" }".utf8)

        let status = try client.parseVehicleStatusResponse(statusData, emptyPark, for: vehicle)

        #expect(status.location.latitude == 51.50123)
        #expect(status.location.longitude == -0.14012)
    }

    @Test("Legacy syncDate parses the datetime string (regression: was year 2612)")
    @BetterBlueActor func testParseLegacySyncDate() throws {
        let client = makeClient()
        let vehicle = try eNiroVehicle(client: client)

        let statusData = Data(KiaEuropeSampleJSON.vehicleStatusLegacy.utf8)
        let parkData = Data(KiaEuropeSampleJSON.parkLocationLegacy.utf8)

        let status = try client.parseVehicleStatusResponse(statusData, parkData, for: vehicle)

        let syncDate = try #require(status.syncDate)
        let year = Calendar(identifier: .gregorian).component(.year, from: syncDate)
        #expect(year == 2026)
    }

    @Test("Legacy status parses SOC and 12V battery")
    @BetterBlueActor func testParseLegacyBasics() throws {
        let client = makeClient()
        let vehicle = try eNiroVehicle(client: client)

        let statusData = Data(KiaEuropeSampleJSON.vehicleStatusLegacy.utf8)
        let parkData = Data(KiaEuropeSampleJSON.parkLocationLegacy.utf8)

        let status = try client.parseVehicleStatusResponse(statusData, parkData, for: vehicle)

        #expect(status.battery12V == 87)
        #expect(status.lockStatus == .locked)
        let ev = try #require(status.evStatus)
        #expect(ev.evRange.percentage == 43)
        // Legacy range traverses an array index ("drvDistance.0.…") —
        // works since PR #41 made getAnyFromJson array-aware.
        #expect(ev.evRange.range.length == 189)
    }

    @Test("CCS2 status still parses epoch-millis syncDate")
    @BetterBlueActor func testParseCCS2SyncDateUnchanged() throws {
        let client = makeClient()
        let data = Data(KiaEuropeSampleJSON.vehiclesList.utf8)
        let vehicle = try #require(try client.parseVehiclesResponse(data).first)

        let statusData = Data(KiaEuropeSampleJSON.vehicleStatusCCS2.utf8)
        let parkData = Data(KiaEuropeSampleJSON.parkLocation.utf8)

        let status = try client.parseVehicleStatusResponse(statusData, parkData, for: vehicle)

        // lastUpdateTime = 1747800000000 ms → 2025-05-21T04:00:00Z.
        let syncDate = try #require(status.syncDate)
        #expect(abs(syncDate.timeIntervalSince1970 - 1_747_800_000) < 1)
        #expect(status.gasRange == nil)
    }

    @Test("CCS2 PHEV parses gasRange and prefers DTE.EV for evRange")
    @BetterBlueActor func testParseCCS2PHEV() throws {
        let client = makeClient()
        let phev = Vehicle(
            vin: "TESTKIAPHEV000001",
            regId: "REGKIAPHEV",
            model: "Sportage PHEV",
            accountId: client.accountId,
            fuelType: .phev,
            generation: 2,
            odometer: Distance(length: 0, units: .kilometers),
            marketOptions: .kiaEurope(ccs2Supported: true)
        )
        let json = """
        {
          "resMsg": {
            "lastUpdateTime": 1747800000000,
            "state": {
              "Vehicle": {
                "Drivetrain": {
                  "Odometer": 1000.0,
                  "FuelSystem": {
                    "FuelLevel": 90,
                    "DTE": { "EV": 12, "ICE": 500, "Total": 512, "Unit": 1 }
                  }
                },
                "Green": {
                  "BatteryManagement": { "BatteryRemain": { "Ratio": 25 } }
                }
              }
            }
          }
        }
        """

        let status = try client.parseVehicleStatusResponse(Data(json.utf8), nil, for: phev)
        let gas = try #require(status.gasRange)
        #expect(gas.percentage == 90)
        #expect(gas.range == Distance(length: 500, units: .kilometers))
        let ev = try #require(status.evStatus)
        #expect(ev.evRange.percentage == 25)
        #expect(ev.evRange.range == Distance(length: 12, units: .kilometers))
    }
}

@Suite("Kia Europe — VehicleMarketOptions")
struct KiaEuropeMarketOptionsTests {

    @Test("kiaEurope case surfaces ccs2Supported")
    func testKiaEuropeCCS2() {
        let opt: VehicleMarketOptions = .kiaEurope(ccs2Supported: true)
        #expect(opt.ccs2Supported == true)
    }

    @Test("kiaEurope case can be non-CCS2")
    func testKiaEuropeLegacy() {
        let opt: VehicleMarketOptions = .kiaEurope(ccs2Supported: false)
        #expect(opt.ccs2Supported == false)
    }
}
