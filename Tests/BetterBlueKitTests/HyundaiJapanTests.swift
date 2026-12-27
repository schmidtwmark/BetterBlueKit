//
//  HyundaiJapanTests.swift
//  BetterBlueKit
//
//  Hyundai Japan. No request here reaches a real server, and there is no
//  public capture of a Japanese car: every payload is synthetic, adapted from
//  the tests of the two MIT-licensed Home Assistant integrations.
//

import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import Testing
@testable import BetterBlueKit

private enum Sample {
    static let signIn = """
    {"redirectUrl":"https://ccs-apigw.hyundaijapan.com:8080/api/v1/user/oauth2/redirect?code=CODE-1"}
    """
    static let token = """
    {"access_token":"ACCESS-1","token_type":"Bearer","refresh_token":"REFRESH-1","expires_in":3600}
    """
    // hyundaijp tests/api/test_jp_api.py, test_discovery_requires_profile_protocol_and_uses_tokyo
    static let vehicles = """
    {"retCode":"S","resCode":"0000","resMsg":{"vehicles":[{"vehicleId":"VEHICLE-1","type":"EV",
    "vehicleName":"IONIQ","nickname":"My car"}]}}
    """
    static let profile = """
    {"retCode":"S","resMsg":{"vinInfo":[{"basic":{"vin":"SYNTHETICVIN00001","modelName":"IONIQ 5",
    "ccuCCS2ProtocolSupport":2},"option":{"drvSeatLoc":"R","hvacTempType":1,"clmtCtrlOption":1,
    "seatHeaterVent":{"drvSeatHeat":1,"astSeatHeat":1}}}]}}
    """
    // hyundaijp tests/api/test_temperature_profile_table.py
    static let heaterProfile = """
    {"retCode":"S","resMsg":{"vinInfo":[{"basic":{"vin":"SYNTHETICVIN00001","ccuCCS2ProtocolSupport":0},
    "option":{"hvacTempType":4,"strgWhlHeatOption":"2"}}]}}
    """
    static let untypedProfile = """
    {"retCode":"S","resMsg":{"vinInfo":[{"basic":{"vin":"SYNTHETICVIN00001","ccuCCS2ProtocolSupport":1},
    "option":{"drvSeatLoc":"R"}}]}}
    """
    // ha_hyundai_jp tests/conftest.py, ccs2_body; `Location.Date` as in hyundai_kia_connect_api's captures
    static let ccs2 = """
    {"retCode":"S","resCode":"0000","resMsg":{"state":{"Vehicle":{"Date":"20261012010000.123","DrivingReady":0,
    "Drivetrain":{"Odometer":10908.5,"FuelSystem":{"DTE":{"Total":601.5,"Unit":1}}},
    "Green":{"BatteryManagement":{"BatteryRemain":{"Ratio":73}}},
    "Cabin":{"Door":{"Row1":{"Driver":{"Lock":0,"Open":1},"Passenger":{"Lock":0,"Open":0}},
    "Row2":{"Left":{"Lock":0,"Open":0},"Right":{"Lock":0,"Open":0}}}},
    "Location":{"Date":"20261012005500.000","GeoCoord":{"Latitude":35.0,"Longitude":139.0}}}}}}
    """
    // hyundaijp tests/api/test_legacy_telemetry_replay.py
    static let legacy = """
    {"retCode":"S","resCode":"0000","resMsg":{"vehicleStatusInfo":{"vehicleStatus":{"time":"20261106100000",
    "odometer":{"value":100,"unit":1},"engine":false,"airTemp":{"value":"0CH","unit":0},"doorLock":true,
    "doorOpen":{"frontLeft":false,"frontRight":true,"backLeft":false,"backRight":false}},
    "vehicleLocation":{"coord":{"lat":35.0,"lon":139.0},"time":"20261106100000"}}}}
    """
    static let location = """
    {"retCode":"S","resMsg":{"gpsDetail":{"coord":{"lat":35.6812,"lon":139.7671},"time":"20261106100000"}}}
    """
    static let targets = """
    {"retCode":"S","resMsg":{"targetSOClist":[{"plugType":0,"targetSOClevel":80},
    {"plugType":2,"targetSOClevel":90}]}}
    """
    static let controlToken = #"{"controlToken":"control-1","expiresTime":600}"#
    // Europe's server, on the same platform (kia_uvo#1337)
    static let wrongPin = #"{"errId":"1","errCode":"4003","errMsg":"Invalid values"}"#
    static let accepted = #"{"retCode":"S","resCode":"0000","msgId":"cmd-1"}"#
    static let timedOut = #"{"retCode":"F","resCode":"4081","resMsg":"timeout"}"#
    static let badDevice = #"{"retCode":"F","resCode":"4002","resMsg":"Invalid request body"}"#
    static let register = #"{"retCode":"S","resMsg":{"deviceId":"DEVICE-2"}}"#
}

extension StubServerSuites {

    @Suite("Hyundai Japan")
    @BetterBlueActor
    struct HyundaiJapanTests {

        private func client(
            password: String = "hunter2", pin: String = "1234", accountId: UUID = UUID(),
            logSink: HTTPLogSink? = nil
        ) -> HyundaiJapanAPIClient {
            let client = HyundaiJapanAPIClient(
                configuration: APIClientConfiguration(
                    region: .japan, brand: .hyundai, username: "owner@example.com", password: password,
                    pin: pin, accountId: accountId, logSink: logSink, deviceId: "DEVICE-1"
                ),
                urlSession: StubServer.session()
            )
            client.ccs2ForceRefreshDelay = 0
            return client
        }

        private let token = AuthToken(
            accessToken: "access-1", refreshToken: "refresh-1", expiresAt: Date().addingTimeInterval(3600)
        )

        private func car(ccs2: Bool) -> Vehicle {
            Vehicle(
                vin: "SYNTHETICVIN00001", regId: "VEHICLE-1", model: "Test", accountId: UUID(), fuelType: .electric,
                generation: 2, odometer: Distance(length: 0, units: .kilometers),
                marketOptions: .hyundaiEurope(ccs2Supported: ccs2)
            )
        }

        private func climate(_ value: Double, _ units: Temperature.Units = .celsius) -> ClimateOptions {
            var options = ClimateOptions()
            options.temperature = Temperature(value: value, units: units)
            return options
        }

        /// The climate body sent for `options` to a car with this profile.
        private func climateBody(_ options: ClimateOptions, profile: String) async throws -> NSDictionary {
            StubServer.reset([
                "/profile": [(200, profile)], "/user/pin": [(200, Sample.controlToken)],
                "/control/temperature": [(200, Sample.accepted)]
            ])
            try await client().sendCommand(for: car(ccs2: true), command: .startClimate(options), authToken: token)
            return try #require(StubServer.json(2))
        }

        // MARK: Wiring

        @Test func `Factory builds the Japan client as a beta region that needs a PIN`() throws {
            let built = try createBetterBlueKitAPIClient(configuration: client().configuration)
            #expect(built is HyundaiJapanAPIClient)
            #expect(supportedRegions(for: .hyundai).contains(.japan))
            #expect(betaRegions(for: .hyundai).contains(.japan))
            #expect(!supportedRegions(for: .kia).contains(.japan))
            #expect(!supportedRegions(for: .genesis).contains(.japan))
            #expect(requiresPin(brand: .hyundai, region: .japan))
            #expect(Region(rawValue: "JP")?.displayName == "Japan")
        }

        // MARK: Sign-in

        @Test func `Signs in after setting the session language`() async throws {
            StubServer.reset([
                "/oauth2/authorize": [(200, "{}")], "/user/language": [(200, "{}")],
                "/signin": [(200, Sample.signIn)], "/oauth2/token": [(200, Sample.token)]
            ])
            let authToken = try await client().login()
            #expect(authToken.accessToken == "ACCESS-1")
            #expect(StubServer.paths == [
                "GET /api/v1/user/oauth2/authorize", "POST /api/v1/user/language",
                "POST /api/v1/user/signin", "POST /api/v1/user/oauth2/token"
            ])
            #expect(StubServer.requests[0].query?.contains("lang=ja") == true)
            #expect(StubServer.json(1) == ["lang": "ja"])
            #expect(StubServer.json(2) == [
                "email": "owner@example.com", "password": "hunter2", "mobileNum": ""
            ])
            #expect(StubServer.requests[3].body.contains("code=CODE-1"))
            #expect(StubServer.requests[0].host == "ccs-apigw.hyundaijapan.com")
        }

        @Test(arguments: [("4006", "locked"), ("4016", "migrated")])
        func `A locked or unmigrated account isn't called a wrong password`(code: String, word: String) async {
            StubServer.reset([
                "/oauth2/authorize": [(200, "{}")], "/user/language": [(200, "{}")],
                "/signin": [(400, "{\"errCode\":\"\(code)\"}")]
            ])
            let error = await #expect(throws: APIError.self) { _ = try await client().login() }
            #expect(error?.errorType == .general)
            #expect(error?.message.contains(word) == true)
        }

        @Test func `A wrong password is still reported as one`() async {
            StubServer.reset([
                "/oauth2/authorize": [(200, "{}")], "/user/language": [(200, "{}")],
                "/signin": [(400, #"{"errCode":"4003"}"#)]
            ])
            let error = await #expect(throws: APIError.self) { _ = try await client().login() }
            #expect(error?.errorType == .invalidCredentials)
        }

        // MARK: Vehicles

        @Test func `Takes VIN, protocol and model from each car's profile`() async throws {
            StubServer.reset(["/vehicles": [(200, Sample.vehicles)], "/profile": [(200, Sample.profile)]])
            let vehicles = try await client().fetchVehicles(authToken: token)
            let vehicle = try #require(vehicles.first)
            #expect(vehicles.count == 1)
            #expect(vehicle.vin == "SYNTHETICVIN00001")
            #expect(vehicle.regId == "VEHICLE-1")
            #expect(vehicle.model == "IONIQ 5")
            #expect(vehicle.fuelType == .electric)
            #expect(vehicle.marketOptions == .hyundaiEurope(ccs2Supported: true))
            #expect(StubServer.paths == [
                "GET /api/v1/spa/vehicles", "GET /api/v1/spa/vehicles/VEHICLE-1/profile"
            ])
            let sent = StubServer.requests[0]
            // Japan's app, not the India default.
            #expect(sent.headers["ccsp-service-id"] == "e084c0e4-fcfe-47e3-99c9-36eb93593737")
            #expect(sent.headers["ccsp-application-id"] == "8be122e0-b0d9-40b5-a46e-67b25194ba88")
            #expect(sent.headers["offset"] == "9")
            #expect(sent.headers["Stamp"] != nil)
        }

        @Test func `A profile without a protocol number isn't guessed at`() async {
            let unset = Sample.profile.replacingOccurrences(
                of: #""ccuCCS2ProtocolSupport":2"#, with: #""ccuCCS2ProtocolSupport":null"#
            )
            StubServer.reset(["/vehicles": [(200, Sample.vehicles)], "/profile": [(200, unset)]])
            await #expect(throws: APIError.self) {
                _ = try await client().fetchVehicles(authToken: token)
            }
        }

        // MARK: Status

        @Test func `CCS2 status maps the right-hand-drive doors and reads UTC`() async throws {
            StubServer.reset([
                "/profile": [(200, Sample.profile)], "/ccs2/carstatus/latest": [(200, Sample.ccs2)],
                "/location/park": [(200, Sample.location)]
            ])
            let status = try await client().fetchVehicleStatus(for: car(ccs2: true), authToken: token, cached: true)
            #expect(status.doorOpen == .init(frontLeft: false, frontRight: true, backLeft: false, backRight: false))
            #expect(status.lockStatus == .locked)
            #expect(status.evStatus?.evRange.percentage == 73)
            #expect(status.location.latitude == 35.6812)
            // `Date` carries milliseconds, so compare to the second.
            let synced = try #require(status.syncDate)
            let expected = try #require(ISO8601DateFormatter().date(from: "2026-10-12T01:00:00Z"))
            #expect(abs(synced.timeIntervalSince(expected)) < 1)
            // The profile's own number, which the profile request can't know yet.
            #expect(StubServer.requests.map { $0.headers["ccuCCS2ProtocolSupport"] } == [nil, "2", "2"])
        }

        @Test func `Every request for a stored car is logged with its VIN`() async throws {
            nonisolated(unsafe) var logs: [HTTPLog] = []
            StubServer.reset(["/profile": [(200, Sample.profile)], "/ccs2/carstatus/latest": [(200, Sample.ccs2)]])
            _ = try await client(logSink: { logs.append($0) })
                .fetchVehicleStatus(for: car(ccs2: true), authToken: token, cached: true)
            #expect(logs.map(\.vin) == Array(repeating: "SYNTHETICVIN00001", count: 3))
        }

        /// Latitude kept when `status` has a position (35.0) and the car
        /// parked at 35.6812 at `parked`, Tokyo time.
        private func latitude(_ status: String, ccs2: Bool, parked: String) throws -> Double {
            let location = Sample.location.replacingOccurrences(of: "20261106100000", with: parked)
            return try client().parseVehicleStatusResponse(
                Data(status.utf8), location: Data(location.utf8), for: car(ccs2: ccs2)
            ).location.latitude
        }

        // The CCS2 position is from 00:55 UTC, 09:55 in Tokyo; the older cars' is from 10:00 there.
        @Test(arguments: [
            (true, "20261012095000", 35.0), (true, "20261012100000", 35.6812),
            (false, "20261106095500", 35.0), (false, "20261106100500", 35.6812)
        ])
        func `The parked position replaces only an older one`(ccs2: Bool, parked: String, kept: Double) throws {
            #expect(try latitude(ccs2 ? Sample.ccs2 : Sample.legacy, ccs2: ccs2, parked: parked) == kept)
        }

        @Test func `An undated status position is kept, and a missing one is filled in`() throws {
            let undated = Sample.ccs2.replacingOccurrences(of: #""Date":"20261012005500.000","#, with: "")
            #expect(try latitude(undated, ccs2: true, parked: "20261106100000") == 35.0)
            let nowhere = Sample.ccs2.replacingOccurrences(
                of: #""Latitude":35.0,"Longitude":139.0"#, with: #""Latitude":0,"Longitude":0"#
            )
            #expect(try latitude(nowhere, ccs2: true, parked: "20200101000000") == 35.6812)
        }

        private var leftHandDrive: String {
            Sample.profile.replacingOccurrences(of: #""drvSeatLoc":"R""#, with: #""drvSeatLoc":"L""#)
        }

        @Test func `A left-hand-drive car's doors aren't swapped`() async throws {
            StubServer.reset(["/profile": [(200, leftHandDrive)], "/ccs2/carstatus/latest": [(200, Sample.ccs2)]])
            let status = try await client().fetchVehicleStatus(for: car(ccs2: true), authToken: token, cached: true)
            #expect(status.doorOpen == .init(frontLeft: true, frontRight: false, backLeft: false, backRight: false))
        }

        @Test func `A left-hand-drive car's right front seat is the passenger's`() async throws {
            var options = climate(22)
            options.frontRightSeat = 3
            let body = try await climateBody(options, profile: leftHandDrive)
            #expect(body["drvSeatLoc"] as? String == "L")
            #expect(body["seatClimateInfo"] as? NSDictionary == ["psgSeatClimateState": 8])
        }

        @Test func `Older cars' status uses Tokyo time and the profile's temperature scale`() async throws {
            StubServer.reset([
                "/profile": [(200, Sample.profile)], "/status/latest": [(200, Sample.legacy)]
            ])
            let status = try await client().fetchVehicleStatus(for: car(ccs2: false), authToken: token, cached: true)
            #expect(StubServer.paths[1] == "GET /api/v1/spa/vehicles/VEHICLE-1/status/latest")
            #expect(status.syncDate == ISO8601DateFormatter().date(from: "2026-11-06T01:00:00Z"))
            // "0CH" is six half-degrees above 17°C.
            #expect(status.climateStatus.temperature == Temperature(value: 20, units: .celsius))
            #expect(status.odometer == Distance(length: 100, units: .kilometers))
            #expect(status.lockStatus == .locked)
            #expect(status.doorOpen?.frontRight == true)
            // No parked position: the status's own is kept.
            #expect(status.location.latitude == 35.0)
        }

        @Test func `An out-of-range temperature code is no reading`() async throws {
            let noReading = Sample.legacy.replacingOccurrences(of: #""0CH""#, with: #""FEH""#)
            StubServer.reset(["/profile": [(200, Sample.profile)], "/status/latest": [(200, noReading)]])
            let status = try await client().fetchVehicleStatus(for: car(ccs2: false), authToken: token, cached: true)
            let unset = Temperature.Units.fahrenheit.convert(Temperature.minimum, to: .celsius)
            #expect(status.climateStatus.temperature == Temperature(value: unset, units: .celsius))
        }

        /// The CCS2 or legacy snapshot, and the same one after the car reports.
        private func snapshots(ccs2: Bool) -> (path: String, old: String, new: String) {
            ccs2
                ? ("ccs2/carstatus/latest", Sample.ccs2,
                   Sample.ccs2.replacingOccurrences(of: "20261012010000.123", with: "20261012020000.000"))
                : ("status/latest", Sample.legacy,
                   Sample.legacy.replacingOccurrences(of: #""vehicleStatus":{"time":"20261106100000""#,
                                                      with: #""vehicleStatus":{"time":"20261106110000""#))
        }

        /// A forced refresh of a car whose snapshot reads answer in this order.
        private func refresh(ccs2: Bool, reads: [String]) async throws -> VehicleStatus {
            StubServer.reset([
                "/profile": [(200, Sample.profile)], "/user/pin": [(200, Sample.controlToken)],
                "/ccs2/carstatus": [(200, Sample.accepted)],
                "/\(snapshots(ccs2: ccs2).path)": reads.map { (200, $0) }
            ])
            return try await client().fetchVehicleStatus(for: car(ccs2: ccs2), authToken: token, cached: false)
        }

        @Test(arguments: [true, false])
        func `Refresh wakes the car with the control token, then reads a newer snapshot`(ccs2: Bool) async throws {
            let snapshot = snapshots(ccs2: ccs2)
            let status = try await refresh(ccs2: ccs2, reads: [snapshot.old, snapshot.new])
            let expected = ccs2 ? "2026-10-12T02:00:00Z" : "2026-11-06T02:00:00Z"
            #expect(status.syncDate == ISO8601DateFormatter().date(from: expected))
            let read = "GET /api/v1/spa/vehicles/VEHICLE-1/\(snapshot.path)"
            #expect(StubServer.paths.prefix(5) == [
                "GET /api/v1/spa/vehicles/VEHICLE-1/profile", read, "PUT /api/v1/user/pin",
                "GET /api/v2/spa/vehicles/VEHICLE-1/ccs2/carstatus", read
            ])
            #expect(StubServer.requests[3].headers["Authorization"] == "Bearer control-1")
            #expect(StubServer.requests[3].headers["AuthorizationCCSP"] == nil)
            #expect(StubServer.requests[4].headers["Authorization"] == "Bearer access-1")
        }

        @Test func `A dead device id is replaced before a refresh sends the PIN`() async throws {
            let snapshot = snapshots(ccs2: true)
            StubServer.reset([
                "/profile": [(200, Sample.profile)], "/notifications/register": [(200, Sample.register)],
                "/ccs2/carstatus/latest": [(400, Sample.badDevice), (200, snapshot.old), (200, snapshot.new)],
                "/user/pin": [(200, Sample.controlToken)], "/ccs2/carstatus": [(200, Sample.accepted)]
            ])
            _ = try await client().fetchVehicleStatus(for: car(ccs2: true), authToken: token, cached: false)
            let pin = try #require(StubServer.paths.firstIndex(of: "PUT /api/v1/user/pin"))
            #expect(StubServer.json(pin) == ["deviceId": "DEVICE-2", "pin": "1234"])
        }

        @Test func `An expired token ends a refresh before it sends the PIN`() async {
            StubServer.reset(["/profile": [(200, Sample.profile)], "/ccs2/carstatus/latest": [(401, "{}")]])
            let error = await #expect(throws: APIError.self) {
                _ = try await client().fetchVehicleStatus(for: car(ccs2: true), authToken: token, cached: false)
            }
            #expect(error?.errorType == .invalidCredentials)
            #expect(!StubServer.paths.contains("PUT /api/v1/user/pin"))
        }

        /// A forced refresh as the app runs one in the background: with a new client.
        private func backgroundRefresh(account: UUID, pin: String = "1234") async throws {
            _ = try await client(pin: pin, accountId: account)
                .fetchVehicleStatus(for: car(ccs2: true), authToken: token, cached: false)
        }

        /// The server refuses the first PIN it is sent and takes the next two.
        private func refuseFirstPin(with refusal: String = Sample.wrongPin) {
            let snapshot = snapshots(ccs2: true)
            StubServer.reset([
                "/profile": Array(repeating: (200, Sample.profile), count: 3),
                "/ccs2/carstatus/latest": [snapshot.old, snapshot.old, snapshot.new].map { (200, $0) },
                "/user/pin": [(400, refusal), (200, Sample.controlToken), (200, Sample.controlToken)],
                "/ccs2/carstatus": [(200, Sample.accepted)], "/control/door": [(200, Sample.accepted)]
            ])
        }

        // hyundaijp tests/api/test_jp_api.py, test_invalid_value_is_classified_in_request_context
        @Test(arguments: [Sample.wrongPin, #"{"retCode":"F","resCode":"4003"}"#])
        func `A refused PIN isn't sent again by the next refresh`(refusal: String) async {
            let account = UUID()
            refuseFirstPin(with: refusal)
            for _ in 0..<2 {
                let error = await #expect(throws: APIError.self) { try await backgroundRefresh(account: account) }
                #expect(error?.errorType == .invalidPin)
            }
            #expect(StubServer.paths.filter { $0 == "PUT /api/v1/user/pin" }.count == 1)
        }

        @Test func `An edited PIN is sent by the next refresh`() async throws {
            let account = UUID()
            refuseFirstPin()
            await #expect(throws: APIError.self) { try await backgroundRefresh(account: account) }
            try await backgroundRefresh(account: account, pin: "4321")
        }

        // The saved PIN can become the right one, if the owner changes theirs with Hyundai.
        @Test func `A command tries a refused PIN, and refreshes send it again once it passes`() async throws {
            let account = UUID()
            refuseFirstPin()
            await #expect(throws: APIError.self) { try await backgroundRefresh(account: account) }
            try await client(accountId: account).sendCommand(for: car(ccs2: true), command: .lock, authToken: token)
            try await backgroundRefresh(account: account)
        }

        @Test(arguments: [true, false])
        func `An unchanged snapshot isn't passed off as fresh status`(ccs2: Bool) async {
            let old = snapshots(ccs2: ccs2).old
            let error = await #expect(throws: APIError.self) {
                _ = try await refresh(ccs2: ccs2, reads: [old, old])
            }
            #expect(error?.errorType == .serverError)
        }

        // The server's own `lastUpdateTime` isn't when the car reported, and an
        // empty `Vehicle` would read as a car with a flat battery.
        @Test(arguments: [
            Sample.ccs2.replacingOccurrences(of: #""Date":"20261012010000.123","#, with: "")
                .replacingOccurrences(of: #""state":"#, with: #""lastUpdateTime":"20271012010000","state":"#),
            #"{"retCode":"S","resMsg":{"state":{"Vehicle":{}}}}"#
        ])
        func `A CCS2 status without the car's time is refused`(status: String) async {
            await #expect(throws: APIError.self) { _ = try await refresh(ccs2: true, reads: [Sample.ccs2, status]) }
            StubServer.reset(["/profile": [(200, Sample.profile)], "/ccs2/carstatus/latest": [(200, status)]])
            await #expect(throws: APIError.self) {
                _ = try await client().fetchVehicleStatus(for: car(ccs2: true), authToken: token, cached: true)
            }
        }

        @Test func `With nothing to compare against, only a report since the wake counts`() async throws {
            let format = DateFormatter()
            format.locale = Locale(identifier: "en_US_POSIX")
            format.timeZone = .gmt
            format.dateFormat = "yyyyMMddHHmmss"
            let now = Sample.ccs2.replacingOccurrences(of: "20261012010000.123", with: format.string(from: Date()))
            _ = try await refresh(ccs2: true, reads: [Sample.timedOut, now])

            let old = Sample.ccs2.replacingOccurrences(of: "20261012010000", with: "20200101000000")
            await #expect(throws: APIError.self) {
                _ = try await refresh(ccs2: true, reads: [Sample.timedOut, old])
            }
        }

        @Test func `A failed wake isn't passed off as fresh status`() async {
            StubServer.reset([
                "/profile": [(200, Sample.profile)], "/user/pin": [(200, Sample.controlToken)],
                "/ccs2/carstatus": [(200, Sample.timedOut)], "/ccs2/carstatus/latest": [(200, Sample.ccs2)]
            ])
            await #expect(throws: APIError.self) {
                _ = try await client().fetchVehicleStatus(for: car(ccs2: true), authToken: token, cached: false)
            }
            #expect(StubServer.paths.last == "GET /api/v2/spa/vehicles/VEHICLE-1/ccs2/carstatus")
        }

        // MARK: Commands

        @Test(arguments: [(true, Sample.profile, "2"), (false, Sample.heaterProfile, "0")])
        func `Every car locks on the CCS2 endpoint with the control token`(
            ccs2: Bool, profile: String, protocolNumber: String
        ) async throws {
            StubServer.reset([
                "/profile": [(200, profile)], "/user/pin": [(200, Sample.controlToken)],
                "/control/door": [(200, Sample.accepted)]
            ])
            try await client().sendCommand(for: car(ccs2: ccs2), command: .lock, authToken: token)
            #expect(StubServer.paths == [
                "GET /api/v1/spa/vehicles/VEHICLE-1/profile", "PUT /api/v1/user/pin",
                "POST /api/v2/spa/vehicles/VEHICLE-1/ccs2/control/door"
            ])
            let pin = StubServer.requests[1]
            #expect(pin.query == nil)
            #expect(pin.headers["ccuCCS2ProtocolSupport"] == protocolNumber)
            #expect(pin.headers["Authorization"] == "Bearer access-1")
            #expect(StubServer.json(1) == ["deviceId": "DEVICE-1", "pin": "1234"])
            #expect(StubServer.json(2) == ["command": "close"])
            #expect(StubServer.requests[2].headers["ccuCCS2ProtocolSupport"] == protocolNumber)
            #expect(StubServer.requests[2].headers["Authorization"] == "Bearer control-1")
            #expect(StubServer.requests[2].headers["AuthorizationCCSP"] == nil)
        }

        @Test(arguments: [
            (VehicleCommand.unlock, "door", "open"), (.stopClimate, "temperature", "stop"),
            (.startCharge, "charge", "start"), (.stopCharge, "charge", "stop")
        ])
        func `Simple commands`(command: VehicleCommand, endpoint: String, action: String) async throws {
            StubServer.reset([
                "/profile": [(200, Sample.heaterProfile)], "/user/pin": [(200, Sample.controlToken)],
                "/control/\(endpoint)": [(200, Sample.accepted)]
            ])
            try await client().sendCommand(for: car(ccs2: false), command: command, authToken: token)
            #expect(StubServer.paths.last == "POST /api/v2/spa/vehicles/VEHICLE-1/ccs2/control/\(endpoint)")
            #expect(StubServer.json(2) == ["command": action])
        }

        @Test func `Climate start sends the profile's temperature type and a string setpoint`() async throws {
            var options = climate(22)
            options.duration = 30
            options.defrost = true
            options.steeringWheel = 1
            options.frontRightSeat = 3
            let body = try await climateBody(options, profile: Sample.profile)
            #expect(body == [
                "command": "start", "hvacTemp": "22.0", "hvacTempType": 1, "tempUnit": "C",
                "windshieldFrontDefogState": true, "heating1": 3, "ignitionDuration": 10,
                "drvSeatLoc": "R", "seatClimateInfo": ["drvSeatClimateState": 8]
            ])
        }

        @Test func `Separate heaters get their own keys, and no unlisted options are sent`() async throws {
            var options = climate(22.5)
            options.steeringWheel = 3
            options.rearDefrost = true
            let body = try await climateBody(options, profile: Sample.heaterProfile)
            #expect(body == [
                "command": "start", "hvacTemp": "22.5", "hvacTempType": 4, "tempUnit": "C",
                "windshieldFrontDefogState": false, "heating1": NSNull(), "sideRearMirrorHeating": 1,
                "strgWhlHeating": 2
            ])
        }

        // The `profile` car takes 17 to 27°C.
        @Test(arguments: [(72.0, Temperature.Units.fahrenheit, "22.0"), (62, .fahrenheit, "17.0"),
                          (16, .celsius, "17.0"), (29, .celsius, "27.0"), (21.3, .celsius, "21.5")])
        func `The setpoint is converted, then clamped into the car's range`(
            value: Double, units: Temperature.Units, sent: String
        ) async throws {
            let body = try await climateBody(climate(value, units), profile: Sample.profile)
            #expect(body["hvacTemp"] as? String == sent)
        }

        @Test func `Climate start fails when the profile has no temperature type`() async {
            await #expect(throws: APIError.self) {
                _ = try await climateBody(climate(22), profile: Sample.untypedProfile)
            }
            #expect(!StubServer.paths.contains { $0.contains("/control/") })
        }

        @Test func `Charge limits reuse the car's AC plug type`() async throws {
            StubServer.reset([
                "/profile": [(200, Sample.profile)], "/charge/target": [(200, Sample.targets), (200, Sample.accepted)]
            ])
            try await client().sendCommand(
                for: car(ccs2: true), command: .setTargetSOC(acLevel: 70, dcLevel: 60), authToken: token
            )
            #expect(StubServer.paths == [
                "GET /api/v1/spa/vehicles/VEHICLE-1/profile",
                "GET /api/v1/spa/vehicles/VEHICLE-1/charge/target",
                "POST /api/v1/spa/vehicles/VEHICLE-1/charge/target"
            ])
            #expect(StubServer.json(2) == ["targetSOClist": [
                ["plugType": 0, "targetSOClevel": 60], ["plugType": 2, "targetSOClevel": 70]
            ]])
            #expect(StubServer.requests[2].headers["ccuCCS2ProtocolSupport"] == "2")
            #expect(StubServer.requests[2].headers["Authorization"] == "Bearer access-1")
        }

        @Test(arguments: [(40, 80), (80, 110), (85, 80)])
        func `Out-of-range charge limits send nothing`(acLevel: Int, dcLevel: Int) async {
            StubServer.reset([:])
            await #expect(throws: APIError.self) {
                try await client().sendCommand(
                    for: car(ccs2: true), command: .setTargetSOC(acLevel: acLevel, dcLevel: dcLevel),
                    authToken: token
                )
            }
            #expect(StubServer.requests.isEmpty)
        }
    }
}
