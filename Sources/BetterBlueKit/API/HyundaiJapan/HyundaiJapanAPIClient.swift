//
//  HyundaiJapanAPIClient.swift
//  BetterBlueKit
//
//  Hyundai Japan (Bluelink) API Client, based on the MIT-licensed `hyundai_jp`
//  and `hyundai_bluelink_jp` Home Assistant integrations.
//
//  Japan is a sibling of Australia: it signs in through `CCSPPasswordClient`,
//  its CCS2 cars send Europe's status payload and its cars are right-hand
//  drive. It differs in that the sign-in needs a session language, the
//  vehicle's VIN and capabilities come from a per-car profile, every remote
//  command goes to the CCS2 endpoints whatever the car's protocol, and the
//  temperature scale depends on the profile. Kia and Genesis run no connected
//  service in Japan.
//

import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

// MARK: - Japan API Client

/// Serves Hyundai Japan.
@BetterBlueActor
public final class HyundaiJapanAPIClient: CCSPPasswordClient, APIClientProtocol {

    nonisolated public override var apiName: String { "HyundaiJapan" }

    /// How long a car gets to report after being woken, in nanoseconds. The
    /// same wait as Australia's CCS2 cars.
    var ccs2ForceRefreshDelay: UInt64 = 25 * 1_000_000_000

    /// Profiles by vehicle id. The app can hand a stored `Vehicle` to a new
    /// client, so a miss fetches the profile again.
    var profiles: [String: HyundaiJapanProfile] = [:]

    // MARK: - Sign-in

    override var signInLanguage: String? { "ja" }

    override var signInBody: [String: Any] {
        ["email": username, "password": password, "mobileNum": ""]
    }

    /// Names a locked or unmigrated account, which would otherwise read as a
    /// wrong password and invite the retries that keep it locked.
    override func parseAuthorizationCode(_ data: Data, _ response: HTTPURLResponse) throws -> String {
        let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
        let code: Int? = extractNumber(from: json?["errCode"] ?? json?["resCode"])
        switch code {
        case 4006:
            throw APIError.logError(
                "Hyundai has locked this account. Unlock it in the official app before signing in again.",
                apiName: apiName
            )
        case 4016:
            throw APIError.logError(
                "This account has to be migrated. Sort this out in the official app, then sign in here again.",
                apiName: apiName
            )
        default:
            return try super.parseAuthorizationCode(data, response)
        }
    }

    // MARK: - Headers and PIN

    override func authorizedHeaders(authToken: AuthToken, vehicle: Vehicle? = nil) -> [String: String] {
        var headers = super.authorizedHeaders(authToken: authToken, vehicle: vehicle)
        headers["Stamp"] = Self.ccspStamp(appId: credentials.appId, key: credentials.stampKey)
        headers["offset"] = "9"
        // The number as the profile has it, which `marketOptions` cuts down
        // to a flag. Only the profile request itself goes out without one.
        if let vehicle, let number = profiles[vehicle.regId]?.protocolNumber {
            headers["ccuCCS2ProtocolSupport"] = String(number)
        }
        return headers
    }

    override var pinPath: String { "/api/v1/user/pin" }

    override func pinHeaders(authToken: AuthToken, vehicle: Vehicle) -> [String: String] {
        authorizedHeaders(authToken: authToken, vehicle: vehicle)
    }

    /// The PIN last refused for each account. Refreshes send the PIN too, and
    /// the app runs them unasked while a car charges, as often as every two
    /// minutes and each with a new client, so they must not keep trying a
    /// wrong one. A new client's commands still try it, and one that passes
    /// clears the entry.
    // shortcut: memory only, so each new process sends a wrong PIN once more,
    // upgrade when the app ends its background refreshes on `.invalidPin`
    private static var refusedPins: [UUID: String] = [:]

    /// Japan's app replaces only `Authorization` with the control token.
    override func controlHeaders(authToken: AuthToken, vehicle: Vehicle) async throws -> [String: String] {
        do {
            var headers = try await super.controlHeaders(authToken: authToken, vehicle: vehicle)
            Self.refusedPins[accountId] = nil
            headers["AuthorizationCCSP"] = nil
            return headers
        } catch let error as APIError where error.errorType == .invalidPin {
            Self.refusedPins[accountId] = pin
            throw error
        }
    }

    // MARK: - Vehicles

    public func fetchVehicles(authToken: AuthToken) async throws -> [Vehicle] {
        try await withDeviceIdRecovery {
            let list = try resMsg(in: try await fetchVehicleList(authToken: authToken))
            guard let entries = list["vehicles"] as? [[String: Any]] else {
                throw APIError.logError("Invalid vehicles response", apiName: apiName)
            }
            var merged: [[String: Any]] = []
            for var entry in entries {
                guard let vehicleId = entry["vehicleId"] as? String else { continue }
                let basic = try await fetchProfile(vehicleId: vehicleId, authToken: authToken)
                entry["vin"] = basic["vin"]
                entry["ccuCCS2ProtocolSupport"] = basic["ccuCCS2ProtocolSupport"]
                // The shared parser takes the model from `nickname`.
                if let model = basic["modelName"] as? String, !model.isEmpty { entry["nickname"] = model }
                merged.append(entry)
            }
            let data = try JSONSerialization.data(withJSONObject: ["resMsg": ["vehicles": merged]])
            return try parseVehiclesResponse(data)
        }
    }

    /// Fetches and caches a car's profile, returning its `basic` section.
    /// `vin` is only for the log; a car from the vehicle list has none yet.
    @discardableResult
    private func fetchProfile(
        vehicleId: String, vin: String? = nil, authToken: AuthToken
    ) async throws -> [String: Any] {
        let data = try await performJSONRequest(
            url: "\(baseURL)/api/v1/spa/vehicles/\(vehicleId)/profile",
            headers: authorizedHeaders(authToken: authToken),
            requestType: .fetchVehicles,
            vin: vin
        ).0
        let (profile, basic) = try parseProfile(data)
        profiles[vehicleId] = profile
        return basic
    }

    /// Every request for a car needs this first: its headers name the
    /// protocol number.
    private func profile(for vehicle: Vehicle, authToken: AuthToken) async throws -> HyundaiJapanProfile {
        if let profile = profiles[vehicle.regId] { return profile }
        try await fetchProfile(vehicleId: vehicle.regId, vin: vehicle.vin, authToken: authToken)
        return profiles[vehicle.regId] ?? HyundaiJapanProfile()
    }

    // MARK: - Status

    public func fetchVehicleStatus(
        for vehicle: Vehicle,
        authToken: AuthToken,
        cached: Bool
    ) async throws -> VehicleStatus {
        try await withDeviceIdRecovery {
            // Parsing also needs the driver's side and the temperature scale.
            _ = try await profile(for: vehicle, authToken: authToken)
            let path = vehicle.marketOptions?.ccs2Supported == true ? "ccs2/carstatus/latest" : "status/latest"
            let status = cached
                ? try await fetch(path, for: vehicle, authToken: authToken)
                : try await wakeAndFetch(path, for: vehicle, authToken: authToken)
            // Not worth failing a refresh over: the server answers "no data"
            // for a car it has no parking fix for.
            let location = try? await fetch("location/park", for: vehicle, authToken: authToken)
            try Task.checkCancellation()
            return try parseVehicleStatusResponse(status, location: location, for: vehicle)
        }
    }

    /// The server keeps answering with the last snapshot when a car doesn't
    /// report, so only one newer than before the wake counts as a refresh.
    private func wakeAndFetch(_ path: String, for vehicle: Vehicle, authToken: AuthToken) async throws -> Data {
        guard Self.refusedPins[accountId] != pin else {
            throw APIError.invalidPin("Hyundai rejected the PIN. Check it in your account settings.", apiName: apiName)
        }
        // A car the server holds nothing for yet has no snapshot to compare.
        // A dead device id or token isn't that: it has to be renewed before
        // the PIN is sent with it.
        let before: Data?
        do {
            before = try await fetch(path, for: vehicle, authToken: authToken)
        } catch let error as APIError where ![.invalidVehicleSession, .invalidCredentials].contains(error.errorType) {
            before = nil
        }
        let previous = before.flatMap { try? parseVehicleStatusResponse($0, for: vehicle).syncDate }
        // With no earlier time, allow a minute between the car's clock and ours.
        let earliest = previous ?? Date().addingTimeInterval(-60)

        try await wake(vehicle, authToken: authToken)
        // shortcut: fixed wait instead of the app's MQTT completion,
        // upgrade when BetterBlueKit has an MQTT client
        try await Task.sleep(nanoseconds: ccs2ForceRefreshDelay)

        let status = try await fetch(path, for: vehicle, authToken: authToken)
        guard let reported = try parseVehicleStatusResponse(status, for: vehicle).syncDate,
              reported > earliest else {
            throw APIError.serverError(
                "Waiting for the car timed out. Try refreshing again in a few minutes.", apiName: apiName
            )
        }
        return status
    }

    /// Asks the car to report. The app wakes every car, whatever its
    /// protocol, through this endpoint, and it takes the control token.
    private func wake(_ vehicle: Vehicle, authToken: AuthToken) async throws {
        let headers = try await controlHeaders(authToken: authToken, vehicle: vehicle)
        do {
            _ = try await performJSONRequest(
                url: "\(baseURL)/api/v2/spa/vehicles/\(vehicle.regId)/ccs2/carstatus",
                headers: headers,
                requestType: .fetchVehicleStatus,
                vin: vehicle.vin
            )
        } catch let error as APIError where error.errorType == .invalidCredentials {
            resetControlToken()
            throw error
        }
    }

    // MARK: - Commands

    public func sendCommand(for vehicle: Vehicle, command: VehicleCommand, authToken: AuthToken) async throws {
        try ensureSupported(command)
        if case let .setTargetSOC(acLevel, dcLevel) = command {
            try validateChargeLimits(acLevel: acLevel, dcLevel: dcLevel)
            try await withDeviceIdRecovery {
                _ = try await profile(for: vehicle, authToken: authToken)
                try await setChargeLimits(acLevel: acLevel, dcLevel: dcLevel, for: vehicle, authToken: authToken)
            }
            return
        }
        try await withDeviceIdRecovery {
            let profile = try await profile(for: vehicle, authToken: authToken)
            try await send(try commandRequest(for: command, profile: profile), to: vehicle, authToken: authToken)
        }
    }

    /// Stored in the cloud, so no PIN. The AC plug type differs by car, so
    /// it is read from the current targets first.
    private func setChargeLimits(
        acLevel: Int, dcLevel: Int, for vehicle: Vehicle, authToken: AuthToken
    ) async throws {
        let current = try await fetch("charge/target", for: vehicle, authToken: authToken)
        let request = CommandRequest(
            version: "v1",
            path: "charge/target",
            body: try chargeLimitBody(acLevel: acLevel, dcLevel: dcLevel, current: current),
            needsControlToken: false
        )
        try await send(request, to: vehicle, authToken: authToken)
    }
}
