//
//  AuditRegressionTests.swift
//  BetterBlueKit
//
//  Regression tests for security redaction, parsing, and API fixes.
//

import Foundation
import Testing
@testable import BetterBlueKit

@Suite("Audit Regression Tests")
struct AuditRegressionTests {

    // MARK: - Redaction

    @Test("redactHeaders redacts Kia sid, otpkey, xid, and masks VIN/deviceId")
    func testRedactHeadersSecurity() {
        let headers: [String: String] = [
            "sid": "live-kia-session-id-12345",
            "otpkey": "otp-key-secret",
            "xid": "xid-secret",
            "username": "driver@example.com",
            "vin": "KMHJ3314HMU000001",
            "deviceid": "550E8400-E29B-41D4-A716-446655440000",
            "Content-Type": "application/json"
        ]
        let redacted = SensitiveDataRedactor.redactHeaders(headers)

        #expect(redacted["sid"] == "[REDACTED]")
        #expect(redacted["otpkey"] == "[REDACTED]")
        #expect(redacted["xid"] == "[REDACTED]")
        #expect(redacted["username"] == "[REDACTED]")
        #expect(redacted["vin"] == "KMH**********0001")
        #expect(redacted["deviceid"] == "550E8400…0000")
        #expect(redacted["Content-Type"] == "application/json")
    }

    @Test("redact handles blueLinkServicePin, otp, controlToken, form refresh_token, emailList, multi-label domains")
    func testRedactExpandedBodies() {
        let jsonBody = #"""
        {
            "blueLinkServicePin": "9876",
            "otp": "654321",
            "controlToken": "eu-control-secret",
            "password": "p\"ss\\word",
            "email": "alice@mail.company.com",
            "emailList": ["bob@corp.org"]
        }
        """#
        let redactedJson = SensitiveDataRedactor.redact(jsonBody) ?? ""
        #expect(!redactedJson.contains("9876"))
        #expect(!redactedJson.contains("654321"))
        #expect(!redactedJson.contains("eu-control-secret"))
        #expect(!redactedJson.contains("ss\\word"))
        #expect(!redactedJson.contains("company.com"))
        #expect(redactedJson.contains(#""email":"a***@***.com""#))
        #expect(!redactedJson.contains("bob@corp.org"))
        #expect(redactedJson.contains(#""b***@***.org""#))

        let formBody = "grant_type=refresh_token&refresh_token=RT-SECRET-123&client_secret=CS-SECRET-456"
        let redactedForm = SensitiveDataRedactor.redact(formBody) ?? ""
        #expect(!redactedForm.contains("RT-SECRET-123"))
        #expect(!redactedForm.contains("CS-SECRET-456"))
        #expect(redactedForm.contains("grant_type=refresh_token"))
    }

    // MARK: - HTTPLog stability & extractNumber

    @Test("HTTPLog.id is stable across repeated reads and legacy decoding")
    func testHTTPLogStableID() throws {
        let log = HTTPLog(
            timestamp: Date(),
            accountId: UUID(),
            requestType: .login,
            method: "POST",
            url: "https://example.com",
            requestHeaders: [:],
            requestBody: nil,
            responseStatus: 200,
            responseHeaders: [:],
            responseBody: nil,
            error: nil,
            duration: 0.2
        )
        #expect(log.id == log.id)

        let encoded = try JSONEncoder().encode(log)
        let decoded = try JSONDecoder().decode(HTTPLog.self, from: encoded)
        #expect(decoded.id == log.id)
    }

    @Test("extractNumber rejects JSON booleans for numeric targets")
    func testExtractNumberRejectsBooleans() throws {
        let data = Data(#"{"boolTrue": true, "boolFalse": false, "num": 42}"#.utf8)
        let json = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
        let asIntTrue: Int? = extractNumber(from: json["boolTrue"])
        let asDoubleFalse: Double? = extractNumber(from: json["boolFalse"])
        let asIntNum: Int? = extractNumber(from: json["num"])
        #expect(asIntTrue == nil)
        #expect(asDoubleFalse == nil)
        #expect(asIntNum == 42)
    }

    // MARK: - Canada PHEV gasRange

    @Test("Hyundai Canada PHEV parses gasRange using gasModeRange")
    @BetterBlueActor
    func testCanadaPHEVGasRange() throws {
        let config = APIClientConfiguration(
            region: .canada,
            brand: .hyundai,
            username: "test@example.com",
            password: "pw",
            pin: "1234",
            accountId: UUID()
        )
        let client = HyundaiCanadaAPIClient(configuration: config)
        let phev = Vehicle(
            vin: "TESTCAPHEV0000001",
            regId: "REG1",
            model: "Tucson PHEV",
            accountId: config.accountId,
            fuelType: .phev,
            generation: 2,
            odometer: Distance(length: 1000, units: .kilometers)
        )
        let payload = """
        {
          "responseHeader": { "responseCode": 0 },
          "result": {
            "status": {
              "fuelLevel": 75,
              "evStatus": {
                "batteryStatus": 50,
                "batteryCharge": false,
                "batteryPlugin": 0,
                "batteryPower": { "batteryStndChrgPower": 7.2 },
                "drvDistance": [{
                  "rangeByFuel": {
                    "evModeRange": { "value": 30, "unit": 1 },
                    "gasModeRange": { "value": 450, "unit": 1 },
                    "totalAvailableRange": { "value": 480, "unit": 1 }
                  }
                }]
              }
            }
          }
        }
        """
        let status = try client.parseCanadaVehicleStatusResponse(Data(payload.utf8), for: phev)
        let gas = try #require(status.gasRange)
        #expect(gas.percentage == 75)
        #expect(gas.range == Distance(length: 450, units: .kilometers))
        // Stale charge power must be gated off when not charging.
        #expect(status.evStatus?.chargeSpeed == 0)
    }

    // MARK: - Europe Parsing & Commands

    @Test("Europe CCS2 level-2 steering wheel heat, optional fields, and missing rangeUnit default")
    @BetterBlueActor
    func testEuropeCCS2ParsingEdgeCases() throws {
        let config = APIClientConfiguration(
            region: .europe,
            brand: .kia,
            username: "test@example.com",
            password: "pw",
            pin: "1234",
            accountId: UUID()
        )
        let client = KiaEuropeAPIClient(configuration: config)
        let vehicle = Vehicle(
            vin: "TESTEUCCS20000001",
            regId: "REGEU1",
            model: "EV6",
            accountId: config.accountId,
            fuelType: .electric,
            generation: 2,
            odometer: Distance(length: 0, units: .kilometers),
            marketOptions: .kiaEurope(ccs2Supported: true)
        )
        let payload = """
        {
          "resMsg": {
            "state": {
              "Vehicle": {
                "Drivetrain": {
                  "Odometer": 12000,
                  "FuelSystem": { "DTE": { "Total": 300 } }
                },
                "Green": {
                  "BatteryManagement": { "BatteryRemain": { "Ratio": 80 } }
                },
                "Cabin": {
                  "SteeringWheel": { "Heat": { "State": 2 } },
                  "Door": {
                    "Row1": {
                      "Driver": { "Lock": 0 },
                      "Passenger": { "Lock": 0 }
                    }
                  }
                }
              }
            }
          }
        }
        """
        let status = try client.parseVehicleStatusResponse(Data(payload.utf8), nil, for: vehicle)
        #expect(status.climateStatus.steeringWheelHeatingOn == true)
        #expect(status.lockStatus == .locked) // 2-door payload without Row2 should still be locked
        #expect(status.syncDate == nil) // Missing lastUpdateTime must not fabricate 1970
        #expect(status.battery12V == nil) // Missing 12V must be nil, not 0
        #expect(status.evStatus?.targetSocAC == nil)
        #expect(status.evStatus?.targetSocDC == nil)
        #expect(status.evStatus?.evRange.range.units == .kilometers)
    }

    @Test("Kia Europe legacy parses airControlOn and engineOn via shared Europe parser")
    @BetterBlueActor
    func testKiaEuropeLegacyClimateAndEngine() throws {
        let config = APIClientConfiguration(
            region: .europe,
            brand: .kia,
            username: "test@example.com",
            password: "pw",
            pin: "1234",
            accountId: UUID()
        )
        let client = KiaEuropeAPIClient(configuration: config)
        let vehicle = Vehicle(
            vin: "TESTEULEG00000001",
            regId: "REGEU2",
            model: "Niro EV",
            accountId: config.accountId,
            fuelType: .electric,
            generation: 2,
            odometer: Distance(length: 0, units: .kilometers),
            marketOptions: .kiaEurope(ccs2Supported: false)
        )
        let payload = """
        {
          "resMsg": {
            "vehicleStatusInfo": {
              "odometer": { "value": 5000, "unit": 3 },
              "vehicleStatus": {
                "airCtrlOn": true,
                "engine": true,
                "doorLock": true
              }
            }
          }
        }
        """
        let status = try client.parseVehicleStatusResponse(Data(payload.utf8), nil, for: vehicle)
        #expect(status.climateStatus.airControlOn == true)
        #expect(status.engineOn == true)
        #expect(status.odometer?.units == .miles)
    }

    @Test("Europe CCS2 startClimate encodes seat heat and ventilation levels")
    @BetterBlueActor
    func testEuropeCCS2SeatClimateEncoding() {
        let config = APIClientConfiguration(
            region: .europe,
            brand: .hyundai,
            username: "test@example.com",
            password: "pw",
            pin: "1234",
            accountId: UUID()
        )
        let client = HyundaiEuropeAPIClient(configuration: config)
        var options = ClimateOptions()
        options.frontLeftSeat = 3
        options.frontLeftVentilationEnabled = false // heat high -> 8
        options.frontRightSeat = 2
        options.frontRightVentilationEnabled = true // cool med -> 4
        let (_, body) = client.commandPathAndBody(
            for: .startClimate(options),
            ccs2: true,
            drvSeatLoc: "L"
        )
        let seatInfo = body["seatClimateInfo"] as? [String: Any]
        #expect(seatInfo?["drvSeatClimateState"] as? Int == 8)
        #expect(seatInfo?["psgSeatClimateState"] as? Int == 4)
        #expect(seatInfo?["rlSeatClimateState"] as? Int == 0)
        #expect(seatInfo?["rrSeatClimateState"] as? Int == 0)
    }

    // MARK: - Kia USA 0% Battery & Unrecognized Error Code

    @Test("Kia USA preserves EVStatus at 0% battery and throws on unrecognized error codes")
    @BetterBlueActor
    func testKiaUSAZeroBatteryAndErrors() throws {
        let config = APIClientConfiguration(
            region: .usa,
            brand: .kia,
            username: "test@example.com",
            password: "pw",
            pin: "1234",
            accountId: UUID()
        )
        let client = KiaUSAAPIClient(configuration: config)
        let vehicle = Vehicle(
            vin: "TESTKIAUS00000001",
            regId: "REGKIA1",
            model: "Niro PHEV",
            accountId: config.accountId,
            fuelType: .phev,
            generation: 2,
            odometer: Distance(length: 1000, units: .miles),
            vehicleKey: "key1"
        )
        let zeroBatteryPayload = """
        {
          "status": { "statusCode": 0, "errorCode": 0 },
          "payload": {
            "vehicleInfoList": [{
              "lastVehicleInfo": {
                "vehicleStatusRpt": {
                  "vehicleStatus": {
                    "doorLock": true,
                    "evStatus": {
                      "batteryStatus": 0,
                      "batteryCharge": true,
                      "batteryPlugin": 2,
                      "realTimePower": 3.3
                    }
                  }
                }
              }
            }]
          }
        }
        """
        let status = try client.parseVehicleStatusResponse(Data(zeroBatteryPayload.utf8), for: vehicle)
        let ev = try #require(status.evStatus)
        #expect(ev.evRange.percentage == 0)
        #expect(ev.charging == true)

        let errorPayload = Data(#"{"status": {"statusCode": 1, "errorType": 1, "errorCode": 9001, "errorMessage": "Command rejected"}}"#.utf8)
        #expect(throws: APIError.self) {
            try client.checkForKiaErrors(data: errorPayload)
        }
    }

    // MARK: - BetterBlue#135 Legacy EU Seat Heating & PR #57 Hardening

    @Test("Legacy EU startClimate uses heating1, omits unsupported keys, and encodes seatHeaterVentCMD with RHD swap (BetterBlue#135)")
    @BetterBlueActor
    func testLegacyEUSeatClimateEncoding() {
        let config = APIClientConfiguration(
            region: .europe,
            brand: .hyundai,
            username: "test@example.com",
            password: "pw",
            pin: "1234",
            accountId: UUID()
        )
        let client = HyundaiEuropeAPIClient(configuration: config)

        var options = ClimateOptions()
        options.steeringWheel = 1
        options.rearDefrost = true
        options.frontLeftSeat = 3 // heat high -> 8
        options.frontRightSeat = 1 // heat low -> 6
        options.rearLeftSeat = 2 // heat med -> 7
        options.rearRightSeat = 0

        let (pathLHD, bodyLHD) = client.commandPathAndBody(
            for: .startClimate(options),
            ccs2: false,
            drvSeatLoc: "L"
        )
        #expect(pathLHD == "control/temperature")
        let optsLHD = bodyLHD["options"] as? [String: Any]
        #expect(optsLHD?["heating1"] as? Int == 4)
        #expect(optsLHD?["wheelHeating"] == nil)
        #expect(optsLHD?["sideRearMirrorHeating"] == nil)
        let seatsLHD = optsLHD?["seatHeaterVentCMD"] as? [String: Int]
        #expect(seatsLHD?["drvSeatOptCmd"] == 8)
        #expect(seatsLHD?["astSeatOptCmd"] == 6)
        #expect(seatsLHD?["rlSeatOptCmd"] == 7)
        #expect(seatsLHD?["rrSeatOptCmd"] == nil)

        // RHD swaps driver/assistant front seats (e.g. Ireland/UK 2022 Kona)
        let (_, bodyRHD) = client.commandPathAndBody(
            for: .startClimate(options),
            ccs2: false,
            drvSeatLoc: "R"
        )
        let optsRHD = bodyRHD["options"] as? [String: Any]
        let seatsRHD = optsRHD?["seatHeaterVentCMD"] as? [String: Int]
        #expect(seatsRHD?["drvSeatOptCmd"] == 6)
        #expect(seatsRHD?["astSeatOptCmd"] == 8)

        // When all seats are off, omit seatHeaterVentCMD and unsupported keys for compatibility
        let offOptions = ClimateOptions()
        let (_, bodyOff) = client.commandPathAndBody(
            for: .startClimate(offOptions),
            ccs2: false,
            drvSeatLoc: "L"
        )
        let optsOff = bodyOff["options"] as? [String: Any]
        #expect(optsOff?["heating1"] as? Int == 0)
        #expect(optsOff?["wheelHeating"] == nil)
        #expect(optsOff?["sideRearMirrorHeating"] == nil)
        #expect(optsOff?["seatHeaterVentCMD"] == nil)
    }

    @Test("CCS2 cable-connected unknown plug type and Charging.State + numeric epoch timestamp (PR #57)")
    @BetterBlueActor
    func testCCS2CableStateAndChargingState() throws {
        let config = APIClientConfiguration(
            region: .europe,
            brand: .kia,
            username: "test@example.com",
            password: "pw",
            pin: "1234",
            accountId: UUID()
        )
        let client = KiaEuropeAPIClient(configuration: config)
        let vehicle = Vehicle(
            vin: "TESTCCS2CABLE0001",
            regId: "REGCCS2",
            model: "EV9",
            accountId: config.accountId,
            fuelType: .electric,
            generation: 3,
            odometer: Distance(length: 0, units: .kilometers),
            marketOptions: .kiaEurope(ccs2Supported: true)
        )
        let payload = """
        {
          "resMsg": {
            "lastUpdateTime": 1765275700000,
            "state": {
              "Vehicle": {
                "Drivetrain": {
                  "Odometer": 1500,
                  "FuelSystem": { "DTE": { "Total": 320, "Unit": 1 } }
                },
                "Green": {
                  "BatteryManagement": { "BatteryRemain": { "Ratio": 75 } },
                  "ChargingInformation": {
                    "ConnectorFastening": { "State": 1 },
                    "Charging": { "State": 0, "RemainTime": 45 },
                    "TargetSoC": { "Standard": 80, "Quick": 90 }
                  }
                }
              }
            }
          }
        }
        """
        let status = try client.parseVehicleStatusResponse(Data(payload.utf8), nil, for: vehicle)
        let ev = try #require(status.evStatus)
        #expect(ev.pluggedIn == true)
        #expect(ev.knownPlugType == nil)
        #expect(ev.currentTargetSOC == nil)
        #expect(ev.targetSocAC == 80)
        #expect(ev.targetSocDC == 90)
        // Explicit Charging.State = 0 overrides stale RemainTime = 45
        #expect(ev.charging == false)
        #expect(status.syncDate == Date(timeIntervalSince1970: 1_765_275_700))

        // Codable round-trip preserves unknown-plug state without a new stored property
        let encoded = try JSONEncoder().encode(ev)
        let decoded = try JSONDecoder().decode(VehicleStatus.EVStatus.self, from: encoded)
        #expect(decoded.pluggedIn == true)
        #expect(decoded.knownPlugType == nil)
        #expect(decoded.currentTargetSOC == nil)
    }

    @Test("Redactor handles embedded JSON trailing backslash, JWTs, and APIError.init redaction (PR #57)")
    func testEmbeddedBackslashAndAPIErrorRedaction() throws {
        // Real JSON-inside-JSON with a password ending in a backslash (`secret\`)
        let inner = try String(
            decoding: JSONSerialization.data(
                withJSONObject: ["password": #"secret\"#, "refresh_token": "rt-12345"],
                options: [.sortedKeys]
            ),
            as: UTF8.self
        )
        let embedded = try String(
            decoding: JSONSerialization.data(withJSONObject: ["detail": inner]),
            as: UTF8.self
        )
        let redacted = SensitiveDataRedactor.redact(embedded) ?? ""
        #expect(!redacted.contains("secret"))
        #expect(!redacted.contains("rt-12345"))

        let jwtErr = APIError(message: "Bad token eyJhbGciOiJIUzI1NiJ9.eyJzdWIiOiIxMjM0NTY3ODkwIn0.signature123")
        #expect(!jwtErr.message.contains("eyJhbGci"))
        #expect(jwtErr.message.contains("[REDACTED]"))
    }

    @Test("EuropeCCIRefresh coalesces concurrent calls and delivers rotation even on failure (PR #57)")
    @BetterBlueActor
    func testEuropeCCIRefreshCoalescingAndRotation() async throws {
        let accountId = UUID()
        let key = EuropeCCIRefresh.Key(accountId: accountId, brand: .hyundai, refreshToken: "old-rt")
        final class Box: @unchecked Sendable {
            var rotationsA: [String] = []
            var rotationsB: [String] = []
            var adoptedA: [String] = []
            var adoptedB: [String] = []
            var operationCount = 0
        }
        let box = Box()
        let clientA = NSObject()
        let clientB = NSObject()

        let taskA = Task { @BetterBlueActor in
            try await EuropeCCIRefresh.run(
                for: key,
                clientId: ObjectIdentifier(clientA),
                notifyRotation: { box.rotationsA.append($0) },
                adoptRotation: { box.adoptedA.append($0) },
                operation: { recordRotation in
                    box.operationCount += 1
                    try await Task.sleep(for: .milliseconds(30))
                    recordRotation("new-rotated-rt")
                    throw APIError.serverError("CCS exchange failed")
                }
            )
        }
        let taskB = Task { @BetterBlueActor in
            try await EuropeCCIRefresh.run(
                for: key,
                clientId: ObjectIdentifier(clientB),
                notifyRotation: { box.rotationsB.append($0) },
                adoptRotation: { box.adoptedB.append($0) },
                operation: { _ in
                    box.operationCount += 1
                    return AuthToken(accessToken: "should-not-run", refreshToken: "", expiresAt: .distantFuture)
                }
            )
        }

        let resA = await taskA.result
        let resB = await taskB.result
        if case .success = resA { Issue.record("Expected failure from taskA") }
        if case .success = resB { Issue.record("Expected failure from taskB") }

        #expect(box.operationCount == 1)
        #expect(box.rotationsA == ["new-rotated-rt"])
        #expect(box.rotationsB == ["new-rotated-rt"])
        #expect(box.adoptedA == ["new-rotated-rt"])
        #expect(box.adoptedB == ["new-rotated-rt"])
    }

    @Test("Hyundai Canada uses clean SPA mobile app headers without browser portal headers (BetterBlue#113)")
    @BetterBlueActor
    func testHyundaiCanadaAppHeaderProfile() {
        let config = APIClientConfiguration(
            region: .canada,
            brand: .hyundai,
            username: "test@example.com",
            password: "pw",
            pin: "1234",
            accountId: UUID(),
            deviceId: "TEST-DEVICE-ID"
        )
        let client = HyundaiCanadaAPIClient(configuration: config)
        let token = AuthToken(accessToken: "tok", refreshToken: "", expiresAt: .distantFuture)

        let base = client.headers()
        #expect(base["User-Agent"] == "okhttp/4.12.0")
        #expect(base["from"] == "SPA")
        #expect(base["deviceid"] == "TEST-DEVICE-ID")
        #expect(base["Origin"] == nil)
        #expect(base["Referer"] == nil)
        #expect(base["Sec-Fetch-Mode"] == nil)

        let remote = client.remoteFunctionHeaders(authToken: token, vehicleId: "veh-1", pAuth: "pauth-1")
        #expect(remote["Referer"] == nil)
        #expect(remote["from"] == "SPA")
        #expect(remote["Pauth"] == "pauth-1")
    }
}
