//
//  StubServer.swift
//  BetterBlueKit
//
//  Fake HTTP server for client tests.
//

import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import Testing

/// Parent of every suite that uses `StubServer`. The stub keeps process-wide
/// state, so those suites must not run at the same time as each other.
@Suite(.serialized)
enum StubServerSuites {}

/// Answers by URL path suffix, in order, and records what was sent.
final class StubServer: URLProtocol, @unchecked Sendable {
    struct Sent {
        let line: String
        let host: String?
        /// Still percent-encoded.
        let query: String?
        let headers: Headers
        let body: String
        let timeout: TimeInterval
    }

    /// Request headers, looked up without regard to case. Foundation on Linux
    /// stores each name capitalised (`ccsp-service-id` arrives as
    /// `Ccsp-Service-Id`), so an exact-case lookup only works on Apple platforms.
    struct Headers {
        private let fields: [String: String]

        init(_ fields: [String: String]) {
            self.fields = Dictionary(
                fields.map { ($0.key.lowercased(), $0.value) }, uniquingKeysWith: { first, _ in first }
            )
        }

        subscript(name: String) -> String? { fields[name.lowercased()] }
    }

    nonisolated(unsafe) static var routes: [String: [(Int, String)]] = [:]
    nonisolated(unsafe) static var requests: [Sent] = []
    /// Routes whose answer claims to come from another URL, as it does after
    /// a followed redirect.
    nonisolated(unsafe) static var answeredFrom: [String: URL] = [:]
    static var paths: [String] { requests.map(\.line) }

    static func reset(_ routes: [String: [(Int, String)]]) {
        self.routes = routes
        requests = []
        answeredFrom = [:]
    }

    static func json(_ index: Int) -> NSDictionary? {
        (try? JSONSerialization.jsonObject(with: Data(requests[index].body.utf8))) as? NSDictionary
    }

    override class func canInit(with _: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        let path = request.url!.path
        Self.requests.append(Sent(
            line: "\(request.httpMethod!) \(path)", host: request.url?.host,
            query: request.url?.query,
            headers: Headers(request.allHTTPHeaderFields ?? [:]), body: readBody(),
            timeout: request.timeoutInterval
        ))
        var answer = (404, "{}")
        if let route = Self.routes.keys.first(where: { path.hasSuffix($0) }), !Self.routes[route]!.isEmpty {
            answer = Self.routes[route]!.removeFirst()
        }
        let response = HTTPURLResponse(
            url: Self.answeredFrom.first { path.hasSuffix($0.key) }?.value ?? request.url!, statusCode: answer.0, httpVersion: "HTTP/1.1",
            headerFields: ["Content-Type": "application/json"]
        )!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(answer.1.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}

    static func session() -> URLSession {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [StubServer.self]
        return URLSession(configuration: configuration)
    }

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
