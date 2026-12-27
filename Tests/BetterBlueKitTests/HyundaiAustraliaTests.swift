//
//  HyundaiAustraliaTests.swift
//  BetterBlueKit
//
//  Hyundai, Kia and Genesis Australia and Kia New Zealand. Login is shared with India and covered in
//  HyundaiIndiaTests. The Ioniq 5 status is the anonymized fixture from
//  hyundai_kia_connect_api (`au_hyundai_ioniq_5_2023_with_soc.json`), trimmed.
//  There is no public capture of an Australian CCS2 car, so that payload is
//  hand-written from the field paths upstream reads.
//

import Foundation
import Testing
@testable import BetterBlueKit

#if canImport(CryptoKit)
import CryptoKit
#else
import Crypto
#endif

private enum Sample {
    static let ioniq5 = """
    {"retCode":"S","resCode":"0000","resMsg":{"time":"20240715080000","odometer":{"value":22450,"unit":1},
    "battery":{"batSoc":78},"engine":false,"airTemp":{"value":"0AH","unit":0},"defrost":false,
    "steerWheelHeat":0,"doorLock":true,"doorOpen":{"frontLeft":1,"frontRight":0,"backLeft":0,"backRight":0},
    "hoodOpen":false,"trunkOpen":false,"tirePressureLamp":{"tirePressureLampAll":0},"fuelLevel":0,
    "airCtrlOn":false,"evStatus":{"batteryStatus":64,"batteryCharge":false,"batteryPlugin":0,
    "drvDistance":[{"rangeByFuel":{"evModeRange":{"value":260,"unit":1}}}],
    "remainTime2":{"atc":{"value":0}},"reservChargeInfos":{"targetSOClist":[
    {"plugType":0,"targetSOClevel":80},{"plugType":1,"targetSOClevel":90}]}}}}
    """
    static let ccs2 = """
    {"retCode":"S","resMsg":{"lastUpdateTime":"20260101000000","state":{"Vehicle":{"Date":"20261217010203.000",
    "DrivingReady":false,"Cabin":{"Door":{
    "Row1":{"Driver":{"Open":1,"Lock":0},"Passenger":{"Open":0,"Lock":0}},
    "Row2":{"Left":{"Open":1,"Lock":0},"Right":{"Open":0,"Lock":0}}}},
    "Drivetrain":{"Odometer":12000,"FuelSystem":{"FuelLevel":55,"DTE":{"Total":600,"Unit":1}}},
    "Location":{"GeoCoord":{"Latitude":-30.5,"Longitude":150.5}}}}}}
    """
    static let location = #"{"retCode":"S","resMsg":{"coord":{"lat":-33.8688,"lon":151.2093},"time":"20240715080000"}}"#
    static let controlToken = #"{"controlToken":"control-1","expiresTime":600}"#
    static let accepted = #"{"retCode":"S","resCode":"0000","msgId":"cmd-1"}"#
    static let unsupported = #"{"retCode":"F","resCode":"4005","resMsg":"Unsupported control request"}"#
}

extension StubServerSuites {

    @Suite("Australia and New Zealand")
    @BetterBlueActor
    struct HyundaiAustraliaTests {

        private func client(
            brand: Brand = .hyundai, region: Region = .australia, refreshToken: String? = nil
        ) -> HyundaiAustraliaAPIClient {
            let client = HyundaiAustraliaAPIClient(
                configuration: APIClientConfiguration(
                    region: region, brand: brand, username: "owner@example.com", password: "hunter2",
                    refreshToken: refreshToken, pin: "1234", accountId: UUID(), deviceId: "DEVICE-1"
                ),
                urlSession: StubServer.session()
            )
            client.ccs2ForceRefreshDelay = 0
            return client
        }

        private let token = AuthToken(
            accessToken: "access-1", refreshToken: "refresh-1", expiresAt: Date().addingTimeInterval(3600)
        )

        private func car(_ fuelType: FuelType, ccs2: Bool) -> Vehicle {
            Vehicle(
                vin: "TESTVIN0000000001", regId: "VEHICLE-1", model: "Test", accountId: UUID(), fuelType: fuelType,
                generation: 2, odometer: Distance(length: 0, units: .kilometers),
                marketOptions: .hyundaiEurope(ccs2Supported: ccs2)
            )
        }

        private let climate: ClimateOptions = {
            var options = ClimateOptions(preferredUnits: .celsius)
            options.frontRightSeat = 3
            return options
        }()

        private func sha256(_ data: Data) -> String {
            SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
        }

        // MARK: Wiring

        @Test(arguments: [
            (Region.australia, Brand.hyundai, "HyundaiAustralia"), (.australia, .kia, "KiaAustralia"),
            (.australia, .genesis, "GenesisAustralia"), (.newZealand, .kia, "KiaNewZealand")
        ])
        func `Factory builds the client as a beta region`(region: Region, brand: Brand, name: String) throws {
            let built = try createBetterBlueKitAPIClient(
                configuration: client(brand: brand, region: region).configuration
            )
            #expect((built as? HyundaiAustraliaAPIClient)?.apiName == name)
            #expect(supportedRegions(for: brand).contains(region))
            #expect(betaRegions(for: brand).contains(region))
            #expect(requiresPin(brand: brand, region: region))
        }

        @Test(arguments: [Brand.hyundai, .genesis])
        func `Only Kia is served in New Zealand`(brand: Brand) {
            let configuration = client(brand: brand, region: .newZealand).configuration
            let error = #expect(throws: APIError.self) {
                _ = try createBetterBlueKitAPIClient(configuration: configuration)
            }
            #expect(error?.errorType == .regionNotSupported)
            #expect(!supportedRegions(for: brand).contains(.newZealand))
            #expect(!betaRegions(for: brand).contains(.newZealand))
            #expect(!requiresPin(brand: brand, region: .newZealand))
        }

        @Test(arguments: [
            (
                Region.australia, Brand.hyundai, "https://au-apigw.ccs.hyundai.com.au:8080",
                "855c72df-dfd7-4230-ab03-67cbf902bb1c", "f9ccfdac-a48d-4c57-bd32-9116963c24ed",
                "b3293c1d0eefd2a54fd306ed20f6e6142326e2065255df3aa5e65bf52e915db5",
                "acba30c90ce822f2dfe0354f90fee118a41e59f584236f32f6d304d33b585e4b"
            ),
            (
                .australia, .kia, "https://au-apigw.ccs.kia.com.au:8082",
                "8acb778a-b918-4a8d-8624-73a0beb64289", "4ad4dcde-be23-48a8-bc1c-91b94f5c06f8",
                "7db96cf673953d9bdcf8fe989bd3d69b7709a1ce65e567312078c5bcda371dd6",
                "d89065e32c6d76f65afe8acafe43ec51f8b4b8e8e8d0628d73d977fec4cf1346"
            ),
            (
                .australia, .genesis, "https://au-apigw-genesis.ccs.hyundai.com.au:8081",
                "c56c78de-b2c2-4831-b776-7bb6830eea97", "e4bfae6c-ba94-4226-b545-72a08d85944f",
                "620f5e89d89da7bd137a0d3f66ed2b0138e3c22a617d2f6e427bbf507ec607dd",
                "b54e2ef39e5aadbd40db4c7b368d9dc1c022db37cac50811e44276a915c7e6c0"
            ),
            (
                .newZealand, .kia, "https://au-apigw.ccs.kia.com.au:8082",
                "4ab606a7-cea4-48a0-a216-ed9c14a4a38c", "97745337-cac6-4a5b-afc3-e65ace81c994",
                "f76acfe5245a05fb7108cf7f194781dc8963749f4fb773e3850c0097159009e9",
                "8b07da46db9f3d2a680019075416eccde57f47778f10d4b98c24a2a9032a38b8"
            )
        ])
        func `Each region and brand uses its own host and app`(
            region: Region, brand: Brand, baseURL: String, serviceId: String, appId: String,
            basicDigest: String, padDigest: String
        ) async throws {
            StubServer.reset([
                "/notifications/register": [(200, #"{"retCode":"S","resMsg":{"deviceId":"DEVICE-2"}}"#)],
                "/vehicles": [(200, #"{"retCode":"S","resMsg":{"vehicles":[]}}"#)],
                "/oauth2/token": [(200, #"{"access_token":"access-2","expires_in":3600}"#)]
            ])
            let client = client(brand: brand, region: region, refreshToken: "refresh-1")
            _ = try await client.registerDevice()
            _ = try await client.fetchVehicles(authToken: token)
            _ = try await client.login()

            #expect(region.apiBaseURL(for: brand) == baseURL)
            #expect(StubServer.requests.map(\.host) == Array(repeating: URL(string: baseURL)?.host, count: 3))

            let key = CCSPAppCredentials.app(for: brand, in: region).stampKey
            let pad = try #require(Data(base64Encoded: key))
            // The pad and the secret are opaque, so only a digest catches one pair carrying another's.
            #expect(sha256(pad) == padDigest)
            // Registration and the vehicle list. The token request, last, sends client credentials instead of the ids.
            for request in StubServer.requests.dropLast() {
                #expect(request.headers["ccsp-service-id"] == serviceId)
                #expect(request.headers["ccsp-application-id"] == appId)
                let stamp = try #require(request.headers["Stamp"].flatMap { Data(base64Encoded: $0) })
                let message = String(decoding: zip(pad, stamp).map { $0 ^ $1 }, as: UTF8.self)
                #expect(message.hasPrefix("\(appId):"))
            }

            let authorization = try #require(StubServer.requests.last?.headers["Authorization"])
            #expect(authorization.hasPrefix("Basic "))
            #expect(sha256(Data(authorization.dropFirst("Basic ".count).utf8)) == basicDigest)
            let basic = try #require(Data(base64Encoded: String(authorization.dropFirst("Basic ".count))))
            #expect(String(decoding: basic, as: UTF8.self).hasPrefix("\(serviceId):"))
        }

        // MARK: Status

        @Test func `Reads an older car's status`() async throws {
            StubServer.reset(["/status/latest": [(200, Sample.ioniq5)], "/location/park": [(200, Sample.location)]])
            let status = try await client().fetchVehicleStatus(
                for: car(.electric, ccs2: false), authToken: token, cached: true
            )
            #expect(status.lockStatus == .locked)
            #expect(status.evStatus?.evRange.percentage == 64)
            #expect(status.evStatus?.evRange.range == Distance(length: 260, units: .kilometers))
            #expect(status.evStatus?.targetSocAC == 90)
            #expect(status.evStatus?.targetSocDC == 80)
            #expect(status.gasRange == nil)
            #expect(status.battery12V == 78)
            #expect(status.odometer == Distance(length: 22450, units: .kilometers))
            #expect(status.location.latitude == -33.8688)
            // Already left/right here, so not swapped.
            #expect(status.doorOpen?.frontLeft == true)
            #expect(status.doorOpen?.frontRight == false)
            // "0AH" is ten half-degrees above 17°C, not above Europe's 14°C.
            #expect(status.climateStatus.temperature == Temperature(value: 22, units: .celsius))
            // 08:00 in Sydney (UTC+10 in July)
            #expect(status.syncDate == ISO8601DateFormatter().date(from: "2024-07-14T22:00:00Z"))
        }

        @Test func `CCS2 driver door is the right one`() async throws {
            StubServer.reset([
                "/ccs2/carstatus/latest": [(200, Sample.ccs2)], "/location/park": [(200, Sample.location)]
            ])
            let status = try await client().fetchVehicleStatus(
                for: car(.gas, ccs2: true), authToken: token, cached: true
            )
            #expect(status.doorOpen == .init(frontLeft: false, frontRight: true, backLeft: true, backRight: false))
            #expect(status.lockStatus == .locked)
            #expect(status.gasRange?.percentage == 55)
            #expect(status.location.latitude == -33.8688)
            #expect(status.syncDate == ISO8601DateFormatter().date(from: "2026-12-17T01:02:03Z"))
            #expect(StubServer.requests[0].headers["Ccuccs2protocolsupport"] == "1")
        }

        @Test func `CCS2 live refresh wakes the car, then reads the snapshot`() async throws {
            StubServer.reset([
                "/ccs2/carstatus": [(200, Sample.accepted)], "/ccs2/carstatus/latest": [(200, Sample.ccs2)]
            ])
            let status = try await client().fetchVehicleStatus(
                for: car(.gas, ccs2: true), authToken: token, cached: false
            )
            #expect(StubServer.paths.prefix(2) == [
                "GET /api/v1/spa/vehicles/VEHICLE-1/ccs2/carstatus",
                "GET /api/v1/spa/vehicles/VEHICLE-1/ccs2/carstatus/latest"
            ])
            // No parked location: falls back to the one in the status.
            #expect(status.location.latitude == -30.5)
        }

        @Test func `A failed wake isn't passed off as fresh status`() async {
            StubServer.reset([
                "/ccs2/carstatus": [(200, #"{"retCode":"F","resCode":"4081","resMsg":"timeout"}"#)],
                "/ccs2/carstatus/latest": [(200, Sample.ccs2)]
            ])
            await #expect(throws: APIError.self) {
                _ = try await client().fetchVehicleStatus(for: car(.gas, ccs2: true), authToken: token, cached: false)
            }
        }

        // MARK: Commands

        @Test func `Older cars lock with the access token`() async throws {
            StubServer.reset(["/control/door": [(200, Sample.accepted)]])
            try await client().sendCommand(for: car(.gas, ccs2: false), command: .lock, authToken: token)
            #expect(StubServer.paths == ["POST /api/v1/spa/vehicles/VEHICLE-1/control/door"])
            #expect(StubServer.json(0) == ["action": "close", "deviceId": "DEVICE-1"])
        }

        @Test func `CCS2 cars lock with a PIN control token`() async throws {
            StubServer.reset(["/user/pin": [(200, Sample.controlToken)], "/control/door": [(200, Sample.accepted)]])
            try await client().sendCommand(for: car(.gas, ccs2: true), command: .lock, authToken: token)
            #expect(StubServer.paths == [
                "PUT /api/v1/user/pin", "POST /api/v2/spa/vehicles/VEHICLE-1/ccs2/control/door"
            ])
            #expect(StubServer.json(1) == ["command": "close"])
            #expect(StubServer.requests[1].headers["AuthorizationCCSP"] == "Bearer control-1")
        }

        @Test func `Charge limits use the access token even on CCS2`() async throws {
            StubServer.reset(["/charge/target": [(200, Sample.accepted)]])
            try await client().sendCommand(
                for: car(.electric, ccs2: true), command: .setTargetSOC(acLevel: 90, dcLevel: 80), authToken: token
            )
            #expect(StubServer.paths == ["POST /api/v1/spa/vehicles/VEHICLE-1/charge/target"])
        }

        @Test(arguments: [(17.0, "00H"), (22.0, "0AH"), (26.5, "13H"), (16.0, "00H"), (28.0, "13H")])
        func `Older cars' temperature code counts from 17 degrees`(celsius: Double, code: String) {
            #expect(HyundaiAustraliaAPIClient.temperatureCode(celsius: celsius) == code)
        }

        @Test func `Older cars start climate with the Australian temperature code`() async throws {
            StubServer.reset(["/control/temperature": [(200, Sample.accepted)]])
            try await client().sendCommand(
                for: car(.electric, ccs2: false), command: .startClimate(climate), authToken: token
            )
            #expect(StubServer.paths == ["POST /api/v1/spa/vehicles/VEHICLE-1/control/temperature"])
            #expect(StubServer.json(0)?["tempCode"] as? String == "0AH")
        }

        @Test func `CCS2 climate maps the right seat to the driver`() async throws {
            StubServer.reset([
                "/user/pin": [(200, Sample.controlToken)], "/control/temperature": [(200, Sample.accepted)]
            ])
            try await client().sendCommand(
                for: car(.electric, ccs2: true), command: .startClimate(climate), authToken: token
            )
            let body = try #require(StubServer.json(1))
            let seats = try #require(body["seatClimateInfo"] as? [String: Int])
            #expect(body["drvSeatLoc"] as? String == "R")
            #expect(seats["drvSeatClimateState"] == 8)
            #expect(seats["psgSeatClimateState"] == 0)
        }

        @Test(arguments: [Brand.hyundai, .genesis])
        func `Petrol CCS2 cars fall back to the engine endpoint`(brand: Brand) async throws {
            StubServer.reset([
                "/user/pin": [(200, Sample.controlToken)],
                "/control/temperature": [(400, Sample.unsupported), (400, Sample.unsupported)],
                "/control/engine": [(200, Sample.accepted), (200, Sample.accepted)]
            ])
            let client = client(brand: brand)
            try await client.sendCommand(
                for: car(.gas, ccs2: true), command: .startClimate(climate), authToken: token
            )
            try await client.sendCommand(for: car(.gas, ccs2: true), command: .stopClimate, authToken: token)

            #expect(StubServer.paths.filter { $0.hasSuffix("/api/v2/spa/vehicles/VEHICLE-1/ccs2/control/engine") }.count == 2)
            #expect(StubServer.json(2) == [
                "command": "start", "ignitionDuration": 10, "hvacCtrl": 1, "hvacTempType": 1, "hvacTemp": "22.0",
                "tempUnit": "C", "windshieldFrontDefogState": false, "drvSeatLoc": "R"
            ])
            #expect(StubServer.json(4) == ["command": "stop"])
        }

        @Test func `Only a refusal triggers the engine fallback`() async {
            for (car, answer) in [
                (car(.gas, ccs2: true), #"{"retCode":"F","resCode":"4081","resMsg":"timeout"}"#),
                (car(.electric, ccs2: true), Sample.unsupported)
            ] {
                StubServer.reset([
                    "/user/pin": [(200, Sample.controlToken)], "/control/temperature": [(400, answer)],
                    "/control/engine": [(200, Sample.accepted)]
                ])
                await #expect(throws: APIError.self) {
                    try await client().sendCommand(for: car, command: .startClimate(climate), authToken: token)
                }
                #expect(!StubServer.paths.contains { $0.hasSuffix("/control/engine") })
            }
        }
    }
}
