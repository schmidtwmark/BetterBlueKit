//
//  HyundaiChinaAPIClient+Login.swift
//  BetterBlueKit
//
//  The UARS sign-in: open a web session, sign in on the CCSP gateway, then
//  read the tokens out of the page the gateway redirects to.
//

import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

extension HyundaiChinaAPIClient {

    private var uarsURL: String { "https://\(uarsHost)" }

    private var signInRefused: APIError {
        APIError.invalidCredentials(
            "\(brand.displayName) refused the sign-in. Check your email and password. " +
                "Accounts that require SMS or WeChat sign-in aren't supported.",
            apiName: apiName
        )
    }

    /// Visits the UARS and authorize pages for their session cookies.
    func openSignInSession(_ session: URLSession) async throws {
        let deviceUUID = UUID().uuidString
        // Written out to keep the official app's key order.
        let stateJSON = #"{"interfaceId":"UARS-COM-040","accUnqNo":"","deviceUuid":"\#(deviceUUID)","webRedirect":""}"#
        let state = Data(stateJSON.utf8).base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")

        let start = "\(uarsURL)/join/account/loginInit.do?cocd=H&deviceUuid=\(deviceUUID)&redirect="
        guard let startURL = URL(string: start) else {
            throw APIError(message: "Invalid sign-in URL", apiName: apiName)
        }
        _ = try await fetchSignInPage(startURL, session: session)

        // Only the slashes of the callback path are encoded, as the app does.
        // `zh` is only the reference's fallback language and its usual caller
        // passes `en`, so try that first if the gateway rejects this step.
        let authorize = try makeRequest(
            "/api/v1/user/oauth2/authorize?response_type=code&client_id=\(credentials.serviceId)"
                + "&redirect_uri=\(uarsURL)%2Fjoin%2Fccsp%2FloginCallback.do"
                + "&state=\(state)&lang=zh&scope=url.login"
        )
        _ = try await performLoggedRequest(authorize, requestType: .login, session: session, validateStatus: false)
    }

    /// Signs in and returns the UARS page to fetch next.
    func fetchCallbackURL(_ session: URLSession) async throws -> URL {
        var request = try makeRequest("/api/v1/user/signin", method: .POST)
        request.setValue(credentials.serviceId, forHTTPHeaderField: "ccsp-service-id")
        request.setValue(credentials.appId, forHTTPHeaderField: "ccsp-application-id")
        request.setValue("application/json;charset=UTF-8", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONSerialization.data(withJSONObject: signInBody)

        let (data, response) = try await performLoggedRequest(
            request, requestType: .login, session: session, validateStatus: false
        )
        let redirect = try signInRedirect(data, status: response.statusCode)
        // The URL comes from a response and the request carries the session,
        // so only this brand's UARS host is asked for it, over TLS.
        guard let url = URL(string: redirect), isUARSPage(url) else {
            throw unexpectedRedirect
        }
        return url
    }

    private func isUARSPage(_ url: URL) -> Bool {
        url.scheme?.lowercased() == "https" && url.host?.lowercased() == uarsHost
    }

    private var unexpectedRedirect: APIError {
        APIError.logError("Sign-in redirected somewhere unexpected; stopped.", apiName: apiName)
    }

    /// The `redirectUrl` of the sign-in answer. A server fault must not be
    /// reported as a wrong password, so the HTTP status is read before the body.
    private func signInRedirect(_ data: Data, status: Int) throws -> String {
        if status == 429 || status >= 500 {
            throw APIError.serverError(
                "\(brand.displayName)'s sign-in is unavailable (HTTP \(status)). Try again later.",
                apiName: apiName
            )
        }
        // Keeps the typed errors, such as too many requests. Codes it doesn't
        // know count as a refusal.
        do {
            try checkCCSPResponseForErrors(data: data)
        } catch let error as APIError where Self.isRejection(error) {
            // Judged by the status and body below.
        }
        let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        let redirect = json?["redirectUrl"] as? String ?? ""
        // The password was accepted but the account has something to finish
        // first, as in `parseAuthorizationCode`. Brazil's server also sends
        // this with HTTP 400, so it's read before the refusals.
        if redirect.isEmpty, let step: Int = extractNumber(from: json?["step"]) {
            throw APIError.logError(signInStepMessage(step), apiName: apiName)
        }
        if [400, 401, 403].contains(status) { throw signInRefused }
        guard (200..<300).contains(status), json != nil else {
            throw APIError.serverError(
                "\(brand.displayName)'s sign-in gave an unreadable answer (HTTP \(status)). Try again later.",
                apiName: apiName
            )
        }
        if redirect.isEmpty { throw signInRefused }
        return redirect
    }

    func fetchCallbackPage(_ url: URL, session: URLSession) async throws -> String {
        let (data, response) = try await fetchSignInPage(url, session: session)
        // The session follows redirects, so tokens are read only from a page
        // that still came from UARS.
        guard let finalURL = response.url, isUARSPage(finalURL) else {
            throw unexpectedRedirect
        }
        guard (200..<300).contains(response.statusCode) else {
            throw APIError.logError(
                "Sign-in callback failed with HTTP \(response.statusCode)", apiName: apiName
            )
        }
        return String(bytes: data, encoding: .utf8) ?? ""
    }

    /// Status isn't validated here: an error would quote the page, which can
    /// hold tokens.
    private func fetchSignInPage(_ url: URL, session: URLSession) async throws -> (Data, HTTPURLResponse) {
        var request = URLRequest(url: url)
        request.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        return try await performLoggedRequest(request, requestType: .login, session: session, validateStatus: false)
    }

    func parseCallbackToken(_ html: String) throws -> AuthToken {
        guard let bundle = Self.tokenBundle(in: html),
              let token = bundle["ccspToken"] as? [String: Any],
              let accessToken = token["accessToken"] as? String, !accessToken.isEmpty else {
            throw APIError.logError("Sign-in returned no access token. Try again.", apiName: apiName)
        }
        // The shared headers send "Bearer", so refuse anything else.
        if let type = token["tokenType"] as? String, type.caseInsensitiveCompare("Bearer") != .orderedSame {
            throw APIError.logError("Sign-in returned an unsupported token type", apiName: apiName)
        }
        let lifetime: Double = extractNumber(from: token["expiresIn"]) ?? 21600
        return AuthToken(
            accessToken: accessToken,
            refreshToken: (token["refreshToken"] ?? token["refresh_token"]) as? String ?? "",
            expiresAt: Date().addingTimeInterval(lifetime)
        )
    }

    // MARK: - Token bundle

    /// The `data` object of the JSON the callback page embeds, normally as a
    /// JavaScript template literal. Follows `_extract_uars_login_bundle`.
    private static func tokenBundle(in html: String) -> [String: Any]? {
        if let regex = try? NSRegularExpression(
            pattern: "=\\s*`(\\{.*?\\})\\s*`", options: .dotMatchesLineSeparators
        ) {
            for match in regex.matches(in: html, range: NSRange(html.startIndex..., in: html)) {
                guard let range = Range(match.range(at: 1), in: html),
                      let object = jsonObject(Data(html[range].utf8)),
                      let data = tokenData(in: object) else { continue }
                return data
            }
        }
        return tokenBundleByBraceMatching(in: html)
    }

    /// Fallback: tries each object enclosing a `"uarsToken"`, innermost first.
    private static func tokenBundleByBraceMatching(in html: String) -> [String: Any]? {
        let bytes = Array(html.utf8)
        let marker = Array("\"uarsToken\"".utf8)
        let openings = bytes.indices.filter { bytes[$0] == UInt8(ascii: "{") }
        for position in bytes.indices where bytes[position...].starts(with: marker) {
            for start in openings.reversed() where start < position {
                guard let object = enclosedObject(at: start, in: bytes) else { continue }
                if let data = tokenData(in: object) { return data }
                if hasUARSToken(object) { return object }
            }
        }
        return nil
    }

    private static func enclosedObject(at start: Int, in bytes: [UInt8]) -> [String: Any]? {
        var depth = 0
        for index in start..<bytes.count {
            if bytes[index] == UInt8(ascii: "{") {
                depth += 1
            } else if bytes[index] == UInt8(ascii: "}") {
                depth -= 1
                if depth == 0 { return jsonObject(Data(bytes[start...index])) }
            }
        }
        return nil
    }

    private static func jsonObject(_ data: Data) -> [String: Any]? {
        try? JSONSerialization.jsonObject(with: data) as? [String: Any]
    }

    private static func tokenData(in object: [String: Any]) -> [String: Any]? {
        guard let data = object["data"] as? [String: Any], hasUARSToken(data) else { return nil }
        return data
    }

    private static func hasUARSToken(_ object: [String: Any]) -> Bool {
        (object["uarsToken"] as? String)?.isEmpty == false
    }
}
