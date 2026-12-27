//
//  KiaUSAAPIClient+Parsing.swift
//  BetterBlueKit
//
//  Response parsing for Kia USA API
//

import Foundation

// MARK: - Response Parsing

extension KiaUSAAPIClient {

    func parseLoginResponse(_ data: Data, headers: [String: String]) throws -> AuthToken {
        try checkForKiaErrors(data: data)

        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            BBLogger.error(.auth, "KiaUSA: Failed to parse login response as JSON")
            throw APIError.logError("Failed to parse login response", apiName: apiName)
        }

        // Check for MFA requirement
        if let payload = json["payload"] as? [String: Any],
           let otpKey = payload["otpKey"] as? String {
            let xid = headers["xid"] ?? headers["Xid"] ?? headers["XID"] ?? ""
            let hasEmail = payload["hasEmail"] as? Bool ?? false
            let hasPhone = payload["hasPhone"] as? Bool ?? false
            let email = payload["email"] as? String
            let phone = payload["phone"] as? String
            let rmTokenExpired = payload["rmTokenExpired"] as? Bool ?? false

            var mfaLog = "KiaUSA: MFA required | Contact options - hasEmail: \(hasEmail), hasPhone: \(hasPhone)"
            if rmTokenExpired { mfaLog += " | rmTokenExpired: true" }
            BBLogger.info(.mfa, mfaLog)

            throw APIError.requiresMFA(
                xid: xid,
                otpKey: otpKey,
                hasEmail: hasEmail,
                hasPhone: hasPhone,
                email: email,
                phone: phone,
                rmTokenExpired: rmTokenExpired,
                apiName: apiName
            )
        }

        let sid = headers["sid"] ?? headers["Sid"] ?? headers["SID"]
        guard let sessionId = sid else {
            throw APIError.logError("Login response missing session ID header", apiName: apiName)
        }

        // Match the Python `hyundai_kia_connect_api` reference, which uses
        // 23 hours. The previous 1-hour value forced ~23x more `authUser`
        // calls than the reference for the same user activity, which
        // appears to be why the rmToken-based re-login eventually trips
        // Kia's anti-fraud heuristics and demands MFA again.
        let validUntil = Date().addingTimeInterval(KiaUSAAPIClient.loginTokenLifetime)
        BBLogger.info(.auth, "KiaUSA: Authentication completed successfully")

        // Capture any rotated `rmToken` the server included in the
        // response and hand it back to the caller. Kia hasn't been
        // observed to rotate this on every successful `authUser`, but
        // the cost of capturing is tiny and it's the kind of bug that
        // would otherwise look indistinguishable from a flaky session.
        let rotatedRmToken = headers["rmToken"] ?? headers["rmtoken"] ?? headers["RmToken"]
        if let rotatedRmToken {
            BBLogger.info(.auth, "KiaUSA: authUser response carried an updated rmToken — rotating cache")
            configuration.onRememberMeTokenRotated?(rotatedRmToken)
        }

        return AuthToken(
            accessToken: sessionId,
            refreshToken: sessionId,
            expiresAt: validUntil
        )
    }

    package func parseVehiclesResponse(_ data: Data) throws -> [Vehicle] {
        try checkForKiaErrors(data: data)

        guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let payload = json["payload"] as? [String: Any],
              let vehicleSummary = payload["vehicleSummary"] as? [[String: Any]] else {
            throw APIError.logError("Invalid vehicles response", apiName: apiName)
        }

        return vehicleSummary.compactMap { entry -> Vehicle? in
            guard let vin = entry["vin"] as? String,
                  let regId = entry["vehicleIdentifier"] as? String,
                  let nickname = entry["nickName"] as? String,
                  let vehicleKey = entry["vehicleKey"] as? String,
                  let generation = entry["genType"] as? String,
                  let fuelType: Int = extractNumber(from: entry["fuelType"]) else {
                return nil
            }

            let odometer = Distance(
                length: extractNumber(from: entry["mileage"]) ?? 0,
                units: .miles
            )

            return Vehicle(
                vin: vin,
                regId: regId,
                model: nickname,
                accountId: accountId,
                fuelType: Self.kiaUSAFuelType(from: fuelType),
                generation: Int(generation) ?? 1,
                odometer: odometer,
                vehicleKey: vehicleKey
            )
        }
    }

    /// Maps Kia USA's `fuelType` integer to our `FuelType` enum.
    ///
    /// Kia USA uses a different code scheme than `FuelType.init(number:)`
    /// (which is calibrated for Hyundai). Confirmed mappings, cross-checked
    /// against the Python `hyundai_kia_connect_api` reference and live
    /// vehicle data:
    ///
    /// - `4` → EV (confirmed by 2020 Niro EV and 2024 EV9)
    /// - `7` → PHEV (2018 Niro PHEV, kia_uvo#558)
    ///
    /// Everything else defaults to `.gas`: `1` is a Sportage and `3` the
    /// Niro / Sorento hybrids, and newer PHEVs' codes are unconfirmed. If
    /// we mis-classify a PHEV here, downstream status fetches that return
    /// both `evStatus` and `gasRange` will still surface the gas range.
    /// The 2018 Niro PHEV sends no fuel level at all, so without code 7
    /// its evStatus-only status would self-heal it into a pure EV.
    static func kiaUSAFuelType(from fuelType: Int) -> FuelType {
        switch fuelType {
        case 4: return .electric
        case 7: return .phev
        default: return .gas
        }
    }

    package func parseVehicleStatusResponse(_ data: Data, for vehicle: Vehicle) throws -> VehicleStatus {
        try checkForKiaErrors(data: data)
        let lastVehicleInfo = try extractLastVehicleInfo(from: data)
        let vehicleStatus = try extractVehicleStatus(from: lastVehicleInfo)
        let (trunkOpen, hoodOpen) = parseHoodTrunk(from: vehicleStatus)

        return VehicleStatus(
            vin: vehicle.vin,
            gasRange: parseGasRange(from: vehicleStatus),
            evStatus: parseEVStatus(from: vehicleStatus),
            location: parseLocation(from: lastVehicleInfo),
            lockStatus: VehicleStatus.LockStatus(locked: vehicleStatus["doorLock"] as? Bool),
            climateStatus: parseClimateStatus(from: vehicleStatus),
            odometer: vehicle.odometer,
            syncDate: parseSyncDate(from: vehicleStatus),
            battery12V: parseBattery12V(from: vehicleStatus),
            doorOpen: parseDoorOpen(from: vehicleStatus),
            trunkOpen: trunkOpen,
            hoodOpen: hoodOpen,
            tirePressureWarning: parseTirePressure(from: vehicleStatus),
            engineOn: vehicleStatus["engine"] as? Bool,
            accessoryOn: vehicleStatus["acc"] as? Bool,
            remoteIgnition: vehicleStatus["remoteIgnition"] as? Bool,
            transmissionCondition: vehicleStatus["transCond"] as? Bool
        )
    }

    private func extractLastVehicleInfo(from data: Data) throws -> [String: Any] {
        guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let payload = json["payload"] as? [String: Any],
              let vehicleInfoList = payload["vehicleInfoList"] as? [[String: Any]],
              let vehicleInfo = vehicleInfoList.first,
              let lastVehicleInfo = vehicleInfo["lastVehicleInfo"] as? [String: Any] else {
            throw APIError.logError("Invalid vehicle status response", apiName: apiName)
        }
        return lastVehicleInfo
    }

    private func extractVehicleStatus(from lastVehicleInfo: [String: Any]) throws -> [String: Any] {
        guard let vehicleStatusRpt = lastVehicleInfo["vehicleStatusRpt"] as? [String: Any],
              let vehicleStatus = vehicleStatusRpt["vehicleStatus"] as? [String: Any] else {
            throw APIError.logError("Invalid vehicle status response", apiName: apiName)
        }
        return vehicleStatus
    }

    private func parseEVStatus(from vehicleStatus: [String: Any]) -> VehicleStatus.EVStatus? {
        guard let evStatusData = vehicleStatus["evStatus"] as? [String: Any],
              let batteryStatus: Double = extractNumber(from: evStatusData["batteryStatus"]) else {
            return nil
        }

        let drvDistance = evStatusData["drvDistance"] as? [[String: Any]] ?? []
        let rangeInfo = drvDistance.first?["rangeByFuel"] as? [String: Any] ?? [:]
        let evModeRange = rangeInfo["evModeRange"] as? [String: Any] ?? [:]
        let evRange = Distance(
            length: extractNumber(from: evModeRange["value"]) ?? 0,
            units: Distance.Units(extractNumber(from: evModeRange["unit"]) ?? 3)
        )

        let charging = evStatusData["batteryCharge"] as? Bool ?? false
        let batteryPlugin: Int = extractNumber(from: evStatusData["batteryPlugin"]) ?? 0

        // Kia USA reports the live charge rate as `realTimePower` in kW
        // (e.g. 11.3 on an EV9 on L2). It never sends Hyundai's
        // `batteryStndChrgPower` / `batteryFstChrgPower`, which this
        // parser used to read — so every Kia showed no rate (issue #107).
        // Only trust it mid-charge: the EV9 is V2L-capable and nothing
        // says the field stays 0 while discharging.
        let realTimePower: Double = extractNumber(from: evStatusData["realTimePower"]) ?? 0
        let chargeMinutes = charging ? remainingChargeMinutes(in: evStatusData["remainChargeTime"]) : 0

        // Kia US encodes plugType 0 as DC fast charging and plugType 1
        // as AC (matches hyundai_kia_connect_api). Earlier code had it
        // inverted, which made the in-app AC/DC limits show — and set
        // — swapped vs. Kia Access (issue #41).
        let targetSOC = evStatusData["targetSOC"] as? [[String: Any]] ?? []
        var targetSocAC: Double?, targetSocDC: Double?
        for target in targetSOC {
            if let plugType: Int = extractNumber(from: target["plugType"]),
               let soc: Double = extractNumber(from: target["targetSOClevel"]) {
                if plugType == 0 { targetSocDC = soc } else if plugType == 1 { targetSocAC = soc }
            }
        }

        return VehicleStatus.EVStatus(
            charging: charging,
            chargeSpeed: charging ? max(0, realTimePower) : 0,
            evRange: VehicleStatus.FuelRange(range: evRange, percentage: batteryStatus),
            plugType: VehicleStatus.PlugType(fromBatteryPlugin: batteryPlugin),
            chargeTime: .seconds(Int64((60 * chargeMinutes).rounded())),
            targetSocAC: targetSocAC,
            targetSocDC: targetSocDC
        )
    }

    private func parseGasRange(from vehicleStatus: [String: Any]) -> VehicleStatus.FuelRange? {
        // A JSON boolean is never a fuel level, and `extractNumber`
        // would coerce one to 0 / 1.
        guard let fuelLevelRaw = vehicleStatus["fuelLevel"],
              !Self.isJSONBoolean(fuelLevelRaw),
              let fuelLevel: Double = extractNumber(from: fuelLevelRaw) else { return nil }

        // The EV9 sends `fuelLevel: 0` (a number) next to a top-level
        // `distanceToEmpty` that just repeats the EV range. Taken at
        // face value that's a phantom 0% gas tank, and
        // `BBVehicle.updateStatus` then promotes the EV to PHEV (issue
        // #107). Debug exports from older builds rendered the 0 as
        // `false`, which is why an earlier fix only rejected booleans.
        // With a high-voltage battery on board, only a positive fuel
        // level proves there's a tank. The cost: a PHEV run to exactly
        // 0% reads as tankless and keeps its last gas reading — no Kia
        // PHEV payload seen so far sends `fuelLevel` at all.
        let evStatus = vehicleStatus["evStatus"] as? [String: Any]
        if evStatus != nil && fuelLevel <= 0 { return nil }

        // A plug-in hybrid reports its gas-only range as the evStatus
        // `gasModeRange`; hyundai_kia_connect_api reads that first and
        // falls back to `distanceToEmpty`. EVs carry a zero
        // `gasModeRange` or none, so only a positive one counts.
        let drvDistance = evStatus?["drvDistance"] as? [[String: Any]]
        let rangeByFuel = drvDistance?.first?["rangeByFuel"] as? [String: Any]
        let gasModeRange = rangeByFuel?["gasModeRange"] as? [String: Any]
        let gasModeValue: Double = extractNumber(from: gasModeRange?["value"]) ?? 0
        let distanceToEmpty = vehicleStatus["distanceToEmpty"] as? [String: Any]
        guard let rangeData = gasModeValue > 0 ? gasModeRange : distanceToEmpty,
              let gasRangeValue: Double = extractNumber(from: rangeData["value"]),
              let gasRangeUnit: Int = extractNumber(from: rangeData["unit"]) else { return nil }

        let gasRangeDistance = Distance(length: gasRangeValue, units: Distance.Units(gasRangeUnit))
        return VehicleStatus.FuelRange(range: gasRangeDistance, percentage: fuelLevel)
    }

    /// `JSONSerialization` returns `kCFBooleanTrue/False` for JSON
    /// booleans, which bridge into Swift as `NSNumber` and silently
    /// coerce to `0` / `1` via `extractNumber`. Distinguish booleans
    /// from numbers via the underlying CoreFoundation type ID.
    static func isJSONBoolean(_ value: Any) -> Bool {
        isJSONBooleanValue(value)
    }

    private func parseLocation(from lastVehicleInfo: [String: Any]) -> VehicleStatus.Location {
        let location = lastVehicleInfo["location"] as? [String: Any] ?? [:]
        let coord = location["coord"] as? [String: Any] ?? [:]
        return VehicleStatus.Location(
            latitude: extractNumber(from: coord["lat"]) ?? 0,
            longitude: extractNumber(from: coord["lon"]) ?? 0
        )
    }

    private func parseClimateStatus(from vehicleStatus: [String: Any]) -> VehicleStatus.ClimateStatus {
        let climate = vehicleStatus["climate"] as? [String: Any] ?? [:]
        let airTemp = climate["airTemp"] as? [String: Any] ?? [:]
        let heatingAccessory = climate["heatingAccessory"] as? [String: Any] ?? [:]

        let tempValue: String? = (airTemp["value"] as? String)
            ?? (extractNumber(from: airTemp["value"]) as Double?).map { String($0) }
        return VehicleStatus.ClimateStatus(
            defrostOn: climate["defrost"] as? Bool ?? false,
            airControlOn: climate["airCtrl"] as? Bool ?? false,
            steeringWheelHeatingOn: (extractNumber(from: heatingAccessory["steeringWheel"]) ?? 0) != 0,
            temperature: Temperature(units: extractNumber(from: airTemp["unit"]), value: tempValue)
        )
    }

    private func parseSyncDate(from vehicleStatus: [String: Any]) -> Date? {
        guard let syncDateData = vehicleStatus["syncDate"] as? [String: Any],
              let utcString = syncDateData["utc"] as? String else { return nil }

        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyyMMddHHmmss"
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        return formatter.date(from: utcString)
    }

    private func parseHoodTrunk(from vehicleStatus: [String: Any]) -> (trunkOpen: Bool?, hoodOpen: Bool?) {
        if let doorStatus = vehicleStatus["doorStatus"] as? [String: Any] {
            let trunk: Int? = extractNumber(from: doorStatus["trunk"])
            let hood: Int? = extractNumber(from: doorStatus["hood"])
            return (trunk.map { $0 != 0 }, hood.map { $0 != 0 })
        }
        return (vehicleStatus["trunkOpen"] as? Bool, vehicleStatus["hoodOpen"] as? Bool)
    }

    private func parseBattery12V(from vehicleStatus: [String: Any]) -> Int? {
        if let batteryStatus = vehicleStatus["batteryStatus"] as? [String: Any],
           let stateOfCharge: Int = extractNumber(from: batteryStatus["stateOfCharge"]) {
            return stateOfCharge
        }
        if let batteryData = vehicleStatus["battery"] as? [String: Any],
           let batSoc: Int = extractNumber(from: batteryData["batSoc"]) {
            return batSoc
        }
        return nil
    }

    private func parseDoorOpen(from vehicleStatus: [String: Any]) -> VehicleStatus.DoorStatus? {
        let doorData: [String: Any]?
        if let status = vehicleStatus["doorStatus"] as? [String: Any] {
            doorData = status
        } else if let open = vehicleStatus["doorOpen"] as? [String: Any] {
            doorData = open
        } else {
            return nil
        }

        guard let data = doorData else { return nil }
        return VehicleStatus.DoorStatus(
            frontLeft: (extractNumber(from: data["frontLeft"]) ?? 0) != 0,
            frontRight: (extractNumber(from: data["frontRight"]) ?? 0) != 0,
            backLeft: (extractNumber(from: data["backLeft"]) ?? 0) != 0,
            backRight: (extractNumber(from: data["backRight"]) ?? 0) != 0
        )
    }

    private func parseTirePressure(from vehicleStatus: [String: Any]) -> VehicleStatus.TirePressureWarning? {
        if let tireData = vehicleStatus["tirePressure"] as? [String: Any] {
            return VehicleStatus.TirePressureWarning(
                frontLeft: (extractNumber(from: tireData["frontLeft"]) ?? 0) != 0,
                frontRight: (extractNumber(from: tireData["frontRight"]) ?? 0) != 0,
                rearLeft: (extractNumber(from: tireData["rearLeft"]) ?? 0) != 0,
                rearRight: (extractNumber(from: tireData["rearRight"]) ?? 0) != 0,
                all: (extractNumber(from: tireData["all"]) ?? 0) != 0
            )
        }
        if let tireData = vehicleStatus["tirePressureLamp"] as? [String: Any] {
            return VehicleStatus.TirePressureWarning(
                frontLeft: (extractNumber(from: tireData["tirePressureWarningLampFrontLeft"]) ?? 0) != 0,
                frontRight: (extractNumber(from: tireData["tirePressureWarningLampFrontRight"]) ?? 0) != 0,
                rearLeft: (extractNumber(from: tireData["tirePressureWarningLampRearLeft"]) ?? 0) != 0,
                rearRight: (extractNumber(from: tireData["tirePressureWarningLampRearRight"]) ?? 0) != 0,
                all: (extractNumber(from: tireData["tirePressureWarningLampAll"]) ?? 0) != 0
            )
        }
        return nil
    }

    // MARK: - Error Handling

    func checkForKiaErrors(data: Data) throws {
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let status = json["status"] as? [String: Any],
              let errorCode: Int = extractNumber(from: status["errorCode"]),
              errorCode != 0 else { return }

        let errorMessage = status["errorMessage"] as? String ?? "Unknown Kia API error"
        let statusCode: Int = extractNumber(from: status["statusCode"]) ?? -1
        let errorType: Int = extractNumber(from: status["errorType"]) ?? -1
        let messageLower = errorMessage.lowercased()

        if statusCode == 1, errorType == 1, errorCode == 1,
           messageLower.contains("valid email") || messageLower.contains("invalid") ||
           messageLower.contains("credential") {
            throw APIError.invalidCredentials("Invalid username or password", apiName: apiName)
        }

        if errorCode == 1005 || errorCode == 1103 {
            throw APIError.invalidVehicleSession(errorMessage, apiName: apiName)
        }

        if errorCode == 1003,
           messageLower.contains("session key") || messageLower.contains("invalid") ||
           messageLower.contains("expired") {
            throw APIError.invalidCredentials("Session Key is either invalid or expired", apiName: apiName)
        }

        if errorCode == 9789 {
            throw APIError.kiaInvalidRequest(
                "Kia API is currently unsupported. " +
                "See https://github.com/schmidtwmark/BetterBlueKit/issues/7 for updates",
                apiName: apiName
            )
        }

        if errorCode == 429 {
            throw APIError.serverError("Rate limited", apiName: apiName)
        }

        if errorCode == 503 {
            throw APIError.serverError("Service unavailable", apiName: apiName)
        }

        throw APIError.logError("Kia API error \(errorCode): \(errorMessage)", code: errorCode, apiName: apiName)
    }
}
