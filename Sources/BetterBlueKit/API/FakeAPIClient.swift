//
//  FakeAPIClient.swift
//  BetterBlueKit
//
//  SwiftData-based Fake API Client for Testing and Development
//

import Foundation

// MARK: - Fake API Client

@BetterBlueActor
public class FakeAPIClient: APIClientProtocol {
    nonisolated private let region: Region
    nonisolated private let username: String
    nonisolated private let password: String
    nonisolated private let pin: String
    nonisolated private let accountId: UUID
    nonisolated private let vehicleProvider: FakeVehicleProvider

    nonisolated public init(
        configuration: APIClientConfiguration,
        vehicleProvider: FakeVehicleProvider,
    ) {
        region = configuration.region
        username = configuration.username
        password = configuration.password
        pin = configuration.pin
        accountId = configuration.accountId
        self.vehicleProvider = vehicleProvider

        BBLogger.info(.fakeAPI, "Initialized for user '\(configuration.username)' with custom vehicle provider")
    }

    // MARK: - APIClientProtocol Implementation

    public func login() async throws -> AuthToken {
        // Check for debug credential validation failure across all fake vehicles for this account
        if try await vehicleProvider.shouldFailCredentialValidation(accountId: accountId) {
            BBLogger.warning(.fakeAPI, "Debug: Simulating credential validation failure")
            let message = try await vehicleProvider.getCustomCredentialErrorMessage(accountId: accountId)
            throw APIError.invalidCredentials(message, apiName: "FakeAPI")
        }

        // Check for debug login failure
        if try await vehicleProvider.shouldFailLogin(accountId: accountId) {
            BBLogger.warning(.fakeAPI, "Debug: Simulating login failure")
            throw APIError.logError("Debug: Simulated login failure", code: 500, apiName: "FakeAPI")
        }

        BBLogger.info(.fakeAPI, "Login successful for user '\(username)'")
        return AuthToken(
            accessToken: "fake_access_token_\(UUID().uuidString)",
            refreshToken: "fake_refresh_token_\(UUID().uuidString)",
            expiresAt: Date().addingTimeInterval(3600)
        )
    }

    public func fetchVehicles(authToken _: AuthToken) async throws -> [Vehicle] {
        // Check for debug vehicle fetch failure
        if try await vehicleProvider.shouldFailVehicleFetch(accountId: accountId) {
            BBLogger.warning(.fakeAPI, "Debug: Simulating vehicle fetch failure")
            throw APIError.logError("Debug: Simulated vehicle fetch failure", code: 500, apiName: "FakeAPI")
        }

        BBLogger.info(.fakeAPI, "Fetching vehicles for user '\(username)'...")
        let vehicles = try await vehicleProvider.getFakeVehicles(for: username, accountId: accountId)
        let vinsList = vehicles.map(\.vin).joined(separator: ", ")
        BBLogger.info(
            .fakeAPI,
            "Fetched \(vehicles.count) fake vehicles for user '\(username)': [\(vinsList)]"
        )
        return vehicles
    }

    public func fetchVehicleStatus(
        for vehicle: Vehicle,
        authToken _: AuthToken,
        cached: Bool
    ) async throws -> VehicleStatus {
        // Check for debug status fetch failure
        if try await vehicleProvider.shouldFailStatusFetch(for: vehicle.vin, accountId: accountId) {
            BBLogger.warning(.fakeAPI, "Debug: Simulating status fetch failure")
            throw APIError.logError("Debug: Simulated status fetch failure", code: 500, apiName: "FakeAPI")
        }

        let status = try await vehicleProvider.getVehicleStatus(for: vehicle.vin, accountId: accountId)
        BBLogger.info(.fakeAPI, "Fetched vehicle status for fake vehicle '\(vehicle.vin)' (cached: \(cached))")
        return status
    }

    public func sendCommand(for vehicle: Vehicle, command: VehicleCommand, authToken _: AuthToken) async throws {
        // Check for debug PIN validation failure
        if try await vehicleProvider.shouldFailPinValidation(for: vehicle.vin, accountId: accountId) {
            BBLogger.warning(.fakeAPI, "Debug: Simulating PIN validation failure")
            let errorMessage = try await vehicleProvider.getCustomPinErrorMessage(
                for: vehicle.vin,
                accountId: accountId,
            )
            throw APIError.invalidPin(errorMessage, apiName: "FakeAPI")
        }

        // Check for debug command-specific failures
        if try await vehicleProvider.shouldFailCommand(command, for: vehicle.vin, accountId: accountId) {
            let commandName = String(describing: command).components(separatedBy: "(").first ?? "command"
            BBLogger.warning(.fakeAPI, "Debug: Simulating \(commandName) failure")
            throw APIError.logError("Debug: Simulated \(commandName) failure", code: 500, apiName: "FakeAPI")
        }

        try await vehicleProvider.executeCommand(command, for: vehicle.vin, accountId: accountId)
        BBLogger.info(.fakeAPI, "Command completed successfully for fake vehicle '\(vehicle.vin)'")
    }

    // Fake vehicles always claim surround view and charging schedules so
    // the features can be exercised in the simulator; the provider decides what imagery (if
    // any) comes back.
    nonisolated public func optionalFeaturesSupported() -> [OptionalAPIFeature] {
        [.surroundView, .surroundViewCapture, .chargingSchedule]
    }

    public func requestSurroundViewCapture(for vehicle: Vehicle, authToken _: AuthToken) async throws {
        try await vehicleProvider.requestSurroundViewCapture(for: vehicle.vin, accountId: accountId)
        BBLogger.info(.fakeAPI, "Requested surround view capture for fake vehicle '\(vehicle.vin)'")
    }

    public func fetchSurroundViewCaptures(
        for vehicle: Vehicle,
        authToken _: AuthToken
    ) async throws -> [SurroundViewCapture] {
        let captures = try await vehicleProvider.getSurroundViewCaptures(for: vehicle.vin, accountId: accountId)
        BBLogger.info(.fakeAPI, "Fetched \(captures.count) surround view capture(s) for '\(vehicle.vin)'")
        return captures
    }
}

// MARK: - Vehicle Provider Protocol

@BetterBlueActor
public protocol FakeVehicleProvider: Sendable {
    func getFakeVehicles(for username: String, accountId: UUID) async throws -> [Vehicle]
    func getVehicleStatus(for vin: String, accountId: UUID) async throws -> VehicleStatus
    func executeCommand(_ command: VehicleCommand, for vin: String, accountId: UUID) async throws

    // Debug configuration checks
    func shouldFailCredentialValidation(accountId: UUID) async throws -> Bool
    func shouldFailLogin(accountId: UUID) async throws -> Bool
    func shouldFailVehicleFetch(accountId: UUID) async throws -> Bool
    func shouldFailStatusFetch(for vin: String, accountId: UUID) async throws -> Bool
    func shouldFailPinValidation(for vin: String, accountId: UUID) async throws -> Bool
    func shouldFailCommand(_ command: VehicleCommand, for vin: String, accountId: UUID) async throws -> Bool
    func getCustomCredentialErrorMessage(accountId: UUID) async throws -> String
    func getCustomPinErrorMessage(for vin: String, accountId: UUID) async throws -> String

    // Surround view — defaulted below so existing providers keep
    // conforming without changes.
    func requestSurroundViewCapture(for vin: String, accountId: UUID) async throws
    func getSurroundViewCaptures(for vin: String, accountId: UUID) async throws -> [SurroundViewCapture]
}

public extension FakeVehicleProvider {
    func requestSurroundViewCapture(for vin: String, accountId: UUID) async throws {}

    func getSurroundViewCaptures(for vin: String, accountId: UUID) async throws -> [SurroundViewCapture] {
        []
    }
}
