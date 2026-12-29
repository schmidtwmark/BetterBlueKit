//
//  HyundaiAustraliaAPIClient.swift
//  BetterBlueKit
//
//  API Client for Hyundai Australia (Bluelink), Kia Australia and Kia New
//  Zealand (Kia Connect), and Genesis Australia (Genesis Connected Services)
//  Based on KiaUvoApiAU in https://github.com/Hyundai-Kia-Connect/hyundai_kia_connect_api
//
//  New Zealand runs the same API as Australia.
//
//  Australia signs in like India (`CCSPPasswordClient`) but takes Europe's
//  commands, and its CCS2 cars send Europe's status payload. It differs in
//  three ways, all handled here: every car is right-hand drive, older cars use
//  a 17°C-based temperature scale, and petrol/diesel CCS2 cars have their own
//  remote-start endpoint.
//

import Foundation

// MARK: - Australia API Client

/// Serves Hyundai Australia, Kia Australia, Genesis Australia and Kia New
/// Zealand, switching on `configuration.region` and `configuration.brand`.
@BetterBlueActor
public final class HyundaiAustraliaAPIClient: CCSPPasswordClient, APIClientProtocol {

    nonisolated public override var apiName: String {
        switch (region, brand) {
        case (.newZealand, _): "KiaNewZealand"
        case (_, .kia): "KiaAustralia"
        case (_, .genesis): "GenesisAustralia"
        default: "HyundaiAustralia"
        }
    }

    /// How long a CCS2 car gets to report after being woken, in nanoseconds.
    /// 25s matches upstream's `_force_refresh_vehicle_state_ccs2`.
    var ccs2ForceRefreshDelay: UInt64 = 25 * 1_000_000_000

    // MARK: - Vehicles and status

    override func authorizedHeaders(authToken: AuthToken, vehicle: Vehicle? = nil) -> [String: String] {
        var headers = super.authorizedHeaders(authToken: authToken, vehicle: vehicle)
        headers["Stamp"] = Self.ccspStamp(appId: credentials.appId, key: credentials.stampKey)
        headers["Ccuccs2protocolsupport"] = vehicle?.marketOptions?.ccs2Supported == true ? "1" : "0"
        return headers
    }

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
            let status = try await fetchStatus(for: vehicle, authToken: authToken, cached: cached)
            // Not worth failing a refresh over: the server answers "no data"
            // for a car it has no parking fix for.
            let location = try? await fetch("location/park", for: vehicle, authToken: authToken)
            try Task.checkCancellation()
            return try parseVehicleStatusResponse(status, location: location, for: vehicle)
        }
    }

    private func fetchStatus(for vehicle: Vehicle, authToken: AuthToken, cached: Bool) async throws -> Data {
        guard vehicle.marketOptions?.ccs2Supported == true else {
            // `/status` wakes the car and answers with its live state.
            return try await fetch(cached ? "status/latest" : "status", for: vehicle, authToken: authToken)
        }
        if !cached {
            // On CCS2 the wake only returns an acknowledgement, so give the car
            // time to report before reading the snapshot.
            _ = try await fetch("ccs2/carstatus", for: vehicle, authToken: authToken)
            try await Task.sleep(nanoseconds: ccs2ForceRefreshDelay)
        }
        return try await fetch("ccs2/carstatus/latest", for: vehicle, authToken: authToken)
    }

    // MARK: - Commands

    public func sendCommand(for vehicle: Vehicle, command: VehicleCommand, authToken: AuthToken) async throws {
        try ensureSupported(command)
        try await withDeviceIdRecovery {
            do {
                try await send(commandRequest(for: command, vehicle: vehicle), to: vehicle, authToken: authToken)
            } catch let error as APIError where error.userInfo?["resCode"] == "4005" {
                // Petrol and diesel CCS2 cars refuse the climate endpoint
                // outright and need the engine one (hyundai_kia_connect_api#1534).
                // Hybrids use the climate endpoint, and the app can't tell them
                // from petrol cars, so the refusal decides.
                guard let engineRequest = engineRequest(for: command, vehicle: vehicle) else { throw error }
                try await send(engineRequest, to: vehicle, authToken: authToken)
            }
        }
    }
}
