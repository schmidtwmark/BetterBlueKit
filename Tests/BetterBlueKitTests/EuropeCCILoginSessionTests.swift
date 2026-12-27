//
//  EuropeCCILoginSessionTests.swift
//  BetterBlueKit
//
//  The IDP only answers the signin POST with an auth code when the POST
//  carries the cookies the authorize GET set; without them it sends valid
//  credentials back to the login page, which reads as a wrong password
//  (BetterBlue#141). A URLProtocol stub bypasses URLSession's cookie
//  handling, so these tests run the real flow against a loopback server.
//

import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
#if canImport(Darwin)
import Darwin
#elseif canImport(Android)
import Android
#elseif canImport(Glibc)
import Glibc
#elseif canImport(Musl)
import Musl
#endif
import Testing
@testable import BetterBlueKit

/// A stand-in for idpconnect-eu and cci-api-eu on 127.0.0.1. Serves one
/// request per connection.
private final class LoopbackIDP: @unchecked Sendable {
    struct Request {
        let method: String
        let target: String
        let cookie: String
    }

    static let sessionCookie = "SESSION=idp-session"
    static let modulus =
        "0F-4_XIsCFJ2o3QoYtOxxGWLRJh9GT6p7E8QHLLIyjCdKdKhjNffLKcFwPKYOmsiAa0ucMBXkSvCFkeJsr-9d7Kt42qbmHTEEtLbNXmRvJUR"
        + "_dvy3tw8FYmh7mMqPsdeB50j_UwKVx1-gHf0pPFZRE70elpjRVdrqsbebL55foTDXcZ9zDIiJyTghcJ_EbxjWMjjXtgkQ1eMU8cBWkb-8d3k"
        + "KCdTkmFyCEWZqspjhC6YcBDetzuHivKed1QjoAfjQRcjGUsNc2y9iGtSOlZVWM_JTn1GknoI3sqvJZhPacHg0pnN-6QLFNC1o7DhjCEut1EY"
        + "MKD1MaNddg7DLQwhIw"

    let port: UInt16
    private let listener: Int32
    private let lock = NSLock()
    private var recorded: [Request] = []

    var requests: [Request] {
        lock.lock()
        defer { lock.unlock() }
        return recorded
    }

    init() throws {
        #if canImport(Glibc)
        let streamType = Int32(SOCK_STREAM.rawValue)
        #else
        let streamType = Int32(SOCK_STREAM)
        #endif
        let descriptor = socket(AF_INET, streamType, 0)
        guard descriptor >= 0 else { throw POSIXError(.EIO) }
        var reuse: Int32 = 1
        setsockopt(descriptor, SOL_SOCKET, SO_REUSEADDR, &reuse, socklen_t(MemoryLayout<Int32>.size))

        var address = sockaddr_in()
        address.sin_family = sa_family_t(AF_INET)
        address.sin_addr.s_addr = inet_addr("127.0.0.1")
        address.sin_port = 0 // any free port
        var length = socklen_t(MemoryLayout<sockaddr_in>.size)
        let bound = withUnsafeMutablePointer(to: &address) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) { generic in
                bind(descriptor, generic, length) == 0
                    && listen(descriptor, 8) == 0
                    && getsockname(descriptor, generic, &length) == 0
            }
        }
        guard bound else {
            close(descriptor)
            throw POSIXError(.EADDRNOTAVAIL)
        }
        listener = descriptor
        port = UInt16(bigEndian: address.sin_port)

        let thread = Thread { [self] in
            while true {
                let connection = accept(descriptor, nil, nil)
                guard connection >= 0 else { return }
                serve(connection)
                close(connection)
            }
        }
        thread.start()
    }

    func stop() {
        shutdown(listener, Int32(SHUT_RDWR))
        close(listener)
    }

    private func serve(_ connection: Int32) {
        #if canImport(Darwin)
        var noSigpipe: Int32 = 1
        setsockopt(connection, SOL_SOCKET, SO_NOSIGPIPE, &noSigpipe, socklen_t(MemoryLayout<Int32>.size))
        let sendFlags: Int32 = 0
        #else
        let sendFlags = Int32(MSG_NOSIGNAL)
        #endif

        // Read the head, then whatever is left of a Content-Length body.
        var received = [UInt8]()
        var headEnd: Int?
        var expected = Int.max
        var chunk = [UInt8](repeating: 0, count: 8192)
        while received.count < expected {
            let count = recv(connection, &chunk, chunk.count, 0)
            guard count > 0 else { break }
            received.append(contentsOf: chunk[0 ..< count])
            if headEnd == nil, let end = Self.endOfHead(in: received) {
                headEnd = end
                let head = String(decoding: received[0 ..< end], as: UTF8.self)
                expected = end + (Int(Self.header("content-length", in: head) ?? "") ?? 0)
            }
        }
        guard let headEnd else { return }

        let head = String(decoding: received[0 ..< headEnd], as: UTF8.self)
        let requestLine = head.split(separator: "\r\n").first?.split(separator: " ") ?? []
        guard requestLine.count >= 2 else { return }
        let request = Request(
            method: String(requestLine[0]),
            target: String(requestLine[1]),
            cookie: Self.header("cookie", in: head) ?? ""
        )
        lock.lock()
        recorded.append(request)
        lock.unlock()

        let (status, headers, body) = response(to: request)
        var text = "HTTP/1.1 \(status) Stub\r\n"
        for (name, value) in headers {
            text += "\(name): \(value)\r\n"
        }
        text += "Content-Length: \(body.utf8.count)\r\nConnection: close\r\n\r\n\(body)"
        let bytes = Array(text.utf8)
        var sent = 0
        while sent < bytes.count {
            let count = bytes[sent...].withUnsafeBytes { send(connection, $0.baseAddress, $0.count, sendFlags) }
            guard count > 0 else { break }
            sent += count
        }
    }

    private func response(to request: Request) -> (Int, [(String, String)], String) {
        let path = request.target.split(separator: "?").first.map(String.init) ?? ""
        switch (request.method, path) {
        case ("GET", "/auth/api/v2/user/oauth2/authorize"):
            // The real authorize also redirects before the login page loads.
            return (302, [("Location", "/auth/login-page"), ("Set-Cookie", "\(Self.sessionCookie); Path=/")], "")
        case ("GET", "/auth/login-page"):
            return (200, [("Content-Type", "text/html")], "<html>login</html>")
        case ("GET", "/auth/api/v1/accounts/certs"):
            let jwk = #"{"retValue":{"kty":"RSA","kid":"test-kid","e":"AQAB","n":"\#(Self.modulus)"}}"#
            return (200, [("Content-Type", "application/json")], jwk)
        case ("POST", CCISigninRedirectDelegate.signinPath):
            let location = request.cookie.contains(Self.sessionCookie)
                ? "http://127.0.0.1:\(port)/redirect?code=testcode&state=ccsp&login_success=y"
                : "/auth/api/v2/user/oauth2/authorize?state=ccsp"
            return (302, [("Location", location)], "")
        default:
            // Includes the token exchange: the flow under test ends there.
            return (500, [("Content-Type", "application/json")], "{}")
        }
    }

    private static func endOfHead(in bytes: [UInt8]) -> Int? {
        let terminator: [UInt8] = [13, 10, 13, 10]
        guard bytes.count >= 4 else { return nil }
        for start in 0 ... bytes.count - 4 where Array(bytes[start ..< start + 4]) == terminator {
            return start + 4
        }
        return nil
    }

    private static func header(_ name: String, in head: String) -> String? {
        for line in head.split(separator: "\r\n").dropFirst() {
            let parts = line.split(separator: ":", maxSplits: 1)
            if parts.count == 2, parts[0].lowercased() == name {
                return parts[1].trimmingCharacters(in: .whitespaces)
            }
        }
        return nil
    }
}

@BetterBlueActor
@Suite("Europe CCI login session")
struct EuropeCCILoginSessionTests {

    private func signinRequest() throws -> URLRequest {
        let url = try #require(URL(string: "https://idpconnect-eu.hyundai.com/auth/account/signin"))
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        return request
    }

    @Test("Only the signin redirect is captured; authorize redirects are followed")
    func testRedirectPolicy() throws {
        let authorize = try #require(
            URL(string: "https://idpconnect-eu.hyundai.com/auth/api/v2/user/oauth2/authorize?state=ccsp")
        )
        #expect(CCISigninRedirectDelegate.capturesRedirect(of: try signinRequest()))
        #expect(!CCISigninRedirectDelegate.capturesRedirect(of: URLRequest(url: authorize)))
        #expect(!CCISigninRedirectDelegate.capturesRedirect(of: nil))
    }

    @Test("The login session keeps cookies, in a store of its own")
    func testSessionCookieStore() throws {
        let session = makeCCILoginSession(from: .ephemeral)
        defer { session.invalidateAndCancel() }
        let storage = try #require(session.configuration.httpCookieStorage)
        let url = try #require(URL(string: "https://idpconnect-eu.hyundai.com/auth/"))
        let cookie = try #require(HTTPCookie(properties: [
            .name: "SESSION", .value: "idp-session", .domain: "idpconnect-eu.hyundai.com", .path: "/"
        ]))
        storage.setCookie(cookie)
        #expect(storage.cookies(for: url)?.map(\.name) == ["SESSION"])
        #expect(HTTPCookieStorage.shared.cookies(for: url)?.contains { $0.name == "SESSION" } != true)
    }

    @Test("The signin POST presents the authorize cookies and its code reaches the token exchange")
    func testSigninCarriesAuthorizeCookies() async throws {
        let server = try LoopbackIDP()
        defer { server.stop() }
        let base = "http://127.0.0.1:\(server.port)"
        let kia = EuropeCCIConfig.kia
        let config = EuropeCCIConfig(
            idpHost: base,
            oneAppClientId: kia.oneAppClientId,
            oneAppRedirectURI: kia.oneAppRedirectURI,
            cciBaseURL: base,
            packageId: kia.packageId,
            clientName: kia.clientName,
            clientOSVersion: kia.clientOSVersion,
            notificationProvider: kia.notificationProvider,
            fingerprintClientName: kia.fingerprintClientName,
            brandLabel: kia.brandLabel,
            fingerprintKey: kia.fingerprintKey
        )
        let client = KiaEuropeAPIClient(configuration: APIClientConfiguration(
            region: .europe,
            brand: .kia,
            username: "test@example.com",
            password: "password123",
            pin: "0000",
            accountId: UUID(),
            deviceId: "11111111-2222-3333-4444-555555555555"
        ))

        // The stub fails the token exchange, so the login always throws;
        // what matters is how far it got and why it stopped.
        var failure: APIError?
        do {
            _ = try await client.cciPasswordLogin(config: config)
        } catch let error as APIError {
            failure = error
        }
        #expect(failure?.errorType == .serverError)

        let requests = server.requests
        let signin = try #require(requests.first { $0.target == CCISigninRedirectDelegate.signinPath })
        #expect(signin.cookie.contains(LoopbackIDP.sessionCookie))
        // The authorize redirect was followed; the signin redirect was not.
        #expect(requests.contains { $0.target == "/auth/login-page" })
        #expect(!requests.contains { $0.target.hasPrefix("/redirect") })
        #expect(requests.contains { $0.target == "/auth/v1/token?code=testcode" })
    }
}
