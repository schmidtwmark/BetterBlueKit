//
//  HyundaiIndiaTests.swift
//  BetterBlueKit
//
//  Hyundai and Kia India login, parsing and commands. The payloads are responses
//  from a 2024 petrol Creta, as published (already anonymized) in
//  github.com/SwapShaOnline/hkconnect, trimmed to the fields the parser reads.
//

import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import Testing
@testable import BetterBlueKit

private enum Sample {
    static let vehicles = """
    {"retCode":"S","resCode":"0000","resMsg":{"vehicles":[{"vin":"MALTEST0000000001",
    "vehicleId":"VEHICLE-1","vehicleName":"Creta","type":"GN","nickname":"Creta","year":"2024",
    "ccuCCS2ProtocolSupport":0}]}}
    """
    static let status = """
    {"retCode":"S","resCode":"0000","resMsg":{"airCtrlOn":false,"engine":false,"doorLock":false,
    "doorOpen":{"frontLeft":0,"frontRight":0,"backLeft":0,"backRight":0},"trunkOpen":false,
    "airTemp":{"value":"00H","unit":0,"hvacTempType":1},"defrost":false,"acc":false,"hoodOpen":false,
    "transCond":true,"steerWheelHeat":0,"dte":{"value":455,"unit":1},
    "tirePressureLamp":{"tirePressureLampAll":0,"tirePressureLampFL":0,"tirePressureLampFR":0,
    "tirePressureLampRL":0,"tirePressureLampRR":0},
    "battery":{"batState":1,"batSignalReferenceValue":{"batWarning":0}},
    "fuelLevel":63,"washerFluidStatus":false,"sleepModeCheck":false,"time":"20261123161134"}}
    """
    static let location = """
    {"retCode":"S","resMsg":{"coord":{"lat":12.9715987,"lon":77.5945627,"alt":920,"type":0},
    "time":"20261123161131"}}
    """
    static let maintenance = #"{"retCode":"S","resMsg":{"odometer":42412,"mainList":[]}}"#
    static let signIn = #"{"redirectUrl":"https://example.com/oauth2/redirect?code=CODE-1&state=test","upgrade":false}"#
    static let token = #"{"access_token":"access-1","token_type":"Bearer","refresh_token":"refresh-1","expires_in":3600}"#
    static let register = #"{"retCode":"S","resMsg":{"deviceId":"DEVICE-2"}}"#
    static let controlToken = #"{"controlToken":"control-1","expiresTime":600}"#
    /// What Europe's server, on the same platform, answers a wrong PIN
    /// (kia_uvo#1337). `remainCount` is the number of attempts left.
    static let wrongPin = """
    {"errId":"1","errCode":"4003","errMsg":"Invalid values","errBody":{"remainCount":3,"remainTime":300}}
    """
    /// The same refusal as a `resCode`. Not captured anywhere, but
    /// hyundai_kia_connect_api's EU_ERROR_CODE_TABLE.md lists 4003 as InvalidPin.
    static let wrongPinResCode = #"{"retCode":"F","resCode":"4003","resMsg":"Invalid PIN"}"#
    static let accepted = #"{"retCode":"S","resCode":"0000","resMsg":null,"msgId":"cmd-1"}"#
    static let badDevice = #"{"retCode":"F","resCode":"4002","resMsg":"Invalid request body"}"#
}

extension StubServerSuites {

    @Suite("Hyundai India")
    @BetterBlueActor
    struct HyundaiIndiaTests {

        private func client(
            brand: Brand = .hyundai, refreshToken: String? = nil, password: String = "hunter2"
        ) -> HyundaiIndiaAPIClient {
            HyundaiIndiaAPIClient(
                configuration: APIClientConfiguration(
                    region: .india, brand: brand, username: "owner@example.com", password: password,
                    refreshToken: refreshToken, pin: "1234", accountId: UUID(), deviceId: "DEVICE-1"
                ),
                urlSession: StubServer.session()
            )
        }

        private let token = AuthToken(
            accessToken: "access-1", refreshToken: "refresh-1", expiresAt: Date().addingTimeInterval(3600)
        )

        private func creta(ccs2: Bool = false) -> Vehicle {
            Vehicle(
                vin: "MALTEST0000000001", regId: "VEHICLE-1", model: "Creta", accountId: UUID(), fuelType: .gas,
                generation: 2, odometer: Distance(length: 0, units: .kilometers),
                marketOptions: .hyundaiEurope(ccs2Supported: ccs2)
            )
        }

        // MARK: Wiring

        @Test(arguments: [(Brand.hyundai, "HyundaiIndia"), (.kia, "KiaIndia")])
        func `Factory builds the India client as a beta region`(brand: Brand, name: String) throws {
            let built = try createBetterBlueKitAPIClient(configuration: client(brand: brand).configuration)
            #expect((built as? HyundaiIndiaAPIClient)?.apiName == name)
            #expect(supportedRegions(for: brand).contains(.india))
            #expect(betaRegions(for: brand).contains(.india))
        }

        @Test func `Kia registers with its own host and app credentials`() async throws {
            StubServer.reset(["/notifications/register": [(200, Sample.register)]])
            let client = client(brand: .kia)
            _ = try await client.registerDevice()

            let sent = try #require(StubServer.requests.first)
            #expect(sent.host == "prd.in-ccapi.kia.connected-car.io")
            #expect(sent.headers["ccsp-service-id"] == "d0fe4855-7527-4be0-ab6e-a481216c705d")
            #expect(sent.headers["ccsp-application-id"] == "00000000-69cd-4660-b75d-277ae15379dd")
            #expect(StubServer.json(0)?["pushType"] as? String == "APNS")
            #expect(client.configuration.deviceId == "DEVICE-2")
        }

        @Test func `Kia vehicles carry Kia market options`() throws {
            let vehicle = try #require(try client(brand: .kia).parseVehiclesResponse(Data(Sample.vehicles.utf8)).first)
            #expect(vehicle.marketOptions == .kiaEurope(ccs2Supported: false))
        }

        // MARK: Login

        @Test func `Password login exchanges the authorization code`() async throws {
            StubServer.reset([
                "/oauth2/authorize": [(200, "{}")], "/signin": [(200, Sample.signIn)], "/oauth2/token": [(200, Sample.token)]
            ])
            let result = try await client().login()

            #expect(result.accessToken == "access-1")
            #expect(result.refreshToken == "refresh-1")
            #expect(result.isValid)
            #expect(StubServer.paths == [
                "GET /api/v1/user/oauth2/authorize", "POST /api/v1/user/signin", "POST /api/v1/user/oauth2/token"
            ])
            #expect(StubServer.json(1) == ["email": "owner@example.com", "password": "hunter2"])
            #expect(StubServer.requests[2].body.contains("code=CODE-1"))
            #expect(StubServer.requests[2].headers["Stamp"] != nil)
        }

        @Test func `Saved refresh token skips the password`() async throws {
            StubServer.reset(["/oauth2/token": [(200, Sample.token)]])
            _ = try await client(refreshToken: "refresh-0").login()
            #expect(StubServer.requests.map(\.body) == ["grant_type=refresh_token&refresh_token=refresh-0"])
        }

        @Test func `Rejected refresh token falls back to the password`() async throws {
            StubServer.reset([
                "/oauth2/token": [(400, Sample.badDevice), (200, Sample.token)],
                "/oauth2/authorize": [(200, "{}")], "/signin": [(200, Sample.signIn)]
            ])
            let result = try await client(refreshToken: "refresh-0").login()
            #expect(result.accessToken == "access-1")
            #expect(StubServer.paths.contains("POST /api/v1/user/signin"))
        }

        @Test func `Server outage doesn't trigger a password login`() async throws {
            StubServer.reset(["/oauth2/token": [(502, "")]])
            await #expect(throws: APIError.self) { _ = try await client(refreshToken: "refresh-0").login() }
            #expect(StubServer.paths == ["POST /api/v1/user/oauth2/token"])
        }

        /// Brazil's server can send the step with a 400 (hyundai_kia_connect_api#1259).
        @Test(arguments: [200, 400], [(4, "updated terms"), (5, "change your password"), (9, "blocked this account")])
        func `A sign-in step isn't taken for a wrong password`(status: Int, step: (Int, String)) async {
            let answer = #"{"step":\#(step.0),"upgrade":false}"#
            StubServer.reset(["/oauth2/authorize": [(200, "{}")], "/signin": [(status, answer)]])
            let error = await #expect(throws: APIError.self) { _ = try await client().login() }
            #expect(error?.errorType == .general)
            #expect(error?.message.contains(step.1) == true)
        }

        @Test func `An outage during sign-in isn't taken for a wrong password`() async {
            StubServer.reset(["/oauth2/authorize": [(200, "{}")], "/signin": [(503, "")]])
            let error = await #expect(throws: APIError.self) { _ = try await client().login() }
            #expect(error?.code == 503)
        }

        @Test func `Refused sign-in is invalid credentials`() async throws {
            StubServer.reset(["/oauth2/authorize": [(200, "{}")], "/signin": [(400, #"{"errMsg":"no"}"#)]])
            let error = await #expect(throws: APIError.self) { _ = try await client().login() }
            #expect(error?.errorType == .invalidCredentials)
        }

        // MARK: Vehicles and status

        @Test func `Parses the Creta vehicle list`() throws {
            let vehicle = try #require(try client().parseVehiclesResponse(Data(Sample.vehicles.utf8)).first)
            #expect(vehicle.vin == "MALTEST0000000001")
            #expect(vehicle.regId == "VEHICLE-1")
            #expect(vehicle.model == "Creta")
            #expect(vehicle.fuelType == .gas)
            #expect(vehicle.modelYear == 2024)
            #expect(vehicle.marketOptions?.ccs2Supported == false)
        }

        @Test func `Fetches the Creta status`() async throws {
            StubServer.reset([
                "/status/latest": [(200, Sample.status)], "/location/park": [(200, Sample.location)],
                "/setting/alert/maintenance": [(200, Sample.maintenance)]
            ])
            let status = try await client().fetchVehicleStatus(for: creta(), authToken: token, cached: true)

            #expect(status.lockStatus == .unlocked)
            #expect(status.engineOn == false)
            #expect(status.gasRange?.percentage == 63)
            #expect(status.gasRange?.range == Distance(length: 455, units: .kilometers))
            #expect(status.evStatus == nil)
            #expect(status.odometer == Distance(length: 42412, units: .kilometers))
            #expect(status.location.latitude == 12.9715987)
            #expect(status.doorOpen?.anyOpen == false)
            #expect(status.tirePressureWarning?.hasWarning == false)
            #expect(status.climateStatus.airControlOn == false)
            // 16:11:34 IST
            #expect(status.syncDate == ISO8601DateFormatter().date(from: "2026-11-23T10:41:34Z"))
            #expect(StubServer.requests[0].headers["ccsp-device-id"] == "DEVICE-1")
        }

        @Test func `Live refresh survives missing location and odometer`() async throws {
            StubServer.reset(["/status": [(200, Sample.status)]])
            let status = try await client().fetchVehicleStatus(for: creta(), authToken: token, cached: false)
            #expect(StubServer.paths.first == "GET /api/v1/spa/vehicles/VEHICLE-1/status")
            #expect(status.odometer == nil)
            #expect(!status.location.hasCoordinates)
        }

        @Test func `Empty status is an error, not a closed car`() {
            #expect(throws: APIError.self) {
                try client().parseVehicleStatusResponse(Data(#"{"retCode":"S","resMsg":{}}"#.utf8), for: creta())
            }
        }

        @Test func `CCS2 cars are refused before any request`() async {
            StubServer.reset([:])
            let status = await #expect(throws: APIError.self) {
                _ = try await client().fetchVehicleStatus(for: creta(ccs2: true), authToken: token, cached: true)
            }
            let command = await #expect(throws: APIError.self) {
                try await client().sendCommand(for: creta(ccs2: true), command: .lock, authToken: token)
            }
            #expect(status?.errorType == .featureNotSupported)
            #expect(command?.errorType == .featureNotSupported)
            #expect(StubServer.requests.isEmpty)
        }

        @Test func `Maintenance response's vinId is masked in logs`() {
            let redacted = SensitiveDataRedactor.redact(#"{"vinId" : "MALTEST0000000001"}"#)
            #expect(redacted == #"{"vinId":"MAL**********0001"}"#)
        }

        // MARK: Commands

        @Test(arguments: [(true, "close"), (false, "open")])
        func `Lock and unlock use the access token`(lock: Bool, action: String) async throws {
            StubServer.reset(["/control/door": [(200, Sample.accepted)]])
            try await client().sendCommand(for: creta(), command: lock ? .lock : .unlock, authToken: token)
            #expect(StubServer.paths == ["POST /api/v1/spa/vehicles/VEHICLE-1/control/door"])
            #expect(StubServer.json(0) == ["action": action, "deviceId": "DEVICE-1"])
            #expect(StubServer.requests[0].headers["Authorization"] == "Bearer access-1")
        }

        @Test func `Climate start sends the India payload`() async throws {
            StubServer.reset(["/control/engine": [(200, Sample.accepted)]])
            var options = ClimateOptions(preferredUnits: .celsius)
            options.duration = 5
            options.defrost = true
            try await client().sendCommand(for: creta(), command: .startClimate(options), authToken: token)
            #expect(StubServer.paths == ["POST /api/v1/spa/vehicles/VEHICLE-1/control/engine"])
            #expect(StubServer.json(0) == [
                "action": "start", "hvacType": 1, "tempCode": "10H", "unit": "C",
                "options": ["defrost": true, "heating1": 0, "igniOnDuration": 5]
            ])
        }

        @Test func `Climate longer than ten minutes is refused`() async {
            StubServer.reset([:])
            var options = ClimateOptions()
            options.duration = 20
            await #expect(throws: APIError.self) {
                try await client().sendCommand(for: creta(), command: .startClimate(options), authToken: token)
            }
            #expect(StubServer.requests.isEmpty)
        }

        @Test func `Climate stop uses a PIN control token and reuses it`() async throws {
            StubServer.reset([
                "/user/pin": [(200, Sample.controlToken)],
                "/control/engine": [(200, Sample.accepted), (200, Sample.accepted)]
            ])
            let client = client()
            try await client.sendCommand(for: creta(), command: .stopClimate, authToken: token)
            try await client.sendCommand(for: creta(), command: .stopClimate, authToken: token)

            let stop = "POST /api/v2/spa/vehicles/VEHICLE-1/control/engine"
            #expect(StubServer.paths == ["PUT /api/v1/user/pin", stop, stop])
            #expect(StubServer.json(0) == ["deviceId": "DEVICE-1", "pin": "1234"])
            #expect(StubServer.json(1) == ["action": "stop"])
            #expect(StubServer.requests[1].headers["Authorization"] == "Bearer control-1")
            #expect(StubServer.requests[1].headers["AuthorizationCCSP"] == "Bearer control-1")
        }

        @Test(arguments: [Sample.wrongPin, Sample.wrongPinResCode])
        func `Rejected PIN is never sent twice`(refusal: String) async {
            StubServer.reset(["/user/pin": [(400, refusal)]])
            let client = client()
            for _ in 0..<2 {
                let error = await #expect(throws: APIError.self) {
                    try await client.sendCommand(for: creta(), command: .stopClimate, authToken: token)
                }
                #expect(error?.errorType == .invalidPin)
            }
            #expect(StubServer.paths == ["PUT /api/v1/user/pin"])
        }

        @Test func `Overlapping commands send the PIN once`() async throws {
            StubServer.reset([
                "/user/pin": [(200, Sample.controlToken)],
                "/control/engine": [(200, Sample.accepted), (200, Sample.accepted)]
            ])
            let (client, car, token) = (client(), creta(), token)
            async let first: Void = client.sendCommand(for: car, command: .stopClimate, authToken: token)
            async let second: Void = client.sendCommand(for: car, command: .stopClimate, authToken: token)
            _ = try await (first, second)
            #expect(StubServer.paths.filter { $0 == "PUT /api/v1/user/pin" }.count == 1)
        }

        /// Answer number n to the PIN request holds token `control-n`.
        private let numberedTokens = (1...3).map { (200, #"{"controlToken":"control-\#($0)","expiresTime":600}"#) }

        /// Control tokens are bound to a device id, so every climate stop must
        /// send an id and a `numberedTokens` token that belong together.
        private func expectMatchingControlTokens() {
            let issued = StubServer.requests.filter { $0.line == "PUT /api/v1/user/pin" }.enumerated()
                .map { [$1.headers["ccsp-device-id"], "Bearer control-\($0 + 1)"] }
            for stop in StubServer.requests where stop.line.hasSuffix("/control/engine") {
                #expect(issued.contains([stop.headers["ccsp-device-id"], stop.headers["Authorization"]]))
            }
        }

        @Test func `Overlapping commands that both re-register don't share a control token`() async throws {
            StubServer.reset([
                "/user/pin": [(400, Sample.badDevice)] + numberedTokens[1...],
                "/notifications/register": [
                    (200, Sample.register), (200, #"{"retCode":"S","resMsg":{"deviceId":"DEVICE-3"}}"#)
                ],
                "/control/engine": [(200, Sample.accepted), (200, Sample.accepted)]
            ])
            let (client, car, token) = (client(), creta(), token)
            async let first: Void = client.sendCommand(for: car, command: .stopClimate, authToken: token)
            async let second: Void = client.sendCommand(for: car, command: .stopClimate, authToken: token)
            _ = try await (first, second)
            expectMatchingControlTokens()
        }

        @Test func `A control token for the previous device id isn't reused`() async throws {
            StubServer.reset([
                "/user/pin": numberedTokens,
                "/notifications/register": [(200, Sample.register)],
                "/control/engine": [(200, Sample.accepted), (200, Sample.accepted)]
            ])
            let (client, car, token) = (client(), creta(), token)
            async let first: Void = client.sendCommand(for: car, command: .stopClimate, authToken: token)
            // The id changes while the first command waits for its control token.
            _ = try await client.registerDevice()
            try await first
            try await client.sendCommand(for: car, command: .stopClimate, authToken: token)
            expectMatchingControlTokens()
        }

        @Test func `Server fault on the PIN request isn't taken for a wrong PIN`() async throws {
            StubServer.reset([
                "/user/pin": [
                    (400, #"{"retCode":"F","resCode":"9100","resMsg":"Internal error"}"#), (200, Sample.controlToken)
                ],
                "/control/engine": [(200, Sample.accepted)]
            ])
            let client = client()
            let error = await #expect(throws: APIError.self) {
                try await client.sendCommand(for: creta(), command: .stopClimate, authToken: token)
            }
            #expect(error?.errorType == .general)
            try await client.sendCommand(for: creta(), command: .stopClimate, authToken: token)
        }

        @Test func `Invalid device id re-registers and retries once`() async throws {
            StubServer.reset([
                "/control/door": [(400, Sample.badDevice), (200, Sample.accepted)],
                "/notifications/register": [(200, Sample.register)]
            ])
            try await client().sendCommand(for: creta(), command: .lock, authToken: token)
            #expect(StubServer.requests.count == 3)
            #expect(StubServer.json(2) == ["action": "close", "deviceId": "DEVICE-2"])
        }
    }
}
