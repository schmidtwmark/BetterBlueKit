//
//  CCSPPasswordClient.swift
//  BetterBlueKit
//
//  Login, device registration, PIN exchange and request plumbing for the CCSP
//  backends that still use the plain email/password signin: India,
//  Australia, New Zealand, Japan and Brazil. China shares the vehicle, PIN
//  and command plumbing but has its own sign-in. Europe runs the same
//  platform but signs in through OneApp/CCI
//  (see `EuropeCCSPClient`).
//

import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// Base class for the India, Australia/New Zealand, Japan, China and Brazil
/// clients. India, Australia/NZ and China serve multiple brands on a shared
/// backend, differing only in host and `CCSPAppCredentials`. Japan and Brazil
/// are Hyundai only.
@BetterBlueActor
public class CCSPPasswordClient: APIClientBase {

    /// `User-Agent` of the official app the backend expects.
    var userAgent: String { "okhttp/3.12.0" }

    /// Language the sign-in page is asked for; nil asks for none. Japan's
    /// gateway takes credentials only once the session has a language.
    var signInLanguage: String? { nil }

    /// JSON body of the sign-in request.
    var signInBody: [String: Any] { ["email": username, "password": password] }

    /// Path and query of the PIN exchange. The empty `token` query is what
    /// the India and Australia apps send.
    var pinPath: String { "/api/v1/user/pin?token=" }

    /// The `Stamp` header of device registration and token requests.
    var stampHeaders: [String: String] {
        ["Stamp": Self.ccspStamp(appId: credentials.appId, key: credentials.stampKey)]
    }

    /// Headers of device registration besides the service and application ids
    /// and the user agent.
    var registrationHeaders: [String: String] { stampHeaders }

    /// Headers of the sign-in request.
    var signInHeaders: [String: String] { ["Content-Type": "application/json"] }

    /// Fields every token request carries besides the grant's own.
    var tokenFields: [(String, String)] { [] }

    /// Headers of the PIN exchange. India and Australia send the account's
    /// headers; a region whose app names the car there overrides this.
    func pinHeaders(authToken: AuthToken, vehicle: Vehicle) -> [String: String] {
        authorizedHeaders(authToken: authToken)
    }

    var credentials: CCSPAppCredentials { .app(for: brand, in: region) }
    var baseURL: String { region.apiBaseURL(for: brand) }
    private var redirectURI: String { "\(baseURL)/api/v1/user/oauth2/redirect" }

    private var controlToken = ""
    private var controlTokenExpiration = Date.distantPast
    /// Set once the server refuses the PIN, so a wrong PIN is never sent
    /// repeatedly and can't lock the account. The app builds a new client
    /// when the user edits their PIN. It also builds one for each background
    /// refresh, so Japan, whose refreshes send the PIN, keeps its own record.
    private var pinRejected = false
    /// The PIN exchange in progress. Overlapping commands wait for it, so
    /// together they use one of the account's few PIN attempts.
    private var pinExchange: Task<(token: String, expiration: Date), Error>?

    // MARK: - Device registration

    /// The server issues the device id that every later request carries.
    public override func registerDevice() async throws -> String? {
        let (_, json, _) = try await performJSONRequest(
            url: "\(baseURL)/api/v1/spa/notifications/register",
            method: .POST,
            headers: registrationHeaders.merging([
                "ccsp-service-id": credentials.serviceId,
                "ccsp-application-id": credentials.appId,
                "User-Agent": userAgent
            ]) { _, own in own },
            body: [
                "pushRegId": Self.randomPushRegId(),
                "pushType": credentials.pushType,
                "uuid": UUID().uuidString
            ],
            requestType: .login
        )
        guard let deviceId = (json["resMsg"] as? [String: Any])?["deviceId"] as? String else {
            throw APIError(message: "Failed to get device id", apiName: apiName)
        }
        configuration = configuration.with(deviceId: deviceId)
        // Control tokens are bound to the device id that obtained them.
        resetControlToken()
        return deviceId
    }

    // MARK: - Login

    public func login() async throws -> AuthToken {
        if let refreshToken = configuration.refreshToken, !refreshToken.isEmpty {
            do {
                return try await requestToken([
                    ("grant_type", "refresh_token"),
                    ("refresh_token", refreshToken)
                ])
            } catch let error as APIError where Self.isRejection(error) {
                guard !password.isEmpty else {
                    throw APIError.invalidCredentials(
                        "Refresh token rejected — a fresh sign-in is required.", apiName: apiName
                    )
                }
                BBLogger.info(.auth, "\(apiName): refresh token rejected, signing in with the password")
            }
        }

        let code = try await fetchAuthorizationCode()
        return try await requestToken([
            ("grant_type", "authorization_code"),
            ("redirect_uri", redirectURI),
            ("code", code)
        ])
    }

    /// A URLSession of its own for one sign-in, so cookies from another
    /// account, or an earlier attempt, can't leak in.
    func makeSignInSession() -> URLSession {
        let sessionConfiguration = URLSessionConfiguration.ephemeral
        sessionConfiguration.protocolClasses = urlSession.configuration.protocolClasses
        return URLSession(configuration: sessionConfiguration)
    }

    /// Opens the authorize page for its session cookie, then signs in with
    /// it.
    private func fetchAuthorizationCode() async throws -> String {
        let session = makeSignInSession()
        defer { session.finishTasksAndInvalidate() }

        var fields = [
            ("response_type", "code"),
            ("state", "test"),
            ("client_id", credentials.serviceId),
            ("redirect_uri", redirectURI)
        ]
        if let signInLanguage { fields.append(("lang", signInLanguage)) }
        let authorize = try makeRequest("/api/v1/user/oauth2/authorize?\(Self.formEncode(fields))")
        _ = try await performLoggedRequest(authorize, requestType: .login, session: session)

        if let signInLanguage {
            var language = try makeRequest("/api/v1/user/language", method: .POST)
            language.setValue("application/json", forHTTPHeaderField: "Content-Type")
            language.httpBody = try JSONSerialization.data(withJSONObject: ["lang": signInLanguage])
            _ = try await performLoggedRequest(language, requestType: .login, session: session)
        }

        var signIn = try makeRequest("/api/v1/user/signin", method: .POST)
        for (name, value) in signInHeaders {
            signIn.setValue(value, forHTTPHeaderField: name)
        }
        signIn.httpBody = try JSONSerialization.data(withJSONObject: signInBody)

        do {
            let (data, response) = try await performLoggedRequest(
                signIn, requestType: .login, session: session, validateStatus: false
            )
            return try parseAuthorizationCode(data, response)
        } catch let error as APIError where Self.isRejection(error) {
            throw APIError.invalidCredentials(apiName: apiName)
        }
    }

    private func requestToken(_ fields: [(String, String)]) async throws -> AuthToken {
        let basic = Data("\(credentials.serviceId):\(credentials.serviceSecret)".utf8).base64EncodedString()
        var request = try makeRequest("/api/v1/user/oauth2/token", method: .POST)
        request.setValue("Basic \(basic)", forHTTPHeaderField: "Authorization")
        for (name, value) in stampHeaders {
            request.setValue(value, forHTTPHeaderField: name)
        }
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        request.httpBody = Data(Self.formEncode(fields + tokenFields).utf8)

        let (data, _) = try await performLoggedRequest(request, requestType: .login)
        let token = try parseAuthToken(data)
        // A control token belongs to the session that requested it.
        resetControlToken()
        configuration = configuration.with(refreshToken: token.refreshToken)
        return token
    }

    func makeRequest(_ path: String, method: HTTPMethod = .GET) throws -> URLRequest {
        guard let url = URL(string: baseURL + path) else {
            throw APIError(message: "Invalid URL: \(path)", apiName: apiName)
        }
        var request = URLRequest(url: url)
        request.httpMethod = method.rawValue
        request.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        return request
    }

    /// Whether the server refused what we sent, as opposed to being
    /// unreachable, overloaded or rate limiting.
    static func isRejection(_ error: APIError) -> Bool {
        switch error.errorType {
        case .invalidCredentials, .invalidVehicleSession: true
        case .general: [400, 403].contains(error.code)
        default: false
        }
    }

    // MARK: - Login responses

    func parseAuthorizationCode(_ data: Data, _ response: HTTPURLResponse) throws -> String {
        let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        if let redirect = json?["redirectUrl"] as? String,
           let code = URLComponents(string: redirect)?.queryItems?.first(where: { $0.name == "code" })?.value,
           !code.isEmpty {
            return code
        }
        // `{"step": 5, "upgrade": false}` instead of a redirect means the
        // account has something to finish first (hyundai_kia_connect_api#1271).
        // The password was accepted, so don't report it as wrong. Brazil can
        // send it with a 400 (hyundai_kia_connect_api#1259), so this comes
        // before the status check.
        if let step: Int = extractNumber(from: json?["step"]) {
            throw APIError.logError(signInStepMessage(step), apiName: apiName)
        }
        try validateHTTPResponse(response, data: data, responseBody: String(data: data, encoding: .utf8))
        throw APIError.invalidCredentials(apiName: apiName)
    }

    /// What each `step` asks for, from the `toStep` routing in the sign-in
    /// page's own script (`/web/v1/user`): 0 and 4 open the agreements,
    /// 5 `/newpassword`, 9 `/account-block`.
    func signInStepMessage(_ step: Int) -> String {
        let action = switch step {
        case 0, 4: "\(brand.displayName) needs you to accept its updated terms."
        case 5: "\(brand.displayName) needs you to change your password."
        case 9: "\(brand.displayName) has blocked this account."
        default: "\(brand.displayName) needs an extra sign-in step (step \(step))."
        }
        return "\(action) Sort this out in the official app, then sign in here again."
    }

    func parseAuthToken(_ data: Data) throws -> AuthToken {
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let accessToken = json["access_token"] as? String else {
            throw APIError.invalidCredentials("Sign-in returned no access token", apiName: apiName)
        }
        let lifetime: Double = extractNumber(from: json["expires_in"]) ?? 3600
        return AuthToken(
            accessToken: accessToken,
            refreshToken: json["refresh_token"] as? String ?? configuration.refreshToken ?? "",
            expiresAt: Date().addingTimeInterval(lifetime)
        )
    }

    // MARK: - Vehicle requests

    /// `vehicle` is nil for account-level requests.
    func authorizedHeaders(authToken: AuthToken, vehicle: Vehicle? = nil) -> [String: String] {
        [
            "Authorization": "Bearer \(authToken.accessToken)",
            "ccsp-service-id": credentials.serviceId,
            "ccsp-application-id": credentials.appId,
            "ccsp-device-id": configuration.deviceId ?? "",
            "User-Agent": userAgent
        ]
    }

    func fetchVehicleList(authToken: AuthToken) async throws -> Data {
        try await performJSONRequest(
            url: "\(baseURL)/api/v1/spa/vehicles",
            headers: authorizedHeaders(authToken: authToken),
            requestType: .fetchVehicles
        ).0
    }

    func fetch(_ path: String, for vehicle: Vehicle, authToken: AuthToken) async throws -> Data {
        try await performJSONRequest(
            url: "\(baseURL)/api/v1/spa/vehicles/\(vehicle.regId)/\(path)",
            headers: authorizedHeaders(authToken: authToken, vehicle: vehicle),
            requestType: .fetchVehicleStatus,
            vin: vehicle.vin
        ).0
    }

    func resMsg(in data: Data) throws -> [String: Any] {
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let resMsg = json["resMsg"] as? [String: Any] else {
            throw APIError.logError("Unexpected response from the server", apiName: apiName)
        }
        return resMsg
    }

    // MARK: - Command requests

    struct CommandRequest {
        let version: String
        let path: String
        let body: [String: Any]
        /// Sent with the PIN-derived control token instead of the access token.
        let needsControlToken: Bool
        /// Headers this one command adds.
        var headers: [String: String] = [:]
    }

    func send(_ request: CommandRequest, to vehicle: Vehicle, authToken: AuthToken) async throws {
        var headers = request.needsControlToken
            ? try await controlHeaders(authToken: authToken, vehicle: vehicle)
            : authorizedHeaders(authToken: authToken, vehicle: vehicle)
        headers.merge(request.headers) { _, added in added }
        do {
            _ = try await performJSONRequest(
                url: "\(baseURL)/api/\(request.version)/spa/vehicles/\(vehicle.regId)/\(request.path)",
                method: .POST,
                headers: headers,
                body: request.body,
                requestType: .sendCommand,
                vin: vehicle.vin
            )
        } catch let error as APIError where error.errorType == .invalidCredentials {
            controlToken = ""
            throw error
        }
    }

    /// Headers for a request the server takes only with the PIN-derived
    /// control token in place of the access token.
    func controlHeaders(authToken: AuthToken, vehicle: Vehicle) async throws -> [String: String] {
        var headers = authorizedHeaders(authToken: authToken, vehicle: vehicle)
        let token = try await validControlToken(authToken: authToken, vehicle: vehicle)
        headers["Authorization"] = "Bearer \(token)"
        headers["AuthorizationCCSP"] = "Bearer \(token)"
        return headers
    }

    /// Forgets the control token, and any exchange still running for the old
    /// device id or session, so later commands start their own. A region with
    /// its own sign-in or device registration calls this where the shared
    /// ones do.
    func resetControlToken() {
        controlToken = ""
        pinExchange = nil
    }

    /// Exchanges the PIN for a short-lived control token, reusing the
    /// current one until shortly before it expires.
    private func validControlToken(authToken: AuthToken, vehicle: Vehicle) async throws -> String {
        if !controlToken.isEmpty, Date() < controlTokenExpiration.addingTimeInterval(-30) {
            return controlToken
        }
        if let pinExchange { return try await pinExchange.value.token }
        // Read now, not in the task: the command's headers already carry this
        // device id, and it can change before the task starts.
        let deviceId = configuration.deviceId ?? ""
        let headers = pinHeaders(authToken: authToken, vehicle: vehicle)
        let exchange = Task { try await exchangePin(deviceId: deviceId, headers: headers) }
        pinExchange = exchange
        defer { if pinExchange == exchange { pinExchange = nil } }
        let (token, expiration) = try await exchange.value
        // A token from before a reset serves only the commands that waited for it.
        if pinExchange == exchange { (controlToken, controlTokenExpiration) = (token, expiration) }
        return token
    }

    private func exchangePin(
        deviceId: String, headers: [String: String]
    ) async throws -> (token: String, expiration: Date) {
        let pinError = "\(brand.displayName) rejected the PIN. Check it in your account settings."
        guard !pin.isEmpty, !pinRejected else {
            throw APIError.invalidPin(pinError, apiName: apiName)
        }

        let json: [String: Any]
        do {
            json = try await performJSONRequest(
                url: "\(baseURL)\(pinPath)",
                method: .PUT,
                headers: headers,
                body: ["deviceId": deviceId, "pin": pin],
                requestType: .sendCommand
            ).1
        } catch let error as APIError where error.errorType == .general && [400, 403].contains(error.code)
            && [nil, "4003"].contains(error.userInfo?["resCode"]) {
            // 4003 refuses the PIN. Europe's server sends it as an `errCode`
            // (kia_uvo#1337), which never reaches `userInfo`. Any other
            // `resCode` is some other fault, not the PIN's.
            pinRejected = true
            throw APIError.invalidPin(pinError, apiName: apiName)
        }
        guard let token = json["controlToken"] as? String, !token.isEmpty,
              let lifetime: Double = extractNumber(from: json["expiresTime"]) else {
            pinRejected = true
            throw APIError.invalidPin(pinError, apiName: apiName)
        }
        return (token, Date().addingTimeInterval(lifetime))
    }
}
