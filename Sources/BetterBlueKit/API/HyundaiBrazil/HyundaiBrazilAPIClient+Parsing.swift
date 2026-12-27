//
//  HyundaiBrazilAPIClient+Parsing.swift
//  BetterBlueKit
//
//  Response parsing for Hyundai Brazil, on top of the shared European parsers.
//

import Foundation

extension HyundaiBrazilAPIClient {

    package func parseVehiclesResponse(_ data: Data) throws -> [Vehicle] {
        try euParseVehiclesResponse(data)
    }

    package func parseVehicleStatusResponse(_ data: Data, for vehicle: Vehicle) throws -> VehicleStatus {
        let message = try resMsg(in: data)
        // An empty answer must not be shown as a closed, switched-off car.
        guard let state = getChildFromJson(from: message, key: "state.Vehicle"), !state.isEmpty else {
            throw APIError.logError("Invalid status response: missing vehicle state", apiName: apiName)
        }
        // Brazilian cars report `ccuCCS2ProtocolSupport: 0`, yet their status
        // is CCS2-shaped. This flag is what picks the CCS2 parser.
        var vehicle = vehicle
        vehicle.marketOptions = .hyundaiEurope(ccs2Supported: true)
        var status = try euParseVehicleStatusResponse(data, nil, for: vehicle)

        // `Date` is always UTC (hyundai_kia_connect_api `_update_vehicle_properties_ccs2`).
        // Brazil's `lastUpdateTime` shows the same time, but the shared parser
        // reads it as Berlin time.
        let dates = [state["Date"], message["lastUpdateTime"]].compactMap {
            BluelinkDateParser.parse($0 as? String, timeZone: .gmt)
        }
        if let date = dates.first { status.syncDate = date }
        // Zero means "not reported"; nil keeps the app's last reading.
        if status.odometer?.length == 0 { status.odometer = nil }
        return status
    }
}
