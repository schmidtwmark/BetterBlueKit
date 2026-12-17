//
//  HyundaiIndiaAPIClient.swift
//  BetterBlueKit
//
//  Hyundai India (Bluelink India) and Kia India (Kia Connect India) API Client
//  Based on KiaUvoApiIN in https://github.com/Hyundai-Kia-Connect/hyundai_kia_connect_api
//  and https://github.com/SwapShaOnline/hkconnect, which verified these
//  endpoints against a 2024 Creta.
//
//  India runs the same CCSP platform as Europe, but kept the plain
//  email/password signin and has its own climate endpoints and status
//  shape. Both brands run the same backend behind different hosts and app
//  credentials. Only the older, non-CCS2 protocol is implemented: there is no
//  verified reference for a CCS2 car in India.
//

import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

// MARK: - Brand spec

/// The app credentials that differ between the two India brands.
struct IndiaBrandSpec {
    /// `ccsp-service-id` header, also the OAuth client id.
    let serviceId: String
    let serviceSecret: String
    /// `ccsp-application-id` header and stamp message prefix.
    let appId: String
    /// Base64 XOR pad for the `Stamp` header.
    let stampKey: String
    /// `pushType` sent during device registration.
    let pushType: String

    static let hyundai = IndiaBrandSpec(
        serviceId: "e5b3f6d0-7f83-43c9-aff3-a254db7af368",
        serviceSecret: "5JFOCr6C24OfOzlDqZp7EwqrkL0Ww04UaxcDiE6Ud3qI5SE4",
        appId: "5a27df80-4ca1-4154-8c09-6f4029d91cf7",
        stampKey: "RFtoRq/vDXJmRndoZaZQyfOot7OrIqGVFj96iY2WL3yyH5Z/pUvlUhqmCxD2t+D65SQ=",
        pushType: "GCM"
    )

    static let kia = IndiaBrandSpec(
        serviceId: "d0fe4855-7527-4be0-ab6e-a481216c705d",
        serviceSecret: "SHoTtXpyfbYmP3XjNA6BrtlDglypPWj920PtKBJPfleHEYpU",
        appId: "00000000-69cd-4660-b75d-277ae15379dd",
        stampKey: "pdfn/jCrrEcxH6Jnak/1O/DaD+HjVh0P6z/BHWNoUKQtT0aLcYwer8BxQOoiHXSyMtBV",
        pushType: "APNS"
    )
}

// MARK: - India API Client

/// Serves Hyundai India and Kia India, switching on `configuration.brand`.
@MainActor
public final class HyundaiIndiaAPIClient: APIClientBase, APIClientProtocol {

    // MARK: - Constants

    static let userAgent = "okhttp/3.12.0"

    var spec: IndiaBrandSpec { brand == .kia ? .kia : .hyundai }
    var baseURL: String { region.apiBaseURL(for: brand) }
    private var redirectURI: String { "\(baseURL)/api/v1/user/oauth2/redirect" }

    public override var apiName: String { brand == .kia ? "KiaIndia" : "HyundaiIndia" }

    private var controlToken = ""
    private var controlTokenExpiration = Date.distantPast
    /// Set once the server refuses the PIN, so a wrong PIN is never sent
    /// repeatedly and can't lock the account. The app builds a new client
    /// when the user edits their PIN.
    private var pinRejected = false

    // MARK: - Device registration

    /// The server issues the device id that every later request carries.
    public override func registerDevice() async throws -> String? {
        let (_, json, _) = try await performJSONRequest(
            url: "\(baseURL)/api/v1/spa/notifications/register",
            method: .POST,
            headers: [
                "ccsp-service-id": spec.serviceId,
                "ccsp-application-id": spec.appId,
                "Stamp": Self.ccspStamp(appId: spec.appId, key: spec.stampKey),
                "User-Agent": Self.userAgent
            ],
            body: [
                "pushRegId": Self.randomPushRegId(),
                "pushType": spec.pushType,
                "uuid": UUID().uuidString
            ],
            requestType: .login
        )
        guard let deviceId = (json["resMsg"] as? [String: Any])?["deviceId"] as? String else {
            throw APIError(message: "Failed to get device id", apiName: apiName)
        }
        configuration = configuration.with(deviceId: deviceId)
        // Control tokens are bound to the device id that obtained them.
        controlToken = ""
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

    /// Opens the authorize page for its session cookie, then signs in with
    /// it. Uses its own URLSession so cookies from another account, or an
    /// earlier attempt, can't leak in.
    private func fetchAuthorizationCode() async throws -> String {
        let sessionConfiguration = URLSessionConfiguration.ephemeral
        sessionConfiguration.protocolClasses = urlSession.configuration.protocolClasses
        let session = URLSession(configuration: sessionConfiguration)
        defer { session.finishTasksAndInvalidate() }

        let query = Self.formEncode([
            ("response_type", "code"),
            ("state", "test"),
            ("client_id", spec.serviceId),
            ("redirect_uri", redirectURI)
        ])
        let authorize = try makeRequest("/api/v1/user/oauth2/authorize?\(query)")
        _ = try await performLoggedRequest(authorize, requestType: .login, session: session)

        var signIn = try makeRequest("/api/v1/user/signin", method: .POST)
        signIn.setValue("application/json", forHTTPHeaderField: "Content-Type")
        signIn.httpBody = try JSONSerialization.data(withJSONObject: ["email": username, "password": password])

        do {
            let (data, _) = try await performLoggedRequest(signIn, requestType: .login, session: session)
            return try parseAuthorizationCode(data)
        } catch let error as APIError where Self.isRejection(error) {
            throw APIError.invalidCredentials(apiName: apiName)
        }
    }

    private func requestToken(_ fields: [(String, String)]) async throws -> AuthToken {
        let credentials = Data("\(spec.serviceId):\(spec.serviceSecret)".utf8).base64EncodedString()
        var request = try makeRequest("/api/v1/user/oauth2/token", method: .POST)
        request.setValue("Basic \(credentials)", forHTTPHeaderField: "Authorization")
        request.setValue(Self.ccspStamp(appId: spec.appId, key: spec.stampKey), forHTTPHeaderField: "Stamp")
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        request.httpBody = Data(Self.formEncode(fields).utf8)

        let (data, _) = try await performLoggedRequest(request, requestType: .login)
        let token = try parseAuthToken(data)
        // A control token belongs to the session that requested it.
        controlToken = ""
        configuration = configuration.with(refreshToken: token.refreshToken)
        return token
    }

    private func makeRequest(_ path: String, method: HTTPMethod = .GET) throws -> URLRequest {
        guard let url = URL(string: baseURL + path) else {
            throw APIError(message: "Invalid URL: \(path)", apiName: apiName)
        }
        var request = URLRequest(url: url)
        request.httpMethod = method.rawValue
        request.setValue(Self.userAgent, forHTTPHeaderField: "User-Agent")
        return request
    }

    /// Whether the server refused what we sent, as opposed to being
    /// unreachable, overloaded or rate limiting.
    private static func isRejection(_ error: APIError) -> Bool {
        switch error.errorType {
        case .invalidCredentials, .invalidVehicleSession: true
        case .general: [400, 403].contains(error.code)
        default: false
        }
    }

    // MARK: - Vehicles and status

    func authorizedHeaders(authToken: AuthToken) -> [String: String] {
        [
            "Authorization": "Bearer \(authToken.accessToken)",
            "ccsp-service-id": spec.serviceId,
            "ccsp-application-id": spec.appId,
            "ccsp-device-id": configuration.deviceId ?? "",
            "User-Agent": Self.userAgent
        ]
    }

    public func fetchVehicles(authToken: AuthToken) async throws -> [Vehicle] {
        try await withDeviceIdRecovery {
            let (data, _, _) = try await performJSONRequest(
                url: "\(baseURL)/api/v1/spa/vehicles",
                headers: authorizedHeaders(authToken: authToken),
                requestType: .fetchVehicles
            )
            return try parseVehiclesResponse(data)
        }
    }

    public func fetchVehicleStatus(
        for vehicle: Vehicle,
        authToken: AuthToken,
        cached: Bool
    ) async throws -> VehicleStatus {
        try ensureLegacyProtocol(vehicle)
        return try await withDeviceIdRecovery {
            // `/status` wakes the car and answers with its live state;
            // `/status/latest` is the server's last snapshot. Both have the
            // same shape.
            let status = try await fetch(cached ? "status/latest" : "status", for: vehicle, authToken: authToken)
            // Neither of these is worth failing a refresh over: the server
            // answers "no data" for a car it has no parking fix for.
            let location = try? await fetch("location/park", for: vehicle, authToken: authToken)
            let maintenance = try? await fetch("setting/alert/maintenance", for: vehicle, authToken: authToken)
            try Task.checkCancellation()
            return try parseVehicleStatusResponse(
                status, location: location, maintenance: maintenance, for: vehicle
            )
        }
    }

    private func fetch(_ path: String, for vehicle: Vehicle, authToken: AuthToken) async throws -> Data {
        try await performJSONRequest(
            url: "\(baseURL)/api/v1/spa/vehicles/\(vehicle.regId)/\(path)",
            headers: authorizedHeaders(authToken: authToken),
            requestType: .fetchVehicleStatus,
            vin: vehicle.vin
        ).0
    }

    func ensureLegacyProtocol(_ vehicle: Vehicle) throws {
        if vehicle.marketOptions?.ccs2Supported == true {
            throw APIError.featureNotSupported(
                "This car uses the newer CCS2 protocol, which isn't supported in India yet.",
                apiName: apiName
            )
        }
    }

    // MARK: - Commands

    public func sendCommand(for vehicle: Vehicle, command: VehicleCommand, authToken: AuthToken) async throws {
        try ensureLegacyProtocol(vehicle)
        try await withDeviceIdRecovery {
            let request = try commandRequest(for: command)
            var headers = authorizedHeaders(authToken: authToken)
            if request.needsControlToken {
                let token = try await validControlToken(authToken: authToken)
                headers["Authorization"] = "Bearer \(token)"
                headers["AuthorizationCCSP"] = "Bearer \(token)"
            }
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
    }

    /// Exchanges the PIN for a short-lived control token, reusing the
    /// current one until shortly before it expires.
    private func validControlToken(authToken: AuthToken) async throws -> String {
        if !controlToken.isEmpty, Date() < controlTokenExpiration.addingTimeInterval(-30) {
            return controlToken
        }
        let pinError = "Bluelink rejected the PIN. Check it in your account settings."
        guard !pin.isEmpty, !pinRejected else {
            throw APIError.invalidPin(pinError, apiName: apiName)
        }

        let json: [String: Any]
        do {
            json = try await performJSONRequest(
                url: "\(baseURL)/api/v1/user/pin?token=",
                method: .PUT,
                headers: authorizedHeaders(authToken: authToken),
                body: ["deviceId": configuration.deviceId ?? "", "pin": pin],
                requestType: .sendCommand
            ).1
        } catch let error as APIError where error.errorType == .general && [400, 403].contains(error.code) {
            pinRejected = true
            throw APIError.invalidPin(pinError, apiName: apiName)
        }
        guard let token = json["controlToken"] as? String, !token.isEmpty,
              let lifetime: Double = extractNumber(from: json["expiresTime"]) else {
            pinRejected = true
            throw APIError.invalidPin(pinError, apiName: apiName)
        }
        controlToken = token
        controlTokenExpiration = Date().addingTimeInterval(lifetime)
        return token
    }
}
