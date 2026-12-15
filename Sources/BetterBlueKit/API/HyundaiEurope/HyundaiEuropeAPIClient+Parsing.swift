//
//  HyundaiEuropeAPIClient+Parsing.swift
//  BetterBlueKit
//
//  Hyundai Europe EV trip response parsing. Shared vehicle-list and
//  vehicle-status parsing lives in `EuropeCCSPClient+Parsing.swift`.
//

import Foundation

// MARK: - Response Parsing

extension HyundaiEuropeAPIClient {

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

    package func parseEVTripSummaryResponse(_ data: Data, vehicle: Vehicle) throws -> [EVTripSummary] {
        guard
            let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
            let resMsg = json["resMsg"] as? [String: Any],
            let drivingInfoDetail = resMsg["drivingInfoDetail"] as? [[String: Any]]
        else {
            throw APIError(message: "Failed to parse EU trip details", apiName: apiName)
        }

        return drivingInfoDetail.compactMap { tripData -> EVTripSummary? in
            // `drivingDate` is a floating calendar day (yyyyMMdd) with no time
            // or zone. Anchoring it at 12:00 UTC keeps it on the intended day
            // in every timezone the app renders it in — pinning it to midnight
            // in a fixed zone put it on the previous day for anyone west of
            // that zone (BetterBlueKit#46).
            guard let dateString = tripData["drivingDate"] as? String,
                  dateString.count == 8,
                  let year = Int(dateString.prefix(4)),
                  let month = Int(dateString.dropFirst(4).prefix(2)),
                  let day = Int(dateString.suffix(2))
            else {
                return nil
            }

            var components = DateComponents()
            components.year = year
            components.month = month
            components.day = day
            components.hour = 12
            components.timeZone = TimeZone(identifier: "UTC")

            // Gregorian explicitly, not Calendar.current: on a device set to a
            // non-Gregorian regional calendar these components would be read
            // as that calendar's era (Buddhist 2026 is 1483 CE).
            guard let startDate = Calendar(identifier: .gregorian).date(from: components) else {
                return nil
            }

            let totalPwrCsp = tripData["totalPwrCsp"] as? Int ?? 0
            let motorPwrCsp = tripData["motorPwrCsp"] as? Int ?? 0
            let climatePwrCsp = tripData["climatePwrCsp"] as? Int ?? 0
            let eDPwrCsp = tripData["eDPwrCsp"] as? Int ?? 0
            let batteryMgPwrCsp = tripData["batteryMgPwrCsp"] as? Int ?? 0
            let regenPwr = tripData["regenPwr"] as? Int ?? 0

            // calculativeOdo arrives as a plain number on current backends,
            // but sibling CCS payloads wrap distances as {value, unit} dicts —
            // handle both, honoring the response's unit code when present and
            // defaulting to kilometers (the EU fleet's native unit).
            let odoValue: Double
            let odoUnits: Distance.Units
            if let odoDict = tripData["calculativeOdo"] as? [String: Any] {
                odoValue = getDoubleFromJson(from: odoDict, key: "value")
                odoUnits = Distance.Units(odoDict["unit"] as? Int ?? 1)
            } else {
                odoValue = getDoubleFromJson(from: tripData, key: "calculativeOdo")
                odoUnits = Distance.Units(1)
            }

            return EVTripSummary(
                distance: Distance(length: odoValue, units: odoUnits),
                odometer: Distance(length: 0, units: odoUnits),  // Not provided by EU /drvhistory
                accessoriesEnergy: eDPwrCsp,
                totalEnergyUsed: totalPwrCsp,
                regenEnergy: regenPwr,
                climateEnergy: climatePwrCsp,
                drivetrainEnergy: motorPwrCsp,
                batteryCareEnergy: batteryMgPwrCsp,
                startDate: startDate,
                duration: .seconds(0),  // Not provided by EU /drvhistory day summaries
                avgSpeed: 0,  // Not provided — fetchEVTripInfo(date:) has per-trip speeds
                maxSpeed: 0  // Not provided — fetchEVTripInfo(date:) has per-trip speeds
            )
        }
    }

    package func parseIndividualTripsResponse(_ data: Data) throws -> [EVTripInfo] {
        guard
            let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
            let resMsg = json["resMsg"] as? [String: Any],
            let dayTripList = resMsg["dayTripList"] as? [[String: Any]]
        else {
            throw APIError(message: "Failed to parse EU individual trips", apiName: apiName)
        }

        var allTrips: [EVTripInfo] = []
        let dateFormatter = DateFormatter()
        dateFormatter.locale = Locale(identifier: "en_US_POSIX")
        dateFormatter.dateFormat = "yyyyMMddHHmmss"
        // `tripDay`+`tripTime` is Central European wall-clock time, not the
        // vehicle's or the device's: a UK account (BetterBlue#126) got 0909
        // for a trip the official app shows at 08:09 BST. Reading it as Berlin
        // time yields the real instant, which the UI then renders in the
        // device's zone. Unlike the floating day in `drivingDate` above, this
        // is a moment in time, so a fixed zone is right here.
        dateFormatter.timeZone = TimeZone(identifier: "Europe/Berlin")

        for dayTrip in dayTripList {
            guard let dateStr = dayTrip["tripDay"] as? String,
                  let tripList = dayTrip["tripList"] as? [[String: Any]] else {
                continue
            }

            for tripData in tripList {
                // A trip without a parseable start time is dropped rather than
                // stamped with a fabricated date.
                guard let hhmmss = tripData["tripTime"] as? String,
                      let tripDate = dateFormatter.date(from: dateStr + hhmmss) else {
                    continue
                }
                let driveTime = tripData["tripDrvTime"] as? Int ?? 0
                let idleTime = tripData["tripIdleTime"] as? Int ?? 0
                let distance = getDoubleFromJson(from: tripData, key: "tripDist")
                let avgSpeed = getDoubleFromJson(from: tripData, key: "tripAvgSpeed")
                let maxSpeed = getDoubleFromJson(from: tripData, key: "tripMaxSpeed")

                allTrips.append(EVTripInfo(
                    date: tripDate,
                    driveTime: .seconds(driveTime * 60),
                    idleTime: .seconds(idleTime * 60),
                    distance: Distance(length: distance, units: .kilometers), // Hyundai EU defaults to kilometers
                    avgSpeed: avgSpeed,
                    maxSpeed: maxSpeed
                ))
            }
        }

        return allTrips
    }
}
