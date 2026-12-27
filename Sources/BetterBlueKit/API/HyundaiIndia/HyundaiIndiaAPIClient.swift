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
//  email/password signin (`CCSPPasswordClient`) and has its own climate endpoints and status
//  shape. Both brands run the same backend behind different hosts and app
//  credentials. Only the older, non-CCS2 protocol is implemented: there is no
//  verified reference for a CCS2 car in India.
//

import Foundation

// MARK: - India API Client

/// Serves Hyundai India and Kia India, switching on `configuration.brand`.
@BetterBlueActor
public final class HyundaiIndiaAPIClient: CCSPPasswordClient, APIClientProtocol {

    nonisolated public override var apiName: String { brand == .kia ? "KiaIndia" : "HyundaiIndia" }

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
            try await send(try commandRequest(for: command), to: vehicle, authToken: authToken)
        }
    }
}
