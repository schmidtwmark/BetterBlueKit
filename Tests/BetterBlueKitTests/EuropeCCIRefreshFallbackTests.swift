//
//  EuropeCCIRefreshFallbackTests.swift
//  BetterBlueKit
//
//  Kia EU ends sessions about four hours after a password login: the next
//  token-refresh answers HTTP 400 with code 9034. That has to fall back to
//  a password login, or the account stays dead until it is re-added.
//

import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import Testing
@testable import BetterBlueKit

@Suite("Europe CCI refresh fallback", .serialized)
struct EuropeCCIRefreshFallbackTests {
    private final class StubProtocol: URLProtocol, @unchecked Sendable {
        nonisolated(unsafe) static var refreshCode = 0
        nonisolated(unsafe) static var paths: [String] = []

        override class func canInit(with _: URLRequest) -> Bool { true }
        override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

        override func startLoading() {
            let path = request.url?.path ?? ""
            Self.paths.append(path)
            let isRefresh = path.hasSuffix("token-refresh")
            // Only the refresh is under test; the password login stops at its first request.
            let status = isRefresh ? 400 : 500
            let body = isRefresh ? #"{"code":\#(Self.refreshCode),"message":"rejected"}"# : "{}"
            let response = HTTPURLResponse(
                url: request.url!, statusCode: status, httpVersion: "HTTP/1.1",
                headerFields: ["Content-Type": "application/json"]
            )!
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: Data(body.utf8))
            client?.urlProtocolDidFinishLoading(self)
        }

        override func stopLoading() {}
    }

    @BetterBlueActor
    private func passwordLoginAttempts(refreshCode: Int) async -> Int {
        StubProtocol.refreshCode = refreshCode
        StubProtocol.paths = []
        let session = URLSessionConfiguration.ephemeral
        session.protocolClasses = [StubProtocol.self]
        let stored = CCITokenSet(
            accessToken: "a", refreshToken: "r", exchangeableAccessToken: "ea",
            exchangeableRefreshToken: "er", nonCcsToken: "n", nonCcsRefreshToken: "nr", idToken: "i"
        ).encodeForStorage()
        let client = KiaEuropeAPIClient(
            configuration: APIClientConfiguration(
                region: .europe, brand: .kia, username: "test@example.com", password: "password123",
                refreshToken: stored, pin: "1234", accountId: UUID(), deviceId: "device"
            ),
            urlSession: URLSession(configuration: session)
        )
        await #expect(throws: (any Error).self) { _ = try await client.login() }
        #expect(StubProtocol.paths.first?.hasSuffix("token-refresh") == true)
        return StubProtocol.paths.filter { $0.hasSuffix("oauth2/authorize") }.count
    }

    @Test("An ended session falls back to password login", arguments: [9030, 9034])
    func endedSessionFallsBack(code: Int) async {
        #expect(await passwordLoginAttempts(refreshCode: code) == 1)
    }

    @Test("Other refresh errors do not trigger a password login", arguments: [9001, 9013])
    func otherErrorsDoNotFallBack(code: Int) async {
        #expect(await passwordLoginAttempts(refreshCode: code) == 0)
    }
}
