//
//  HyundaiBrazilAPIClient.swift
//  BetterBlueKit
//
//  Hyundai Brazil (Bluelink) API Client
//  Based on HyundaiBlueLinkApiBR in https://github.com/Hyundai-Kia-Connect/hyundai_kia_connect_api
//
//  Brazil signs in like India and Australia (`CCSPPasswordClient`) but with a
//  browser-shaped sign-in request and no `Stamp`, and its cars send Europe's
//  CCS2 status payload. Remote commands are left out: every one has failed at
//  the PIN step for a real owner (hyundai_kia_connect_api#1660), and each
//  attempt may spend one of the owner's PIN tries.
//

import Foundation

// MARK: - Brazil API Client

@BetterBlueActor
public final class HyundaiBrazilAPIClient: CCSPPasswordClient, APIClientProtocol {

    nonisolated public override var apiName: String { "HyundaiBrazil" }

    /// How long a car gets to report after being woken, in nanoseconds. 25s
    /// matches upstream's `force_refresh_vehicle_state`.
    var ccs2ForceRefreshDelay: UInt64 = 25 * 1_000_000_000

    /// The app sends these with data requests and device registration, but not
    /// with the sign-in or token requests.
    private static let appHeaders = [
        "offset": "-3",
        "ccuCCS2ProtocolSupport": "0",
        "Accept-Language": "pt-BR;q=1.0, en-US;q=0.9"
    ]

    // MARK: - Request differences

    override var userAgent: String {
        "BR_BlueLink/1.0.14 (com.hyundai.bluelink.br; build:10132; iOS 18.4.0) Alamofire/5.9.1"
    }

    override var stampHeaders: [String: String] { [:] }

    override var registrationHeaders: [String: String] { Self.appHeaders }

    override var signInHeaders: [String: String] {
        [
            "Referer": "\(baseURL)/web/v1/user/signin",
            "Origin": baseURL,
            "Content-Type": "text/plain;charset=UTF-8",
            "Accept": "*/*",
            "Accept-Language": "pt-BR,en-US;q=0.9,en;q=0.8",
            "User-Agent": "Mozilla/5.0 (iPhone; CPU iPhone OS 18_4 like Mac OS X) "
                + "AppleWebKit/605.1.15 (KHTML, like Gecko) Mobile/15E148_CCS_APP_iOS"
        ]
    }

    override var tokenFields: [(String, String)] { [("client_id", credentials.serviceId)] }

    override func authorizedHeaders(authToken: AuthToken, vehicle: Vehicle? = nil) -> [String: String] {
        var headers = super.authorizedHeaders(authToken: authToken, vehicle: vehicle)
        // The app names the service only while registering the device.
        headers["ccsp-service-id"] = nil
        return headers.merging(Self.appHeaders) { _, app in app }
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
        try await withDeviceIdRecovery {
            let status = cached
                ? try await fetchSnapshot(for: vehicle, authToken: authToken)
                : try await fetchFreshSnapshot(for: vehicle, authToken: authToken)
            // The position is part of the status, so there is no parking request.
            return try parseVehicleStatusResponse(status, for: vehicle)
        }
    }

    private func fetchSnapshot(for vehicle: Vehicle, authToken: AuthToken) async throws -> Data {
        try await fetch("ccs2/carstatus/latest", for: vehicle, authToken: authToken)
    }

    /// The wake only returns an acknowledgement, and a car that stays silent
    /// leaves the old snapshot in place. Only a `lastUpdateTime` that differs
    /// from the one read before the wake shows that the car reported.
    private func fetchFreshSnapshot(for vehicle: Vehicle, authToken: AuthToken) async throws -> Data {
        let before = try lastUpdateTime(in: await fetchSnapshot(for: vehicle, authToken: authToken))
        _ = try await fetch("ccs2/carstatus", for: vehicle, authToken: authToken)
        try await Task.sleep(nanoseconds: ccs2ForceRefreshDelay)
        let snapshot = try await fetchSnapshot(for: vehicle, authToken: authToken)
        guard let before, let after = try lastUpdateTime(in: snapshot), after != before else {
            // The app's banner looks for "timed out" to say that the car isn't
            // responding. Without it, the banner blames the connection.
            throw APIError.logError(
                "Waiting for the car timed out. Try refreshing again in a few minutes.",
                apiName: apiName
            )
        }
        return snapshot
    }

    private func lastUpdateTime(in data: Data) throws -> String? {
        let value = try resMsg(in: data)["lastUpdateTime"]
        // A JSON null arrives as `NSNull`, which would print as a time.
        if value is NSNull { return nil }
        return value.map { "\($0)" }.flatMap { $0.isEmpty ? nil : $0 }
    }

    // MARK: - Commands

    public func sendCommand(for vehicle: Vehicle, command: VehicleCommand, authToken: AuthToken) async throws {
        throw APIError.featureNotSupported(
            "Remote commands aren't available for Hyundai Brazil yet.", apiName: apiName
        )
    }
}
