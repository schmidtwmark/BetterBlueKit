//
//  HyundaiAustraliaAPIClient+Parsing.swift
//  BetterBlueKit
//
//  Response parsing for the Australia and New Zealand client, on top of the
//  shared European parsers.
//

import Foundation

extension HyundaiAustraliaAPIClient {

    package func parseVehiclesResponse(_ data: Data) throws -> [Vehicle] {
        try euParseVehiclesResponse(data)
    }

    package func parseVehicleStatusResponse(
        _ data: Data,
        location: Data? = nil,
        for vehicle: Vehicle
    ) throws -> VehicleStatus {
        let message = try resMsg(in: data)
        var status = vehicle.marketOptions?.ccs2Supported == true
            ? try parseCCS2Status(message, data: data, for: vehicle)
            : try parseLegacyStatus(message, for: vehicle)

        // The status carries an older cached position, so the parked one wins.
        if let location, let coord = (try? resMsg(in: location))?["coord"] as? [String: Any] {
            let parked = VehicleStatus.Location(
                latitude: getDoubleFromJson(from: coord, key: "lat"),
                longitude: getDoubleFromJson(from: coord, key: "lon")
            )
            if parked.hasCoordinates { status.location = parked }
        }
        // Zero means "not reported"; nil keeps the app's last reading.
        if status.odometer?.length == 0 { status.odometer = nil }
        return status
    }

    private func parseCCS2Status(
        _ message: [String: Any], data: Data, for vehicle: Vehicle
    ) throws -> VehicleStatus {
        var status = try euParseVehicleStatusResponse(data, nil, for: vehicle)
        // `Date` is always UTC (hyundai_kia_connect_api `_update_vehicle_properties_ccs2`).
        if let date = getAnyFromJson(from: message, key: "state.Vehicle.Date") as? String {
            status.syncDate = BluelinkDateParser.parse(date, timeZone: .gmt) ?? status.syncDate
        }
        // The front row is reported as driver/passenger, which the shared
        // parser reads as left/right. The driver sits on the right here.
        if let doors = status.doorOpen {
            status.doorOpen = .init(
                frontLeft: doors.frontRight, frontRight: doors.frontLeft,
                backLeft: doors.backLeft, backRight: doors.backRight
            )
        }
        return status
    }

    /// Older cars send Europe's legacy fields directly in `resMsg`, so nest
    /// them where the shared parser looks.
    private func parseLegacyStatus(_ message: [String: Any], for vehicle: Vehicle) throws -> VehicleStatus {
        // An empty or unrecognized payload must not be shown as a closed,
        // switched-off car.
        guard message["doorLock"] != nil || message["engine"] != nil else {
            throw APIError.logError("Invalid status response: missing vehicle state", apiName: apiName)
        }
        var info: [String: Any] = ["vehicleStatus": message]
        info["odometer"] = message["odometer"]
        let nested = try JSONSerialization.data(withJSONObject: ["resMsg": ["vehicleStatusInfo": info]])

        var status = try euParseVehicleStatusResponse(nested, nil, for: vehicle)
        // The reference uses Sydney time for New Zealand cars too; unconfirmed there.
        status.syncDate = BluelinkDateParser.parse(
            message["time"] as? String, timeZone: TimeZone(identifier: "Australia/Sydney")
        )
        if let code = getAnyFromJson(from: message, key: "airTemp.value") as? String, code.hasSuffix("H"),
           let index = Int(code.dropLast(), radix: 16) {
            status.climateStatus.temperature = Temperature(
                value: Self.temperatureScaleBase + Double(index) / 2, units: .celsius
            )
        }
        return status
    }
}
