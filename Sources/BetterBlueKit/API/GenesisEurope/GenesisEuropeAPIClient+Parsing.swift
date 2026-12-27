//
//  GenesisEuropeAPIClient+Parsing.swift
//  BetterBlueKit
//
//  Vehicle-list and vehicle-status parsing is shared by all the European
//  clients and lives in `EuropeCCSPClient+Parsing.swift`.
//

import Foundation

extension GenesisEuropeAPIClient {

    package func parseVehiclesResponse(_ data: Data) throws -> [Vehicle] {
        try euParseVehiclesResponse(data)
    }

    package func parseVehicleStatusResponse(
        _ data: Data,
        _ locationData: Data?,
        for vehicle: Vehicle
    ) throws -> VehicleStatus {
        try euParseVehicleStatusResponse(data, locationData, for: vehicle)
    }
}
