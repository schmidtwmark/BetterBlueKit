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
    static let accepted = #"{"retCode":"S","resCode":"0000","resMsg":null,"msgId":"cmd-1"}"#
    static let badDevice = #"{"retCode":"F","resCode":"4002","resMsg":"Invalid request body"}"#
}

// `.serialized` because the URLProtocol stub keeps process-wide state.
@Suite("Hyundai India", .serialized)
@MainActor
struct HyundaiIndiaTests {

    private func client(
        brand: Brand = .hyundai, refreshToken: String? = nil, password: String = "hunter2"
    ) -> HyundaiIndiaAPIClient {
        let session = URLSessionConfiguration.ephemeral
        session.protocolClasses = [StubServer.self]
        return HyundaiIndiaAPIClient(
            configuration: APIClientConfiguration(
                region: .india, brand: brand, username: "owner@example.com", password: password,
                refreshToken: refreshToken, pin: "1234", accountId: UUID(), deviceId: "DEVICE-1"
            ),
            urlSession: URLSession(configuration: session)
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

    @Test func `Sign-in step 5 asks for a new password`() async throws {
        StubServer.reset(["/oauth2/authorize": [(200, "{}")], "/signin": [(200, #"{"step":5,"upgrade":false}"#)]])
        let error = await #expect(throws: APIError.self) { _ = try await client().login() }
        #expect(error?.errorType == .general)
        #expect(error?.message.contains("change your password") == true)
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

    @Test func `Rejected PIN is never sent twice`() async {
        StubServer.reset(["/user/pin": [(400, #"{"errMsg":"Invalid PIN"}"#)]])
        let client = client()
        for _ in 0..<2 {
            let error = await #expect(throws: APIError.self) {
                try await client.sendCommand(for: creta(), command: .stopClimate, authToken: token)
            }
            #expect(error?.errorType == .invalidPin)
        }
        #expect(StubServer.paths == ["PUT /api/v1/user/pin"])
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

// MARK: - Stub server

/// Answers by URL path suffix, in order, and records what was sent.
private final class StubServer: URLProtocol, @unchecked Sendable {
    struct Sent {
        let line: String
        let host: String?
        let headers: [String: String]
        let body: String
    }

    nonisolated(unsafe) static var routes: [String: [(Int, String)]] = [:]
    nonisolated(unsafe) static var requests: [Sent] = []
    static var paths: [String] { requests.map(\.line) }

    static func reset(_ routes: [String: [(Int, String)]]) {
        self.routes = routes
        requests = []
    }

    static func json(_ index: Int) -> NSDictionary? {
        (try? JSONSerialization.jsonObject(with: Data(requests[index].body.utf8))) as? NSDictionary
    }

    override class func canInit(with _: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        let path = request.url!.path
        Self.requests.append(Sent(
            line: "\(request.httpMethod!) \(path)", host: request.url?.host, headers: request.allHTTPHeaderFields ?? [:], body: readBody()
        ))
        var answer = (404, "{}")
        if let route = Self.routes.keys.first(where: { path.hasSuffix($0) }), !Self.routes[route]!.isEmpty {
            answer = Self.routes[route]!.removeFirst()
        }
        let response = HTTPURLResponse(
            url: request.url!, statusCode: answer.0, httpVersion: "HTTP/1.1",
            headerFields: ["Content-Type": "application/json"]
        )!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(answer.1.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}

    /// URLSession hands a URLProtocol the body as a stream.
    private func readBody() -> String {
        if let body = request.httpBody { return String(bytes: body, encoding: .utf8) ?? "" }
        guard let stream = request.httpBodyStream else { return "" }
        stream.open()
        defer { stream.close() }
        var data = Data()
        var buffer = [UInt8](repeating: 0, count: 4096)
        while case let count = stream.read(&buffer, maxLength: buffer.count), count > 0 {
            data.append(contentsOf: buffer[..<count])
        }
        return String(bytes: data, encoding: .utf8) ?? ""
    }
}
