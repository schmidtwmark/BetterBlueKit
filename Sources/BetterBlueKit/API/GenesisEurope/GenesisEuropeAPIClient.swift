//
//  GenesisEuropeAPIClient.swift
//  BetterBlueKit
//
//  Genesis Europe API Client (beta)
//  Constants from hyundai_kia_connect_api's EU Genesis support.
//
//  All the client flows (login ladder, device registration, status fetch,
//  command routing) are shared with Hyundai and Kia EU via
//  `EuropeCCSPClient` — this file carries only the brand constants and the
//  response parsers in the sibling extension files.
//

import Foundation

// MARK: - Genesis Europe API Client

@BetterBlueActor
public final class GenesisEuropeAPIClient: APIClientBase, APIClientProtocol, EuropeCCSPClient {

    // MARK: - Constants

    static let brandSpec = EuropeCCSPBrandSpec(
        clientId: "3020afa2-30ff-412a-aa51-d28fbe901e10",
        // Only the pre-OneApp refresh grant reads the secret. Just a hand-supplied
        // legacy token could reach it here, and it is expected to be rejected.
        clientSecret: "",
        appId: "f11f2b86-e0e7-4851-90df-5600b01d8b70",
        authCfb: "RFtoRq/vDXJmRndoZaZQyYo3/qFLtVReW8P7utRPcc0ZxOzOELm9mexvviBk/qqIp4A=",
        pushType: "GCM",
        cciConfig: .genesis
    )
    var euBrandSpec: EuropeCCSPBrandSpec { Self.brandSpec }

    var commandToken: String = ""
    var commandTokenExpiration: Date = Date()

    var baseURL: String {
        region.apiBaseURL(for: .genesis)
    }
    var authBaseURL: String { Self.brandSpec.cciConfig.idpHost }
    var apiHost: String { baseURL.replacing(/https:\/\//, with: "") }

    nonisolated public override var apiName: String { "GenesisEurope" }

    // MARK: - Overrides

    // `login`, `fetchVehicles`, `fetchVehicleStatus`, and `sendCommand`
    // come from the shared EuropeCCSPClient extension. `registerDevice`
    // must live here because it overrides the APIClientBase default.
    public override func registerDevice() async throws -> String? {
        try await euRegisterDevice()
    }
}
