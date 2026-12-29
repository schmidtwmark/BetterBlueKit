//
//  GenesisEuropeTests.swift
//  BetterBlueKit
//
//  Genesis Europe runs the shared EU flows, so these pin what is its own:
//  the hosts, identity headers and constants each request goes out with.
//

import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import Testing
@testable import BetterBlueKit

#if canImport(CryptoKit)
import CryptoKit
#else
import Crypto
#endif

@BetterBlueActor
@Suite("Genesis Europe", .serialized)
struct GenesisEuropeTests {
    private final class StubProtocol: URLProtocol, @unchecked Sendable {
        nonisolated(unsafe) static var requests: [URLRequest] = []
        nonisolated(unsafe) static var bodies: [String: Data] = [:]
        /// Whether the fingerprint gate turns down the signed code exchange.
        nonisolated(unsafe) static var gateRejects = false

        override class func canInit(with _: URLRequest) -> Bool { true }
        override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

        override func startLoading() {
            let path = request.url?.path ?? ""
            Self.requests.append(request)
            Self.bodies[path] = Self.body(of: request)
            var status = 200
            var headers = ["Content-Type": "application/json"]
            var body = "{}"
            switch path {
            case "/auth/api/v1/accounts/certs":
                // Any well-formed 2048-bit modulus will do: nothing decrypts it.
                let modulus = Data([0xC1] + [UInt8](repeating: 0xAB, count: 254) + [0x01])
                    .base64EncodedString()
                    .replacingOccurrences(of: "+", with: "-")
                    .replacingOccurrences(of: "/", with: "_")
                    .replacingOccurrences(of: "=", with: "")
                body = #"{"retValue":{"n":"\#(modulus)","e":"AQAB","kid":"k1"}}"#
            case "/auth/account/signin":
                status = 302
                headers["Location"] = "https://oneapp.genesis.com/redirect?code=signin-code&state=ccsp"
            case "/auth/v1/token" where Self.gateRejects:
                status = 400
                body = #"{"code":9035,"message":"rejected"}"#
            case "/auth/v1/token", "/domain/api/v1/auth/token":
                body = #"{"accessToken":"cci-access","refreshToken":"cci-refresh"}"#
            case "/auth/v1/token-exchange":
                body = #"{"accessToken":"ccs-access","expiresTime":86400}"#
            case "/api/v1/spa/notifications/register":
                body = #"{"resMsg":{"deviceId":"registered-device"}}"#
            default:
                break
            }
            let response = HTTPURLResponse(
                url: request.url!, statusCode: status, httpVersion: "HTTP/1.1", headerFields: headers
            )!
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: Data(body.utf8))
            client?.urlProtocolDidFinishLoading(self)
        }

        override func stopLoading() {}

        /// URLSession may hand a protocol the body as a stream instead of data.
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

    private static let configuration = APIClientConfiguration(
        region: .europe,
        brand: .genesis,
        username: "test@example.com",
        password: "password123",
        pin: "0000",
        accountId: UUID(),
        deviceId: "11111111-2222-3333-4444-555555555555"
    )

    private func stubbedClient(gateRejects: Bool = false) -> GenesisEuropeAPIClient {
        StubProtocol.requests = []
        StubProtocol.bodies = [:]
        StubProtocol.gateRejects = gateRejects
        let session = URLSessionConfiguration.ephemeral
        session.protocolClasses = [StubProtocol.self]
        return GenesisEuropeAPIClient(
            configuration: Self.configuration, urlSession: URLSession(configuration: session)
        )
    }

    @Test("The factory builds a beta, PIN-gated Genesis Europe client")
    func testFactory() throws {
        let client = try createBetterBlueKitAPIClient(configuration: Self.configuration)
        #expect(client is GenesisEuropeAPIClient)
        #expect(supportedRegions(for: .genesis).contains(.europe))
        #expect(betaRegions(for: .genesis).contains(.europe))
        #expect(requiresPin(brand: .genesis, region: .europe))
    }

    @Test("The API host has a hyphen after prd and no port")
    func testHost() {
        let client = GenesisEuropeAPIClient(configuration: Self.configuration)
        #expect(client.baseURL == "https://prd-eu-ccapi.genesis.com")
        #expect(client.apiHost == "prd-eu-ccapi.genesis.com")
    }

    /// The fixed vector that pins the Genesis signing constants in
    /// hyundai_kia_connect_api's `tests/test_eu_cci_fingerprint.py`. The
    /// constants were live-verified on 2026-10-28. The vector was not: its
    /// timestamp is from 2023, so the gate would refuse it.
    @Test("X-Fingerprint matches the pinned Genesis vector")
    func testFingerprintVector() {
        let headers = [
            "client-id": "com.genesis.oneapp.eu",
            "client-name": "GenesisEU",
            "client-version": "1.4.0",
            "client-os-code": "android",
            "client-os-version": "14",
            "X-Timestamp": "1700000000123"
        ]
        let signature = EuropeCCIFingerprint.signature(
            headers: headers, keyPieces: EuropeCCIConfig.genesis.fingerprintKey
        )
        #expect(signature == "4fdf3bc26ed4a9d7f8d4c8c01b14b70631b3e681c9284ff064fcbc30df087f5a")
    }

    @Test("Password sign-in goes to the Genesis hosts with the Genesis identity")
    func testPasswordSignIn() async throws {
        let token = try await stubbedClient().login()
        #expect(token.accessToken == "ccs-access")
        #expect(CCITokenSet.decodeFromStorage(token.refreshToken)?.accessToken == "cci-access")

        let urls = StubProtocol.requests.compactMap(\.url)
        #expect(urls.map { "\($0.host ?? "")\($0.path)" } == [
            "idpconnect-eu.genesis.com/auth/api/v2/user/oauth2/authorize",
            "idpconnect-eu.genesis.com/auth/api/v1/accounts/certs",
            "idpconnect-eu.genesis.com/auth/account/signin",
            "cci-api-eu.genesis.com/auth/v1/token",
            "cci-api-eu.genesis.com/auth/v1/token-exchange"
        ])

        let authorize = try #require(urls.first.flatMap { URLComponents(url: $0, resolvingAgainstBaseURL: false) })
        let query = Dictionary(uniqueKeysWithValues: (authorize.queryItems ?? []).map { ($0.name, $0.value ?? "") })
        #expect(query["client_id"] == "50e3b8b0-ced5-43b7-8a42-f86ac92fe50e")
        #expect(query["redirect_uri"] == "https://oneapp.genesis.com/redirect")

        let signed = StubProtocol.requests.filter { $0.url?.host == "cci-api-eu.genesis.com" }
        for request in signed {
            #expect(request.value(forHTTPHeaderField: "client-id") == "com.genesis.oneapp.eu")
            #expect(request.value(forHTTPHeaderField: "client-name") == "GenesisEU")
            #expect(request.value(forHTTPHeaderField: "X-Brand") == "Genesis")
        }
    }

    @Test("A rejected signature falls back to the unsigned route with the Genesis identity")
    func testUnsignedFallback() async throws {
        let token = try await stubbedClient(gateRejects: true).login()
        #expect(token.accessToken == "ccs-access")

        let unsigned = try #require(StubProtocol.requests.first { $0.url?.path == "/domain/api/v1/auth/token" })
        #expect(unsigned.url?.host == "cci-api-eu.genesis.com")
        #expect(unsigned.value(forHTTPHeaderField: "client-name") == "genesis")
        #expect(unsigned.value(forHTTPHeaderField: "client-os-version") == "18.7")
        #expect(unsigned.value(forHTTPHeaderField: "client-notification-provider-type") == "APNS")
    }

    @Test("Device registration sends the Genesis constants and stamp")
    func testDeviceRegistration() async throws {
        let deviceId = try await stubbedClient().registerDevice()
        #expect(deviceId == "registered-device")

        let request = try #require(StubProtocol.requests.first)
        let path = "/api/v1/spa/notifications/register"
        #expect(request.url?.absoluteString == "https://prd-eu-ccapi.genesis.com\(path)")
        #expect(request.value(forHTTPHeaderField: "ccsp-service-id") == "3020afa2-30ff-412a-aa51-d28fbe901e10")
        let appId = "f11f2b86-e0e7-4851-90df-5600b01d8b70"
        #expect(request.value(forHTTPHeaderField: "ccsp-application-id") == appId)

        let body = try #require(StubProtocol.bodies[path])
        let json = try #require(try JSONSerialization.jsonObject(with: body) as? [String: Any])
        #expect(json["pushType"] as? String == "GCM")

        let stamp = try #require(request.value(forHTTPHeaderField: "Stamp").flatMap { Data(base64Encoded: $0) })
        let pad = try #require(Data(base64Encoded: GenesisEuropeAPIClient.brandSpec.authCfb))
        // XOR with whatever pad made the stamp always round-trips, so only a
        // digest catches another brand's pad.
        #expect(SHA256.hash(data: pad).map { String(format: "%02x", $0) }.joined()
            == "ea7de739e5821987b21db41d564882550cf67558b01f345e9d8d70e67138e1ed")
        let message = String(bytes: zip(stamp, pad).map { $0 ^ $1 }, encoding: .utf8) ?? ""
        #expect(message.hasPrefix("\(appId):"))
    }

    @Test("A vehicle list and status parse through the Genesis client")
    func testParsing() throws {
        let client = GenesisEuropeAPIClient(configuration: Self.configuration)
        let vehicles = try client.parseVehiclesResponse(Data(KiaEuropeSampleJSON.vehiclesList.utf8))
        let vehicle = try #require(vehicles.first)
        #expect(vehicle.fuelType == .electric)
        #expect(vehicle.marketOptions?.ccs2Supported == true)

        let status = try client.parseVehicleStatusResponse(
            Data(KiaEuropeSampleJSON.vehicleStatusCCS2.utf8),
            Data(KiaEuropeSampleJSON.parkLocation.utf8),
            for: vehicle
        )
        #expect(status.vin == vehicle.vin)
        #expect(status.evStatus?.evRange.percentage == 57)
    }
}
