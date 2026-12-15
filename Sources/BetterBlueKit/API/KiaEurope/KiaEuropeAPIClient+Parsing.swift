//
//  KiaEuropeAPIClient+Parsing.swift
//  BetterBlueKit
//
//  Shared vehicle-list and vehicle-status parsing for Kia Europe lives in
//  `EuropeCCSPClient+Parsing.swift` so Hyundai EU and Kia EU never drift apart.
//

import Foundation

extension KiaEuropeAPIClient {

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
