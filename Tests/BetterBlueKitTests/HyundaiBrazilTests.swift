//
//  HyundaiBrazilTests.swift
//  BetterBlueKit
//
//  Hyundai Brazil. The status is the anonymized Creta capture from
//  hyundai_kia_connect_api (MIT, `br_hyundai_creta_2025_ccs2_cached.json`),
//  trimmed to the fields the parser reads.
//

import Foundation
import Testing
@testable import BetterBlueKit

private enum Sample {
    static let creta = """
    {"retCode":"S","resCode":"0000","resMsg":{"lastUpdateTime":"20260717174232","state":{"Vehicle":{
    "Date":"20260717174232.585","DrivingReady":0,
    "Body":{"Hood":{"Open":0},"Trunk":{"Open":0},"Windshield":{"Front":{"Defog":{"State":0}}}},
    "Cabin":{"Door":{
    "Row1":{"Driver":{"Lock":0,"Open":0},"Passenger":{"Lock":0,"Open":0}},
    "Row2":{"Left":{"Lock":0,"Open":0},"Right":{"Lock":0,"Open":0}}},
    "HVAC":{"Row1":{"Driver":{"Blower":{"SpeedLevel":0},"Temperature":{"Unit":0,"Value":"OFF"}}}},
    "SteeringWheel":{"Heat":{"State":0}}},
    "Chassis":{"Axle":{"Tire":{"PressureLow":0}}},
    "Drivetrain":{"Odometer":6208.1,"FuelSystem":{"DTE":{"Total":102,"Unit":1},"FuelLevel":20}},
    "Electronics":{"Battery":{"Level":59}},
    "Location":{"GeoCoord":{"Latitude":-23.5,"Longitude":-46.6}}}}}}
    """
    /// The snapshot a car leaves behind when it reports again.
    static let newer = creta
        .replacingOccurrences(of: "20260717174232", with: "20260718090000")
        .replacingOccurrences(of: "6208.1", with: "6230")
    static let vehicles = """
    {"retCode":"S","resMsg":{"vehicles":[{"vehicleId":"VEHICLE-1","vin":"TESTVIN0000000001",
    "nickname":"Creta","type":"GN","ccuCCS2ProtocolSupport":0}]}}
    """
    static let redirect = """
    {"redirectUrl":"https://br-ccapi.hyundai.com.br/api/v1/user/oauth2/redirect?code=code-1&state=test"}
    """
    static let token = #"{"access_token":"access-1","refresh_token":"refresh-1","expires_in":3600}"#
    static let registered = #"{"retCode":"S","resMsg":{"deviceId":"DEVICE-2"}}"#
    static let accepted = #"{"retCode":"S","resCode":"0000","msgId":"wake-1"}"#
    static let timeout = #"{"retCode":"F","resCode":"4081","resMsg":"timeout"}"#
}

extension StubServerSuites {

    @Suite("Hyundai Brazil")
    @BetterBlueActor
    struct HyundaiBrazilTests {

        private let serviceId = "03f7df9b-7626-4853-b7bd-ad1e8d722bd5"
        private let appId = "513a491a-0d7c-4d6a-ac03-a2df127d73b0"

        private func client(refreshToken: String? = nil) -> HyundaiBrazilAPIClient {
            let client = HyundaiBrazilAPIClient(
                configuration: APIClientConfiguration(
                    region: .brazil, brand: .hyundai, username: "owner@example.com", password: "hunter2",
                    refreshToken: refreshToken, pin: "", accountId: UUID(), deviceId: "DEVICE-1"
                ),
                urlSession: StubServer.session()
            )
            client.ccs2ForceRefreshDelay = 0
            return client
        }

        private let token = AuthToken(
            accessToken: "access-1", refreshToken: "refresh-1", expiresAt: Date().addingTimeInterval(3600)
        )

        private var car: Vehicle {
            Vehicle(
                vin: "TESTVIN0000000001", regId: "VEHICLE-1", model: "Creta", accountId: UUID(), fuelType: .gas,
                generation: 2, odometer: Distance(length: 0, units: .kilometers),
                marketOptions: .hyundaiEurope(ccs2Supported: true)
            )
        }

        private func status(cached: Bool) async throws -> VehicleStatus {
            try await client().fetchVehicleStatus(for: car, authToken: token, cached: cached)
        }

        private func expectClientCredentials(_ sent: StubServer.Sent) throws {
            let basic = try #require(sent.headers["Authorization"])
            #expect(basic.hasPrefix("Basic "))
            let data = try #require(Data(base64Encoded: String(basic.dropFirst("Basic ".count))))
            let decoded = try #require(String(bytes: data, encoding: .utf8))
            #expect(decoded.hasPrefix("\(serviceId):"))
        }

        // MARK: Wiring

        @Test func `Factory builds the Brazil client as a beta region without a PIN`() throws {
            let built = try createBetterBlueKitAPIClient(configuration: client().configuration)
            #expect((built as? HyundaiBrazilAPIClient)?.apiName == "HyundaiBrazil")
            #expect(supportedRegions(for: .hyundai).contains(.brazil))
            #expect(betaRegions(for: .hyundai).contains(.brazil))
            #expect(!requiresPin(brand: .hyundai, region: .brazil))
            #expect(Region(rawValue: "BR") == .brazil)
            #expect(Region.brazil.displayName == "Brazil")
        }

        @Test(arguments: [Brand.kia, .genesis])
        func `Only Hyundai is offered in Brazil`(brand: Brand) {
            let configuration = APIClientConfiguration(
                region: .brazil, brand: brand, username: "owner@example.com", password: "hunter2",
                pin: "", accountId: UUID()
            )
            #expect(throws: APIError.self) { _ = try createBetterBlueKitAPIClient(configuration: configuration) }
            #expect(!supportedRegions(for: brand).contains(.brazil))
            #expect(Region.brazil.apiBaseURL(for: brand) == "")
        }

        // MARK: Sign-in and registration

        @Test func `Signs in like the app's browser page, without a Stamp`() async throws {
            StubServer.reset([
                "/oauth2/authorize": [(200, "{}")], "/user/signin": [(200, Sample.redirect)],
                "/oauth2/token": [(200, Sample.token)]
            ])
            let auth = try await client().login()

            #expect(auth.accessToken == "access-1")
            #expect(StubServer.paths == [
                "GET /api/v1/user/oauth2/authorize",
                "POST /api/v1/user/signin",
                "POST /api/v1/user/oauth2/token"
            ])
            #expect(StubServer.requests.allSatisfy { $0.host == "br-ccapi.hyundai.com.br" })
            #expect(StubServer.requests.allSatisfy { $0.headers["Stamp"] == nil })

            let signIn = StubServer.requests[1]
            #expect(signIn.headers["Referer"] == "https://br-ccapi.hyundai.com.br/web/v1/user/signin")
            #expect(signIn.headers["Origin"] == "https://br-ccapi.hyundai.com.br")
            #expect(signIn.headers["Content-Type"] == "text/plain;charset=UTF-8")
            #expect(signIn.headers["Accept"] == "*/*")
            #expect(signIn.headers["Accept-Language"] == "pt-BR,en-US;q=0.9,en;q=0.8")
            #expect(signIn.headers["User-Agent"]?.hasPrefix("Mozilla/5.0 (iPhone;") == true)
            #expect(StubServer.json(1) == ["email": "owner@example.com", "password": "hunter2"])

            let exchange = StubServer.requests[2]
            #expect(exchange.body.contains("grant_type=authorization_code"))
            #expect(exchange.body.contains("code=code-1"))
            #expect(exchange.body.contains("client_id=\(serviceId)"))
            #expect(exchange.headers["User-Agent"]?.hasPrefix("BR_BlueLink/") == true)
            #expect(exchange.headers["offset"] == nil)
            #expect(exchange.headers["ccuCCS2ProtocolSupport"] == nil)
            try expectClientCredentials(exchange)
        }

        @Test func `Refreshes with the client id and without a Stamp`() async throws {
            StubServer.reset(["/oauth2/token": [(200, Sample.token)]])
            _ = try await client(refreshToken: "refresh-0").login()

            #expect(StubServer.paths == ["POST /api/v1/user/oauth2/token"])
            let refresh = StubServer.requests[0]
            #expect(refresh.body.contains("grant_type=refresh_token"))
            #expect(refresh.body.contains("refresh_token=refresh-0"))
            #expect(refresh.body.contains("client_id=\(serviceId)"))
            #expect(refresh.headers["Stamp"] == nil)
            try expectClientCredentials(refresh)
        }

        @Test func `Registers the device as an APNS one, without a Stamp`() async throws {
            StubServer.reset(["/notifications/register": [(200, Sample.registered)]])
            let deviceId = try await client().registerDevice()

            #expect(deviceId == "DEVICE-2")
            let sent = try #require(StubServer.requests.first)
            #expect(sent.host == "br-ccapi.hyundai.com.br")
            #expect(sent.headers["ccsp-service-id"] == serviceId)
            #expect(sent.headers["ccsp-application-id"] == appId)
            #expect(sent.headers["Stamp"] == nil)
            #expect(sent.headers["offset"] == "-3")
            #expect(sent.headers["ccuCCS2ProtocolSupport"] == "0")
            #expect(sent.headers["Accept-Language"] == "pt-BR;q=1.0, en-US;q=0.9")
            #expect(StubServer.json(0)?["pushType"] as? String == "APNS")
        }

        // MARK: Vehicles and status

        @Test func `Data requests carry Brazil's headers and no service id`() async throws {
            StubServer.reset(["/vehicles": [(200, Sample.vehicles)], "/ccs2/carstatus/latest": [(200, Sample.creta)]])
            _ = try await client().fetchVehicles(authToken: token)
            _ = try await status(cached: true)

            #expect(StubServer.requests.count == 2)
            for sent in StubServer.requests {
                #expect(sent.headers["ccsp-service-id"] == nil)
                #expect(sent.headers["ccsp-application-id"] == appId)
                #expect(sent.headers["ccsp-device-id"] == "DEVICE-1")
                #expect(sent.headers["Authorization"] == "Bearer access-1")
                #expect(sent.headers["offset"] == "-3")
                #expect(sent.headers["ccuCCS2ProtocolSupport"] == "0")
                #expect(sent.headers["Accept-Language"] == "pt-BR;q=1.0, en-US;q=0.9")
                #expect(sent.headers["Stamp"] == nil)
            }
        }

        @Test func `A car that reports no CCS2 support is still read as CCS2`() async throws {
            StubServer.reset(["/vehicles": [(200, Sample.vehicles)]])
            let listed = try #require(try await client().fetchVehicles(authToken: token).first)
            #expect(listed.regId == "VEHICLE-1")
            // `bbcli parse` builds its own car, which says nothing about CCS2.
            var bare = listed
            bare.marketOptions = .generic
            for vehicle in [listed, bare] {
                let status = try client().parseVehicleStatusResponse(Data(Sample.creta.utf8), for: vehicle)
                #expect(status.odometer == Distance(length: 6208.1, units: .kilometers))
            }
        }

        @Test func `Reads a Creta's status`() async throws {
            StubServer.reset(["/ccs2/carstatus/latest": [(200, Sample.creta)]])
            let status = try await status(cached: true)

            #expect(StubServer.paths == ["GET /api/v1/spa/vehicles/VEHICLE-1/ccs2/carstatus/latest"])
            #expect(status.odometer == Distance(length: 6208.1, units: .kilometers))
            #expect(status.gasRange?.range == Distance(length: 102, units: .kilometers))
            #expect(status.gasRange?.percentage == 20)
            #expect(status.evStatus == nil)
            #expect(status.lockStatus == .locked)
            #expect(status.doorOpen == .init(frontLeft: false, frontRight: false, backLeft: false, backRight: false))
            #expect(status.trunkOpen == false)
            #expect(status.hoodOpen == false)
            #expect(status.engineOn == false)
            #expect(status.battery12V == 59)
            #expect(status.climateStatus.airControlOn == false)
            #expect(status.climateStatus.defrostOn == false)
            #expect(status.climateStatus.steeringWheelHeatingOn == false)
            #expect(status.location.latitude == -23.5)
            #expect(status.location.longitude == -46.6)
            // 17:42:32.585 UTC, from `Date`.
            let syncDate = try #require(status.syncDate)
            let expected = try #require(ISO8601DateFormatter().date(from: "2026-07-17T17:42:32Z"))
            #expect(abs(syncDate.timeIntervalSince(expected) - 0.585) < 0.001)
        }

        @Test(arguments: ["", #""Date":null,"#])
        func `Without a Date, lastUpdateTime is read as UTC too`(date: String) async throws {
            let undated = Sample.creta.replacingOccurrences(of: #""Date":"20260717174232.585","#, with: date)
            StubServer.reset(["/ccs2/carstatus/latest": [(200, undated)]])
            let status = try await status(cached: true)
            #expect(status.syncDate == ISO8601DateFormatter().date(from: "2026-07-17T17:42:32Z"))
        }

        @Test func `The driver's door is the left one`() async throws {
            let driverOpen = Sample.creta.replacingOccurrences(
                of: #""Driver":{"Lock":0,"Open":0}"#, with: #""Driver":{"Lock":0,"Open":1}"#
            )
            StubServer.reset(["/ccs2/carstatus/latest": [(200, driverOpen)]])
            let status = try await status(cached: true)
            #expect(status.doorOpen == .init(frontLeft: true, frontRight: false, backLeft: false, backRight: false))
        }

        @Test(arguments: [
            #"{"retCode":"S","resMsg":{"lastUpdateTime":"20260717174232"}}"#,
            #"{"retCode":"S","resMsg":{"lastUpdateTime":"20260717174232","state":{}}}"#,
            #"{"retCode":"S","resMsg":{"lastUpdateTime":"20260717174232","state":{"Vehicle":{}}}}"#
        ])
        func `An answer without vehicle state isn't shown as a parked car`(answer: String) async {
            StubServer.reset(["/ccs2/carstatus/latest": [(200, answer)]])
            await #expect(throws: APIError.self) { _ = try await status(cached: true) }
        }

        // MARK: Forced refresh

        @Test func `A forced refresh returns what the car reports after waking`() async throws {
            StubServer.reset([
                "/ccs2/carstatus/latest": [(200, Sample.creta), (200, Sample.newer)],
                "/ccs2/carstatus": [(200, Sample.accepted)]
            ])
            let status = try await status(cached: false)

            #expect(StubServer.paths == [
                "GET /api/v1/spa/vehicles/VEHICLE-1/ccs2/carstatus/latest",
                "GET /api/v1/spa/vehicles/VEHICLE-1/ccs2/carstatus",
                "GET /api/v1/spa/vehicles/VEHICLE-1/ccs2/carstatus/latest"
            ])
            #expect(status.odometer == Distance(length: 6230, units: .kilometers))
        }

        @Test func `A car that doesn't report back isn't passed off as fresh`() async {
            StubServer.reset([
                "/ccs2/carstatus/latest": [(200, Sample.creta), (200, Sample.creta)],
                "/ccs2/carstatus": [(200, Sample.accepted)]
            ])
            await #expect {
                _ = try await status(cached: false)
            } throws: { error in
                (error as? APIError)?.message.contains("timed out") == true
            }
            #expect(StubServer.requests.count == 3)
        }

        /// Each pair is the `lastUpdateTime` entry before and after the wake.
        @Test(arguments: [
            (#""lastUpdateTime":"20260717174232","#, #""lastUpdateTime":null,"#),
            (#""lastUpdateTime":"20260717174232","#, #""lastUpdateTime":"","#),
            (#""lastUpdateTime":"20260717174232","#, ""),
            (#""lastUpdateTime":null,"#, #""lastUpdateTime":"20260717174232","#),
            ("", #""lastUpdateTime":"20260717174232","#)
        ])
        func `A refresh without two times to compare isn't passed off as fresh`(before: String, after: String) async {
            let answers = [before, after].map { entry in
                (200, Sample.creta.replacingOccurrences(of: #""lastUpdateTime":"20260717174232","#, with: entry))
            }
            StubServer.reset(["/ccs2/carstatus/latest": answers, "/ccs2/carstatus": [(200, Sample.accepted)]])
            await #expect {
                _ = try await status(cached: false)
            } throws: { error in
                (error as? APIError)?.message.contains("timed out") == true
            }
            #expect(StubServer.requests.count == 3)
        }

        @Test func `A failed wake isn't passed off as fresh status`() async {
            StubServer.reset([
                "/ccs2/carstatus/latest": [(200, Sample.creta), (200, Sample.newer)],
                "/ccs2/carstatus": [(200, Sample.timeout)]
            ])
            await #expect(throws: APIError.self) { _ = try await status(cached: false) }
            #expect(StubServer.requests.count == 2)
        }

        // MARK: Commands

        @Test func `Commands are refused without a request`() async {
            StubServer.reset([:])
            await #expect {
                try await client().sendCommand(for: car, command: .lock, authToken: token)
            } throws: { error in
                (error as? APIError)?.errorType == .featureNotSupported
            }
            #expect(StubServer.requests.isEmpty)
        }
    }
}
