//
//  KiaCanadaTests.swift
//  BetterBlueKit
//
//  Kia Canada rides on HyundaiCanadaAPIClient (same `tods` API). These cover
//  what differs from Hyundai — factory wiring, host, header profile,
//  `vrfypin`, the `fndmcr` and `evc/setsoc` overrides — guard the requests
//  Hyundai already sends, and parse Kia payloads: a 2024 Sportage PHEV from
//  kia_uvo#881, as committed to hyundai_kia_connect_api's fixtures (MIT;
//  vehicle id, VIN, and modelCode already replaced there), trimmed to the
//  fields the parser reads.
//

import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import Testing
@testable import BetterBlueKit

// MARK: - Sample JSON

enum KiaCanadaSampleJSON {

    /// `vhcllst` — tests/fixtures/vehicle_lists/ca_kia.json, trimmed.
    static let vehicles = """
    {
      "responseHeader": { "responseCode": 0, "responseDesc": "Success" },
      "result": {
        "vehicles": [
          {
            "vehicleId": "VEHICLE-1",
            "nickName": "Sportage",
            "modelName": "Sportage",
            "modelYear": "2024",
            "fuelKindCode": "P",
            "genType": "G1",
            "vin": "TESTVIN0000000001"
          }
        ]
      }
    }
    """

    /// `lstvhclsts` — tests/fixtures/updates/responses/ca_kia_lstvhclsts_881.json, trimmed.
    static let status = """
    {
      "responseHeader": { "responseCode": 0, "responseDesc": "Success" },
      "result": {
        "status": {
          "lastStatusDate": "20240520130744",
          "airCtrlOn": false,
          "engine": false,
          "doorLock": true,
          "trunkOpen": false,
          "airTemp": { "value": "00H", "unit": 0 },
          "defrost": false,
          "evStatus": {
            "batteryCharge": false,
            "batteryStatus": 51,
            "batteryPlugin": 2,
            "drvDistance": [
              {
                "rangeByFuel": {
                  "gasModeRange": { "value": 421.0, "unit": 1 },
                  "evModeRange": { "value": 20.0, "unit": 1 },
                  "totalAvailableRange": { "value": 441.0, "unit": 1 }
                },
                "type": 2
              }
            ]
          },
          "hoodOpen": false,
          "battery": { "batSoc": 93 },
          "fuelLevel": 83,
          "washerFluidStatus": false
        }
      }
    }
    """

    /// `nxtsvc` — tests/fixtures/updates/responses/ca_kia_nxtsvc_881.json, trimmed.
    static let nextService = """
    {
      "responseHeader": { "responseCode": 0, "responseDesc": "Success" },
      "result": {
        "maintenanceInfo": { "currentOdometer": 244.6, "currentOdometerUnit": 1 }
      }
    }
    """
}

// MARK: - Tests

@Suite("Kia Canada", .serialized)
struct KiaCanadaTests {

    /// Records every request and answers by the last path component.
    private final class StubProtocol: URLProtocol, @unchecked Sendable {
        nonisolated(unsafe) static var requests: [URLRequest] = []
        nonisolated(unsafe) static var bodies: [Data] = []
        /// Bodies to answer with instead of the usual ones, by the same key.
        nonisolated(unsafe) static var replies: [String: String] = [:]

        override class func canInit(with _: URLRequest) -> Bool { true }
        override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

        override func startLoading() {
            Self.requests.append(request)
            Self.bodies.append(Self.body(of: request))
            let success = #"{"responseHeader":{"responseCode":0},"result":"#
            let body = switch request.url?.lastPathComponent {
            case "login": success + #"{"token":{"accessToken":"token","expireIn":3600}}}"#
            case "vrfypin": success + #"{"pAuth":"pauth"}}"#
            case "vhcllst": KiaCanadaSampleJSON.vehicles
            case "lstvhclsts": KiaCanadaSampleJSON.status
            case "nxtsvc": KiaCanadaSampleJSON.nextService
            case "fndmcr": success + #"{"coord":{"lat":45.5,"lon":-73.6}}}"#
            default: success + "{}}"
            }
            let reply = Self.replies[request.url!.lastPathComponent] ?? body
            let response = HTTPURLResponse(
                url: request.url!, statusCode: 200, httpVersion: "HTTP/1.1",
                headerFields: ["Content-Type": "application/json"]
            )!
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: Data(reply.utf8))
            client?.urlProtocolDidFinishLoading(self)
        }

        override func stopLoading() {}

        /// URLSession may hand a protocol the body as a stream.
        private static func body(of request: URLRequest) -> Data {
            if let body = request.httpBody { return body }
            guard let stream = request.httpBodyStream else { return Data() }
            stream.open()
            defer { stream.close() }
            var data = Data()
            var buffer = [UInt8](repeating: 0, count: 1024)
            while stream.hasBytesAvailable {
                let count = stream.read(&buffer, maxLength: buffer.count)
                if count <= 0 { break }
                data.append(buffer, count: count)
            }
            return data
        }
    }

    private static let token = AuthToken(
        accessToken: "token", refreshToken: "", expiresAt: Date().addingTimeInterval(3600)
    )

    private static let vehicle = Vehicle(
        vin: "TESTVIN0000000001", regId: "VEHICLE-1", model: "Sportage", accountId: UUID(),
        fuelType: .electric, generation: 3, odometer: Distance(length: 0, units: .kilometers)
    )

    private static func configuration(
        brand: Brand, pin: String = "1234", accountId: UUID = UUID()
    ) -> APIClientConfiguration {
        APIClientConfiguration(
            region: .canada, brand: brand, username: "test@example.com", password: "password123",
            pin: pin, accountId: accountId, deviceId: "device"
        )
    }

    @BetterBlueActor
    private func makeClient(
        brand: Brand, pin: String = "1234", accountId: UUID = UUID(), replies: [String: String] = [:]
    ) -> HyundaiCanadaAPIClient {
        StubProtocol.requests = []
        StubProtocol.bodies = []
        StubProtocol.replies = replies
        let session = URLSessionConfiguration.ephemeral
        session.protocolClasses = [StubProtocol.self]
        return HyundaiCanadaAPIClient(
            configuration: Self.configuration(brand: brand, pin: pin, accountId: accountId),
            urlSession: URLSession(configuration: session)
        )
    }

    private func request(to endpoint: String) throws -> URLRequest {
        try #require(StubProtocol.requests.first { $0.url?.path.hasSuffix(endpoint) == true })
    }

    /// An error with a code and no description, as captured in kia_uvo#2025.
    private static func failure(_ errorCode: String) -> String {
        #"{"error":{"errorCode":"\#(errorCode)"},"responseHeader":{"responseCode":1,"responseDesc":"Failure"}}"#
    }

    // MARK: Wiring

    @Test("Factory builds the shared Canada client for Kia")
    @BetterBlueActor func factory() throws {
        let client = try createBetterBlueKitAPIClient(configuration: Self.configuration(brand: .kia))
        #expect(client is HyundaiCanadaAPIClient)
    }

    @Test("Kia Canada is a supported beta region that needs a PIN")
    func regionQueries() {
        #expect(supportedRegions(for: .kia).contains(.canada))
        #expect(betaRegions(for: .kia).contains(.canada))
        #expect(requiresPin(brand: .kia, region: .canada))
    }

    @Test("Kia advertises MFA only; Hyundai keeps surround view")
    @BetterBlueActor func optionalFeatures() {
        #expect(makeClient(brand: .kia).optionalFeaturesSupported() == [.mfa])
        #expect(
            makeClient(brand: .hyundai).optionalFeaturesSupported()
                == [.mfa, .surroundView, .surroundViewCapture]
        )
    }

    // MARK: Headers

    @Test("Kia logs in on kiaconnect.ca with the web-portal headers")
    @BetterBlueActor func kiaLogin() async throws {
        _ = try await makeClient(brand: .kia).login()

        let login = try request(to: "v2/login")
        #expect(login.url?.absoluteString == "https://kiaconnect.ca/tods/api/v2/login")
        #expect(login.value(forHTTPHeaderField: "from") == "CWP")
        #expect(login.value(forHTTPHeaderField: "Origin") == "https://kiaconnect.ca")
        #expect(login.value(forHTTPHeaderField: "Referer") == "https://kiaconnect.ca/login")
        #expect(login.value(forHTTPHeaderField: "client_id") == "HATAHSPACA0232141ED9722C67715A0B")
        #expect(login.value(forHTTPHeaderField: "client_secret") == "CLISCR01AHSPA")
        #expect(login.value(forHTTPHeaderField: "deviceid") == "device")
        #expect(login.value(forHTTPHeaderField: "User-Agent")?.hasPrefix("Mozilla/5.0 (Linux; Android 10; K)") == true)

        let body = try JSONSerialization.jsonObject(with: StubProtocol.bodies[0]) as? [String: String]
        #expect(body == ["loginId": "test@example.com", "password": "password123"])
    }

    @Test("Hyundai login is unchanged")
    @BetterBlueActor func hyundaiLogin() async throws {
        let client = makeClient(brand: .hyundai)
        _ = try await client.login()

        let login = try request(to: "v2/login")
        #expect(login.url?.absoluteString == "https://mybluelink.ca/tods/api/v2/login")
        #expect(login.value(forHTTPHeaderField: "from") == "SPA")
        #expect(login.value(forHTTPHeaderField: "User-Agent") == "okhttp/4.12.0")
        #expect(login.value(forHTTPHeaderField: "Origin") == nil)
        #expect(login.value(forHTTPHeaderField: "Referer") == nil)

        let body = try JSONSerialization.jsonObject(with: StubProtocol.bodies[0]) as? [String: String]
        #expect(body == ["loginId": "test@example.com", "password": "password123"])
    }

    @Test("Hyundai's default header set is exactly what it was")
    @BetterBlueActor func hyundaiHeaderSet() {
        let client = makeClient(brand: .hyundai)
        #expect(client.headers() == [
            "User-Agent": "okhttp/4.12.0",
            "Accept-Encoding": "gzip, deflate",
            "Content-Type": "application/json;charset=UTF-8",
            "from": "SPA",
            "offset": client.timezoneOffsetHeader,
            "language": "0",
            "client_id": "HATAHSPACA0232141ED9722C67715A0B",
            "client_secret": "CLISCR01AHSPA",
            "deviceid": "device"
        ])
    }

    @Test("Kia's default header set matches the reference's portal profile")
    @BetterBlueActor func kiaHeaderSet() {
        let client = makeClient(brand: .kia)
        #expect(client.headers() == [
            "client_id": "HATAHSPACA0232141ED9722C67715A0B",
            "client_secret": "CLISCR01AHSPA",
            "deviceid": "device",
            "from": "CWP",
            "language": "0",
            "offset": client.timezoneOffsetHeader,
            "User-Agent": HyundaiCanadaAPIClient.kiaUserAgent,
            "Content-Type": "application/json;charset=UTF-8",
            "Accept": "application/json, text/plain, */*",
            "Accept-Language": "en-CA,en-US;q=0.8,en;q=0.5,fr;q=0.3",
            "Origin": "https://kiaconnect.ca",
            "Referer": "https://kiaconnect.ca/login",
            "Sec-Fetch-Dest": "empty",
            "Sec-Fetch-Mode": "cors",
            "Sec-Fetch-Site": "same-origin",
            "Pragma": "no-cache",
            "Cache-Control": "no-cache"
        ])
    }

    @Test("vrfypin omits Vehicleid for Kia only", arguments: [(Brand.kia, String?.none), (.hyundai, "VEHICLE-1")])
    @BetterBlueActor func verifyPin(brand: Brand, vehicleId: String?) async throws {
        try await makeClient(brand: brand).sendCommand(for: Self.vehicle, command: .lock, authToken: Self.token)

        let pin = try request(to: "vrfypin")
        #expect(pin.value(forHTTPHeaderField: "Accesstoken") == "token")
        #expect(pin.value(forHTTPHeaderField: "Vehicleid") == vehicleId)
        #expect(try request(to: "drlck").value(forHTTPHeaderField: "Vehicleid") == "VEHICLE-1")
    }

    @Test("Kia's ordinary commands stay on the portal channel")
    @BetterBlueActor func kiaCommandHeaders() async throws {
        try await makeClient(brand: .kia).sendCommand(for: Self.vehicle, command: .lock, authToken: Self.token)

        let lock = try request(to: "drlck")
        #expect(lock.value(forHTTPHeaderField: "from") == "CWP")
        #expect(lock.value(forHTTPHeaderField: "Referer") == "https://kiaconnect.ca/login")
        #expect(lock.value(forHTTPHeaderField: "priority") == nil)
    }

    @Test("A captcha challenge isn't reported as a wrong password for Kia", arguments: [
        (Brand.kia, APIError.ErrorType.general), (.hyundai, .invalidCredentials)
    ])
    @BetterBlueActor func captchaChallenge(brand: Brand, errorType: APIError.ErrorType) {
        let error = #expect(throws: APIError.self) {
            try makeClient(brand: brand).parseCanadaLoginResponse(Data(Self.failure("7549").utf8))
        }
        #expect(error?.errorType == errorType)
    }

    @Test("A refused verification code isn't reported as a captcha", arguments: [Brand.kia, .hyundai])
    @BetterBlueActor func refusedCode(brand: Brand) async {
        // `validateotp` has answered 7549 too (hyundai_kia_connect_api#1169).
        let client = makeClient(brand: brand, replies: ["validateotp": Self.failure("7549")])
        client.mfaOtpKey = "key"
        let error = await #expect(throws: APIError.self) {
            _ = try await client.verifyMFACode(xid: "xid", otpKey: "", code: "123456")
        }
        #expect(error?.errorType == .invalidCredentials)
        #expect(error?.message == "Verification rejected. Try again or request a new code.")
    }

    @Test("Location uses the SPA channel, with the remote referer for Kia only", arguments: [
        (Brand.kia, "kiaconnect.ca", "CWP", String?.some("https://kiaconnect.ca/remote/")),
        (.hyundai, "mybluelink.ca", "SPA", nil)
    ])
    @BetterBlueActor func locationHeaders(brand: Brand, host: String, channel: String, referer: String?) async throws {
        let client = makeClient(brand: brand)
        _ = try await client.fetchVehicleStatus(for: Self.vehicle, authToken: Self.token, cached: true)

        let location = try request(to: "fndmcr")
        #expect(location.url?.host == host)
        #expect(location.value(forHTTPHeaderField: "from") == "SPA")
        #expect(location.value(forHTTPHeaderField: "Referer") == referer)
        #expect(location.value(forHTTPHeaderField: "Pauth") == "pauth")
        // The override stays on `fndmcr`.
        #expect(try request(to: "lstvhclsts").value(forHTTPHeaderField: "from") == channel)
    }

    // MARK: Refused PIN

    /// Refreshes on a new client, as the self-hosted server does for every
    /// call, and returns how many times that sent the PIN.
    @BetterBlueActor
    private func pinChecksInRefresh(
        brand: Brand = .kia, pin: String = "1234", accountId: UUID, replies: [String: String] = [:]
    ) async throws -> Int {
        let client = makeClient(brand: brand, pin: pin, accountId: accountId, replies: replies)
        let status = try await client.fetchVehicleStatus(for: Self.vehicle, authToken: Self.token, cached: true)
        #expect(status.lockStatus == .locked)
        return StubProtocol.requests.filter { $0.url?.lastPathComponent == "vrfypin" }.count
    }

    @Test("Status refreshes don't send a refused PIN again", arguments: [Brand.kia, .hyundai])
    @BetterBlueActor func refusedPin(brand: Brand) async throws {
        let accountId = UUID()
        let refusal = ["vrfypin": Self.failure("7312")]
        #expect(try await pinChecksInRefresh(brand: brand, accountId: accountId, replies: refusal) == 1)
        #expect(try await pinChecksInRefresh(brand: brand, accountId: accountId) == 0)
        // A corrected PIN, or another account's, is sent.
        #expect(try await pinChecksInRefresh(brand: brand, pin: "5678", accountId: accountId) == 1)
        #expect(try await pinChecksInRefresh(brand: brand, accountId: UUID()) == 1)
    }

    @Test("Location lookups resume once a command's PIN check passes")
    @BetterBlueActor func unlockedPin() async throws {
        let accountId = UUID()
        let locked = ["vrfypin": Self.failure("7316")]
        #expect(try await pinChecksInRefresh(accountId: accountId, replies: locked) == 1)
        #expect(try await pinChecksInRefresh(accountId: accountId) == 0)

        try await makeClient(brand: .kia, accountId: accountId)
            .sendCommand(for: Self.vehicle, command: .lock, authToken: Self.token)
        #expect(try await pinChecksInRefresh(accountId: accountId) == 1)
    }

    @Test("An expired PIN token isn't taken for a refused PIN")
    @BetterBlueActor func expiredPinToken() async throws {
        let accountId = UUID()
        let expired = ["fndmcr": Self.failure("7313")]
        #expect(try await pinChecksInRefresh(accountId: accountId, replies: expired) == 1)
        #expect(try await pinChecksInRefresh(accountId: accountId) == 1)
    }

    @Test("Kia charge limits use the SPA channel, remote referer, and priority")
    @BetterBlueActor func kiaChargeLimitHeaders() async throws {
        let client = makeClient(brand: .kia)
        try await client.sendCommand(
            for: Self.vehicle, command: .setTargetSOC(acLevel: 80, dcLevel: 90), authToken: Self.token
        )

        let limits = try request(to: "evc/setsoc")
        #expect(limits.value(forHTTPHeaderField: "from") == "SPA")
        #expect(limits.value(forHTTPHeaderField: "Referer") == "https://kiaconnect.ca/remote/")
        #expect(limits.value(forHTTPHeaderField: "priority") == "u=1, i")
        #expect(limits.value(forHTTPHeaderField: "offset") == client.timezoneOffsetHeader)
        #expect(limits.value(forHTTPHeaderField: "Pauth") == "pauth")
    }

    @Test("Hyundai charge limits are unchanged")
    @BetterBlueActor func hyundaiChargeLimitHeaders() async throws {
        try await makeClient(brand: .hyundai).sendCommand(
            for: Self.vehicle, command: .setTargetSOC(acLevel: 80, dcLevel: 90), authToken: Self.token
        )

        let limits = try request(to: "evc/setsoc")
        #expect(limits.value(forHTTPHeaderField: "from") == "SPA")
        #expect(limits.value(forHTTPHeaderField: "Referer") == nil)
        #expect(limits.value(forHTTPHeaderField: "priority") == nil)
    }

    // MARK: Parsing

    @Test("Parses a Kia vehicle list")
    @BetterBlueActor func vehicleList() async throws {
        let vehicles = try await makeClient(brand: .kia).fetchVehicles(authToken: Self.token)

        let vehicle = try #require(vehicles.first)
        #expect(vehicle.vin == "TESTVIN0000000001")
        #expect(vehicle.regId == "VEHICLE-1")
        #expect(vehicle.model == "Sportage")
        #expect(vehicle.modelYear == 2024)
        #expect(vehicle.fuelType == .phev)
    }

    @Test("Parses a Kia cached status with the next-service odometer")
    @BetterBlueActor func cachedStatus() async throws {
        let client = makeClient(brand: .kia)
        let vehicle = try #require(try await client.fetchVehicles(authToken: Self.token).first)
        let status = try await client.fetchVehicleStatus(for: vehicle, authToken: Self.token, cached: true)

        #expect(status.lockStatus == .locked)
        #expect(status.evStatus?.evRange.percentage == 51)
        #expect(status.gasRange?.percentage == 83)
        #expect(status.odometer == Distance(length: 244.6, units: .kilometers))
        #expect(status.location.latitude == 45.5)
    }

    /// Keys from tests/fixtures/ca_kia_niro_ev_2022_cached.json.
    private static let tireLamps = [
        "tirePressureLampFL", "tirePressureLampFR", "tirePressureLampRL", "tirePressureLampRR", "tirePressureLampAll"
    ]

    @Test("Reads each tire lamp", arguments: tireLamps)
    @BetterBlueActor func tireLamp(lit: String) throws {
        let lamps = Dictionary(uniqueKeysWithValues: Self.tireLamps.map { ($0, $0 == lit ? 1 : 0) })
        let body = try JSONSerialization.data(withJSONObject: [
            "responseHeader": ["responseCode": 0],
            "result": ["status": ["tirePressureLamp": lamps]]
        ])
        let status = try makeClient(brand: .kia).parseCanadaVehicleStatusResponse(body, for: Self.vehicle)

        let warning = try #require(status.tirePressureWarning)
        let read = [warning.frontLeft, warning.frontRight, warning.rearLeft, warning.rearRight, warning.all]
        #expect(read == Self.tireLamps.map { $0 == lit })
    }
}
