//
//  HyundaiUSAAPIClient+Parsing.swift
//  BetterBlueKit
//
//  Response parsing for Hyundai USA API
//

import Foundation

// MARK: - Response Parsing

extension HyundaiUSAAPIClient {

    func parseLoginResponse(_ data: Data) throws -> AuthToken {
        guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let accessToken = json["access_token"] as? String,
              let refreshToken = json["refresh_token"] as? String,
              let expiresIn: Int = extractNumber(from: json["expires_in"]) else {
            let responseText = String(data: data, encoding: .utf8) ?? ""
            let safeText = configuration.redactPII ? (SensitiveDataRedactor.redact(responseText) ?? responseText) : responseText
            throw APIError.logError("Invalid login response: \(String(safeText.prefix(500)))", apiName: apiName)
        }

        BBLogger.info(.auth, "\(apiName): Login successful")
        return AuthToken(
            accessToken: accessToken,
            refreshToken: refreshToken,
            expiresAt: Date().addingTimeInterval(TimeInterval(expiresIn))
        )
    }

    package func parseVehiclesResponse(_ data: Data) throws -> [Vehicle] {
        guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let vehicleArray = json["enrolledVehicleDetails"] as? [[String: Any]] else {
            throw APIError.logError("Invalid vehicles response", apiName: apiName)
        }

        return vehicleArray.compactMap { vehicleData -> Vehicle? in
            guard let details = vehicleData["vehicleDetails"] as? [String: Any],
                  let vin = details["vin"] as? String,
                  let regId = details["regid"] as? String,
                  let nickname = details["nickName"] as? String,
                  let evStatus = details["evStatus"] as? String,
                  let generation = details["vehicleGeneration"] as? String else {
                return nil
            }

            let odometer = Distance(
                length: extractNumber(from: details["odometer"]) ?? 0,
                units: .miles
            )

            return Vehicle(
                vin: vin,
                regId: regId,
                model: nickname,
                accountId: accountId,
                fuelType: evStatus == "E" ? .electric : evStatus == "P" ? .phev : .gas,
                generation: Int(generation) ?? 1,
                odometer: odometer
            )
        }
    }

    package func parseVehicleStatusResponse(_ data: Data, for vehicle: Vehicle) throws -> VehicleStatus {
        guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let statusData = json["vehicleStatus"] as? [String: Any] else {
            throw APIError.logError("Invalid status response", apiName: apiName)
        }

        let evStatus = parseEVStatus(from: statusData, vehicle: vehicle)
        let gasRange = parseGasRange(from: statusData, vehicle: vehicle)
        let location = parseLocation(from: statusData)
        let lockStatus = VehicleStatus.LockStatus(locked: statusData["doorLock"] as? Bool)

        let airTemp = statusData["airTemp"] as? [String: Any] ?? [:]
        let tempValue: String? = (airTemp["value"] as? String)
            ?? (extractNumber(from: airTemp["value"]) as Double?).map { String($0) }
        let climateStatus = VehicleStatus.ClimateStatus(
            defrostOn: statusData["defrost"] as? Bool ?? false,
            airControlOn: statusData["airCtrlOn"] as? Bool ?? false,
            steeringWheelHeatingOn: (extractNumber(from: statusData["steerWheelHeat"]) ?? 0) != 0,
            temperature: Temperature(units: extractNumber(from: airTemp["unit"]), value: tempValue)
        )

        let syncDate = (statusData["dateTime"] as? String).flatMap { ISO8601DateFormatter().date(from: $0) }

        var battery12V: Int?
        if let batteryData = statusData["battery"] as? [String: Any] {
            battery12V = extractNumber(from: batteryData["batSoc"])
        }

        return VehicleStatus(
            vin: vehicle.vin,
            gasRange: gasRange,
            evStatus: evStatus,
            location: location,
            lockStatus: lockStatus,
            climateStatus: climateStatus,
            odometer: vehicle.odometer,
            syncDate: syncDate,
            battery12V: battery12V,
            doorOpen: parseDoorOpen(from: statusData),
            trunkOpen: statusData["trunkOpen"] as? Bool,
            hoodOpen: statusData["hoodOpen"] as? Bool,
            tirePressureWarning: parseTirePressure(from: statusData),
            engineOn: statusData["engine"] as? Bool,
            accessoryOn: statusData["acc"] as? Bool,
            remoteIgnition: statusData["remoteIgnition"] as? Bool,
            transmissionCondition: statusData["transCond"] as? Bool
        )
    }

    func parseCommandResponse(_ data: Data) throws {
        if let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           let pinValid = json["isBlueLinkServicePinValid"] as? String,
           pinValid == "invalid" {
            let remaining = json["remainingAttemptCount"] as? String ?? "unknown"
            throw APIError.invalidPin("Invalid PIN, \(remaining) attempts remaining", apiName: apiName)
        }
    }

    func parseEVTripSummaryResponse(_ data: Data) throws -> [EVTripSummary] {
        guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let tripDetails = json["tripdetails"] as? [[String: Any]] else {
            throw APIError(message: "Failed to parse trip details", apiName: apiName)
        }

        let dateFormatter = DateFormatter()
        dateFormatter.locale = Locale(identifier: "en_US_POSIX")
        dateFormatter.dateFormat = "yyyy-MM-dd HH:mm:ss.S"

        let fallbackDateFormatter = DateFormatter()
        fallbackDateFormatter.locale = Locale(identifier: "en_US_POSIX")
        fallbackDateFormatter.dateFormat = "yyyy-MM-dd HH:mm:ss"

        return tripDetails.compactMap { trip -> EVTripSummary? in
            guard let distance: Double = extractNumber(from: trip["distance"]),
                  let odometerDict = trip["odometer"] as? [String: Any],
                  let odometerValue: Double = extractNumber(from: odometerDict["value"]),
                  let accessories: Int = extractNumber(from: trip["accessories"]),
                  let totalUsed: Int = extractNumber(from: trip["totalused"]),
                  let regen: Int = extractNumber(from: trip["regen"]),
                  let climate: Int = extractNumber(from: trip["climate"]),
                  let drivetrain: Int = extractNumber(from: trip["drivetrain"]),
                  let batteryCare: Int = extractNumber(from: trip["batterycare"]),
                  let startDateString = trip["startdate"] as? String,
                  let durationDict = trip["duration"] as? [String: Any],
                  let durationValue: Int = extractNumber(from: durationDict["value"]),
                  let avgSpeedDict = trip["avgspeed"] as? [String: Any],
                  let avgSpeedValue: Double = extractNumber(from: avgSpeedDict["value"]),
                  let maxSpeedDict = trip["maxspeed"] as? [String: Any],
                  let maxSpeedValue: Double = extractNumber(from: maxSpeedDict["value"]),
                  let startDate = dateFormatter.date(from: startDateString)
                    ?? fallbackDateFormatter.date(from: startDateString) else {
                return nil
            }

            // The {value, unit} dicts carry the account's unit system (1 = km,
            // otherwise miles); the bare `distance` field shares it.
            let units = Distance.Units(extractNumber(from: odometerDict["unit"]) ?? 3)

            return EVTripSummary(
                distance: Distance(length: distance, units: units),
                odometer: Distance(length: odometerValue, units: units),
                accessoriesEnergy: accessories,
                totalEnergyUsed: totalUsed,
                regenEnergy: regen,
                climateEnergy: climate,
                drivetrainEnergy: drivetrain,
                batteryCareEnergy: batteryCare,
                startDate: startDate,
                duration: .seconds(durationValue),
                avgSpeed: avgSpeedValue,
                maxSpeed: maxSpeedValue
            )
        }
    }

    // MARK: - Status Parsing Helpers

    private func parseEVStatus(from statusData: [String: Any], vehicle: Vehicle) -> VehicleStatus.EVStatus? {
        guard vehicle.fuelType.hasElectricCapability,
              let evStatusData = statusData["evStatus"] as? [String: Any] else { return nil }

        let ranges = fuelRanges(from: statusData)
        let evRange: Distance
        if let range = ranges.first, ranges.count == 1 {
            evRange = range.value
        } else {
            guard let range = ranges[.electric] else { return nil }
            evRange = range
        }

        let fuelPercentage: Double = extractNumber(from: evStatusData["batteryStatus"]) ?? 0
        // Trust the API's `unit` field. The Hyundai USA backend has
        // been observed mislabelling the value (e.g. returning a
        // kilometre value with unit=3=miles), but the canonical Python
        // reference (`hyundai_kia_connect_api`) doesn't try to
        // cross-validate either — and earlier in-tree attempts to do
        // so wound up "correcting" honest payloads. If users hit
        // recurring mislabels we can add a per-vehicle unit override
        // in the settings; for now match the broader ecosystem and
        // accept the occasional stale-server reading. A refresh in
        // the app reliably clears it.
        let remainTime2 = evStatusData["remainTime2"] as? [String: Any] ?? [:]
        let atc = remainTime2["atc"] as? [String: Any] ?? [:]
        let chargeTimeMinutes: Int = extractNumber(from: atc["value"]) ?? 0
        let batteryPlugin: Int = extractNumber(from: evStatusData["batteryPlugin"]) ?? 0
        let batteryCharge = evStatusData["batteryCharge"] as? Bool ?? false

        // `realTimePower` is the live charge rate in kW; on AC it equals
        // `batteryStndChrgPower` (1.4 on an Ioniq 5, kia_uvo#1206; 3.8 on
        // a Kona, egmp-bluelink-scriptable#63). hyundai_kia_connect_api
        // switched to it (#1270) because the Standard figure is said to
        // hold the AC rate through a DC fast charge. pyvisioniq, a logger
        // reading these same fields, reports the opposite — Standard
        // reads 0 on DC and the rate arrives in `batteryFstChrgPower` —
        // so that stays as a floor. No raw US DC payload has turned up to
        // settle it. Idle payloads seen so far omit `realTimePower` (so
        // does openHAB's charging US fixture); fall back to Standard.
        let realTimePower: Double? = extractNumber(from: evStatusData["realTimePower"])
        let standardPower: Double = extractNumber(from: evStatusData["batteryStndChrgPower"]) ?? 0
        let fastPower: Double = extractNumber(from: evStatusData["batteryFstChrgPower"]) ?? 0
        let rate = max(realTimePower ?? standardPower, fastPower, 0)

        // `batteryCharge` also reads true while the car is plugged in and
        // waiting for a scheduled (off-peak) charge. An Ioniq 5 plugged in
        // at 6 PM to charge at 11 PM reported it with `atc` at 0 and no
        // power fields at all, and the cached status stayed that way for
        // hours, so the charging Live Activity ran all evening on a car
        // that wasn't charging. A real charge has a time remaining or a
        // rate. Payloads without `atc` keep trusting the flag.
        let waitingForSchedule = batteryCharge && atc["value"] != nil && chargeTimeMinutes == 0 && rate == 0
        let charging = batteryCharge && !waitingForSchedule

        // Only a rate mid-charge, as in the Kia USA parser: #1270
        // describes the idle Standard figure as stale.
        let chargeSpeed = charging ? rate : 0

        let reserveChargeInfos = evStatusData["reservChargeInfos"] as? [String: Any] ?? [:]
        let targetSocList = reserveChargeInfos["targetSOClist"] as? [[String: Any]] ?? []
        var targetSocAC: Double?, targetSocDC: Double?
        for target in targetSocList {
            if let plugType: Int = extractNumber(from: target["plugType"]),
               let soc: Double = extractNumber(from: target["targetSOClevel"]) {
                if plugType == 1 { targetSocAC = soc } else if plugType == 0 { targetSocDC = soc }
            }
        }

        // The estimated charge window (`ect`) is meaningful only while
        // plugged in; unplugged payloads carry day 7 and garbled times.
        // Its weekdays resolve against the status's own timestamp.
        let reference = (statusData["dateTime"] as? String)
            .flatMap { ISO8601DateFormatter().date(from: $0) } ?? Date()
        let estimate: (start: Date?, end: Date?) = batteryPlugin != 0
            ? Self.parseEstimatedChargeWindow(from: reserveChargeInfos, reference: reference)
            : (nil, nil)

        return VehicleStatus.EVStatus(
            charging: charging,
            chargeSpeed: chargeSpeed,
            evRange: VehicleStatus.FuelRange(range: evRange, percentage: fuelPercentage),
            plugType: VehicleStatus.PlugType(fromBatteryPlugin: batteryPlugin),
            chargeTime: .seconds(60 * chargeTimeMinutes),
            targetSocAC: targetSocAC,
            targetSocDC: targetSocDC,
            chargingSchedule: Self.parseChargingSchedule(from: reserveChargeInfos),
            waitingForScheduledCharge: waitingForSchedule,
            estimatedChargeStart: estimate.start,
            estimatedChargeEnd: estimate.end
        )
    }

    private func fuelRanges(from statusData: [String: Any]) -> [FuelType: Distance] {
        guard let evStatusData = statusData["evStatus"] as? [String: Any] else { return [:] }
        let distances = evStatusData["drvDistance"] as? [[String: Any]] ?? []
        return distances.reduce(into: [:]) { dict, distance in
            let type: Int = extractNumber(from: distance["type"]) ?? 0
            let rangeByFuelData = distance["rangeByFuel"] as? [String: Any] ?? [:]
            if let evRange = rangeByFuelData["evModeRange"] as? [String: Any] {
                dict[FuelType.electric] = Distance(
                    length: extractNumber(from: evRange["value"]) ?? 0,
                    units: Distance.Units(extractNumber(from: evRange["unit"]) ?? 2)
                    )
            }
            if let gasRange = rangeByFuelData["gasModeRange"] as? [String: Any] {
                dict[FuelType.gas] = Distance(
                    length: extractNumber(from: gasRange["value"]) ?? 0,
                    units: Distance.Units(extractNumber(from: gasRange["unit"]) ?? 2)
                )
            }
            if let totalRange = rangeByFuelData["totalAvailableRange"] as? [String: Any], dict.isEmpty {
                dict[FuelType(number: type)] = Distance(
                    length: extractNumber(from: totalRange["value"]) ?? 0,
                    units: Distance.Units(extractNumber(from: totalRange["unit"]) ?? 2)
                )
            }
        }
    }

    private func parseGasRange(from statusData: [String: Any], vehicle: Vehicle) -> VehicleStatus.FuelRange? {
        // Pure EVs don't have gas range — skip to avoid misinterpreting dte/fuelLevel fields
        guard vehicle.fuelType != .electric else { return nil }
        guard let percentage: Double = extractNumber(from: statusData["fuelLevel"]) else { return nil }

        // Gas range can be in two places: evStatus rangeByFuel section or dte field
        if let gasRange = fuelRanges(from: statusData)[.gas] {
            return VehicleStatus.FuelRange(range: gasRange, percentage: percentage)
        } else if let dte = statusData["dte"] as? [String: Any],
                  let gasRange: Double = extractNumber(from: dte["value"]) {
            let units = Distance.Units(extractNumber(from: dte["unit"]) ?? 2)
            return VehicleStatus.FuelRange(range: Distance(length: gasRange, units: units), percentage: percentage)
        } else {
            return nil
        }
    }

    private func parseLocation(from statusData: [String: Any]) -> VehicleStatus.Location {
        let vehicleLocation = statusData["vehicleLocation"] as? [String: Any] ?? [:]
        let coord = vehicleLocation["coord"] as? [String: Any] ?? [:]
        return VehicleStatus.Location(
            latitude: extractNumber(from: coord["lat"]) ?? 0,
            longitude: extractNumber(from: coord["lon"]) ?? 0
        )
    }

    private func parseDoorOpen(from statusData: [String: Any]) -> VehicleStatus.DoorStatus? {
        guard let doorData = statusData["doorOpen"] as? [String: Any] else { return nil }
        return VehicleStatus.DoorStatus(
            frontLeft: (extractNumber(from: doorData["frontLeft"]) ?? 0) != 0,
            frontRight: (extractNumber(from: doorData["frontRight"]) ?? 0) != 0,
            backLeft: (extractNumber(from: doorData["backLeft"]) ?? 0) != 0,
            backRight: (extractNumber(from: doorData["backRight"]) ?? 0) != 0
        )
    }

    private func parseTirePressure(from statusData: [String: Any]) -> VehicleStatus.TirePressureWarning? {
        guard let tireData = statusData["tirePressureLamp"] as? [String: Any] else { return nil }
        return VehicleStatus.TirePressureWarning(
            frontLeft: (extractNumber(from: tireData["tirePressureWarningLampFrontLeft"]) ?? 0) != 0,
            frontRight: (extractNumber(from: tireData["tirePressureWarningLampFrontRight"]) ?? 0) != 0,
            rearLeft: (extractNumber(from: tireData["tirePressureWarningLampRearLeft"]) ?? 0) != 0,
            rearRight: (extractNumber(from: tireData["tirePressureWarningLampRearRight"]) ?? 0) != 0,
            all: (extractNumber(from: tireData["tirePressureWarningLampAll"]) ?? 0) != 0
        )
    }
}
