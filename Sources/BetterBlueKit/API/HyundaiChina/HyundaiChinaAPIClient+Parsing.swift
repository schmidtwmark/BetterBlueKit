//
//  HyundaiChinaAPIClient+Parsing.swift
//  BetterBlueKit
//
//  Response parsing for Hyundai and Kia China, on top of the shared European
//  parsers.
//

import Foundation

extension HyundaiChinaAPIClient {

    package func parseVehiclesResponse(_ data: Data) throws -> [Vehicle] {
        try euParseVehiclesResponse(data)
    }

    /// China sends Europe's legacy fields as `resMsg.status`, with the
    /// odometer inside it, so nest them where the shared parser looks. An
    /// "FFH" air temperature already reads as the shared parser's "LO"
    /// stand-in.
    package func parseVehicleStatusResponse(_ data: Data, for vehicle: Vehicle) throws -> VehicleStatus {
        let message = try resMsg(in: data)
        // An empty or unrecognized payload must not be shown as a closed,
        // switched-off car.
        guard let state = message["status"] as? [String: Any],
              state["doorLock"] != nil || state["engine"] != nil else {
            throw APIError.logError("Invalid status response: missing vehicle state", apiName: apiName)
        }
        var info: [String: Any] = ["vehicleStatus": Self.withDistanceUnits(state)]
        info["vehicleLocation"] = message["vehicleLocation"]
        info["odometer"] = (state["odometer"] as? [String: Any]).map(Self.withDistanceUnit)
        let nested = try JSONSerialization.data(withJSONObject: ["resMsg": ["vehicleStatusInfo": info]])

        var status = try euParseVehicleStatusResponse(nested, nil, for: vehicle)
        status.syncDate = BluelinkDateParser.parse(
            state["time"] as? String, timeZone: TimeZone(identifier: "Asia/Shanghai")
        )
        // Zero means "not reported"; nil keeps the app's last reading.
        if status.odometer?.length == 0 { status.odometer = nil }
        // The shared parser reads a missing battery level as 0 %, which the
        // app would show as an empty battery.
        let batteryLevel: Double? = extractNumber(from: getAnyFromJson(from: state, key: "evStatus.batteryStatus"))
        if batteryLevel == nil { status.evStatus = nil }
        return status
    }

    // MARK: - Distance units

    /// A missing or unknown unit means kilometres here; the shared parser
    /// would read some of those as miles. 2 and 3 are miles.
    private static func withDistanceUnit(_ distance: [String: Any]) -> [String: Any] {
        var distance = distance
        let unit: Int? = extractNumber(from: distance["unit"])
        if unit != 2, unit != 3 { distance["unit"] = 1 }
        return distance
    }

    /// Applies `withDistanceUnit` to every range the shared parser reads.
    private static func withDistanceUnits(_ state: [String: Any]) -> [String: Any] {
        var state = state
        state["dte"] = (state["dte"] as? [String: Any]).map(withDistanceUnit)
        if var evStatus = state["evStatus"] as? [String: Any],
           let distances = evStatus["drvDistance"] as? [[String: Any]] {
            evStatus["drvDistance"] = distances.map { entry in
                var entry = entry
                entry["rangeByFuel"] = (entry["rangeByFuel"] as? [String: Any])?.mapValues { range in
                    (range as? [String: Any]).map(withDistanceUnit) ?? range
                }
                return entry
            }
            state["evStatus"] = evStatus
        }
        return state
    }
}
