//
//  HyundaiChinaAPIClient.swift
//  BetterBlueKit
//
//  Hyundai China (Bluelink) and Kia China API Client
//  Based on KiaUvoApiCN in https://github.com/Hyundai-Kia-Connect/hyundai_kia_connect_api
//
//  China runs the CCSP platform (`CCSPPasswordClient`) but signs in through a
//  separate UARS account site: there is no client secret, no `Stamp` and no
//  working refresh grant, so every `login()` is a full password sign-in. SMS,
//  WeChat and captcha sign-in aren't supported. Only the older, non-CCS2
//  protocol is implemented: the reference's CCS2 paths for China are
//  unverified. Upstream has run the Hyundai side against a real account for
//  sign-in, the vehicle list, status, location and lock/unlock. Its notes
//  disagree about the forced refresh. Nothing else was run, and no Kia.
//

import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

// MARK: - China API Client

/// Serves Hyundai China and Kia China, switching on `configuration.brand`.
@BetterBlueActor
public final class HyundaiChinaAPIClient: CCSPPasswordClient, APIClientProtocol {

    nonisolated public override var apiName: String { brand == .kia ? "KiaChina" : "HyundaiChina" }

    override var userAgent: String { "BlueLink/109 CFNetwork/3896.100.1.2.1 Darwin/27.0.0" }

    override var signInBody: [String: Any] { ["email": username, "password": password, "mobileNum": ""] }

    /// No `token` query, unlike India and Australia.
    override var pinPath: String { "/api/v1/user/pin" }

    /// Host of the UARS account site, which runs the sign-in.
    var uarsHost: String { brand == .kia ? "uars-k.hmgmobility.com.cn" : "uars-h.hmgmobility.com.cn" }

    // MARK: - Login and device registration

    public override func login() async throws -> AuthToken {
        // One session, so the cookies carry from step to step.
        let session = makeSignInSession()
        defer { session.finishTasksAndInvalidate() }

        try await openSignInSession(session)
        let callback = try await fetchCallbackURL(session)
        let token = try parseCallbackToken(try await fetchCallbackPage(callback, session: session))
        // A control token belongs to the session that requested it.
        resetControlToken()
        return token
    }

    public override func registerDevice() async throws -> String? {
        let (_, json, _) = try await performJSONRequest(
            url: "\(baseURL)/api/v1/spa/notifications/register",
            method: .POST,
            headers: [
                "ccsp-service-id": credentials.serviceId,
                "ccsp-application-id": credentials.appId,
                "Content-Type": "application/json;charset=UTF-8",
                "User-Agent": userAgent
            ],
            body: [
                // Mandatory in China: without it the server answers 4002.
                "providerDeviceId": UUID().uuidString.lowercased(),
                "pushRegId": UUID().uuidString.replacingOccurrences(of: "-", with: "").lowercased(),
                "pushType": credentials.pushType,
                "uuid": UUID().uuidString.lowercased()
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

    /// The UARS pages and the redirect to them carry tokens and the user's
    /// profile under names the key-based redactor can't all know.
    override func scrubbedForLog(_ content: LoggedContent, from url: URL?) -> LoggedContent {
        var content = content
        if url?.host?.lowercased() == uarsHost {
            content.url = String(content.url.prefix { $0 != "?" && $0 != "#" })
            content.responseBody = content.responseBody.map { _ in "[omitted: sign-in page]" }
        } else if url?.path == "/api/v1/user/signin" {
            content.responseBody = content.responseBody?.replacingOccurrences(
                of: #"("redirectUrl"\s*:\s*"[^"?#]*)[?#](?:[^"\\]|\\.)*""#,
                with: "$1?[REDACTED]\"", options: .regularExpression
            )
            // The login may be a phone number, which the email rules skip.
            content.requestBody = content.requestBody?.replacingOccurrences(
                of: #""email"\s*:\s*"[^"@*]*""#, with: "\"email\":\"[REDACTED]\"", options: .regularExpression
            )
        }
        return content
    }

    // MARK: - Vehicles and status

    public func fetchVehicles(authToken: AuthToken) async throws -> [Vehicle] {
        try await withDeviceIdRecovery {
            try parseVehiclesResponse(try await fetchVehicleList(authToken: authToken))
        }
    }

    public func fetchVehicleStatus(
        for vehicle: Vehicle,
        authToken: AuthToken,
        cached: Bool
    ) async throws -> VehicleStatus {
        try ensureLegacyProtocol(vehicle)
        do {
            return try await withDeviceIdRecovery {
                if !cached {
                    // Wakes the car. A failure throws, so an old snapshot is never
                    // passed off as fresh.
                    // shortcut: the wake's own answer is ignored because its shape
                    // is unknown; parse it once a real China response is captured.
                    try await wake(vehicle, authToken: authToken)
                }
                // shortcut: the position is the snapshot's, not the live
                // `/location` one, which takes over 30s; call that if testers find
                // the snapshot's position stale.
                let status = try await fetch("status/latest", for: vehicle, authToken: authToken)
                try Task.checkCancellation()
                return try parseVehicleStatusResponse(status, for: vehicle)
            }
        } catch let error as APIError where error.userInfo?["resCode"] == "5031" {
            // Either a passing fault or a CCS2 car the vehicle list didn't mark:
            // one in Europe always answers this (hyundai_kia_connect_api#1546).
            throw APIError.serverError(
                "The server can't give this car's status right now. Please try again later. If it never works, "
                    + "the car may use the newer CCS2 protocol, which isn't supported in China yet.",
                apiName: apiName
            )
        }
    }

    private func wake(_ vehicle: Vehicle, authToken: AuthToken) async throws {
        var request = try makeRequest("/api/v1/spa/vehicles/\(vehicle.regId)/status")
        for (field, value) in authorizedHeaders(authToken: authToken, vehicle: vehicle) {
            request.setValue(value, forHTTPHeaderField: field)
        }
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        // A sleeping car can take over a minute to answer; the reference waits
        // this long, past URLSession's default.
        request.timeoutInterval = 90
        _ = try await performLoggedRequest(request, requestType: .fetchVehicleStatus, vin: vehicle.vin)
    }

    /// Works only if the vehicle list marks the car as CCS2, and China's may
    /// not: the one real list in the reference has no `ccuCCS2ProtocolSupport`.
    /// `fetchVehicleStatus` hints at it for a car that gets past this.
    func ensureLegacyProtocol(_ vehicle: Vehicle) throws {
        if vehicle.marketOptions?.ccs2Supported == true {
            throw APIError.featureNotSupported(
                "This car uses the newer CCS2 protocol, which isn't supported in China yet.",
                apiName: apiName
            )
        }
    }

    // MARK: - Commands

    public func sendCommand(for vehicle: Vehicle, command: VehicleCommand, authToken: AuthToken) async throws {
        try ensureLegacyProtocol(vehicle)
        try await withDeviceIdRecovery {
            try await send(try commandRequest(for: command), to: vehicle, authToken: authToken)
        }
    }
}
