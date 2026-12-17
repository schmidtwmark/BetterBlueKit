//
//  EuropeCCSPClient+Parsing.swift
//  BetterBlueKit
//
//  Shared vehicle-list and vehicle-status parsing for European CCSP clients
//  (Hyundai Europe and Kia Europe). Both backends share the exact same
//  CCS2 / legacy JSON envelopes keyed by `HyEuResponseKeyPathMap`. On
//  `APIClientBase` because Australia sends the same payloads.
//

import Foundation

extension APIClientBase {

    func euParseVehiclesResponse(_ data: Data) throws -> [Vehicle] {
        guard
            let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
            let resMsg = json["resMsg"] as? [String: Any],
            let vehicleArray = resMsg["vehicles"] as? [[String: Any]]
        else {
            throw APIError.logError("Invalid vehicles response", apiName: apiName)
        }

        return vehicleArray.compactMap { vehicleData -> Vehicle? in
            guard let vehicleId = vehicleData["vehicleId"] as? String,
                  let vin = vehicleData["vin"] as? String,
                  let nickname = vehicleData["nickname"] as? String
                    ?? vehicleData["vehicleName"] as? String
            else { return nil }

            let fuelType = Self.parseEuropeFuelType(vehicleData["type"] as? String ?? "")
            let generation = 2
            let ccs2 = Self.parseCCS2Flag(vehicleData["ccuCCS2ProtocolSupport"])
            let marketOptions: VehicleMarketOptions = brand == .kia
                ? .kiaEurope(ccs2Supported: ccs2)
                : .hyundaiEurope(ccs2Supported: ccs2)

            return Vehicle(
                vin: vin,
                regId: vehicleId,
                model: nickname,
                accountId: accountId,
                fuelType: fuelType,
                generation: generation,
                odometer: Distance(length: 0, units: .kilometers),
                marketOptions: marketOptions
            )
        }
    }

    func euParseVehicleStatusResponse(
        _ data: Data,
        _ locationData: Data?,
        for vehicle: Vehicle
    ) throws -> VehicleStatus {
        guard
            let statusJson = try JSONSerialization.jsonObject(with: data) as? [String: Any],
            let resMsg = statusJson["resMsg"] as? [String: Any]
        else {
            throw APIError.logError("Invalid status response", apiName: apiName)
        }

        var parkData: [String: Any] = [:]
        if let locationData {
            do {
                let parkJson = try JSONSerialization.jsonObject(with: locationData, options: []) as? [String: Any]
                parkData = parkJson?["resMsg"] as? [String: Any] ?? [:]
            } catch {
                BBLogger.warning(.api, "Failed to parse park data: \(error.localizedDescription)")
            }
        }

        let ccs2 = vehicle.marketOptions?.ccs2Supported ?? false
        let pathMap = HyEuResponseKeyPathMap(profile: ccs2 ? .ccs2 : .legacy)
        guard let vehicleData = getChildFromJson(from: resMsg, key: pathMap[.vehicleState]) else {
            throw APIError.logError("Invalid status response: missing vehicle state", apiName: apiName)
        }

        let syncDate = parseSyncDate(from: resMsg, pathMap: pathMap)
        let odoUnit: Int = extractNumber(from: getAnyFromJson(from: vehicleData, key: pathMap[.odoUnit])) ?? 1
        let odo = Distance(
            length: getDoubleFromJson(from: vehicleData, key: pathMap[.odo]),
            units: Distance.Units(odoUnit)
        )
        let battery12V: Int? = extractNumber(from: getAnyFromJson(from: vehicleData, key: pathMap[.battery12v]))

        return VehicleStatus(
            vin: vehicle.vin,
            gasRange: parseGasRange(from: vehicleData, pathMap: pathMap, vehicle: vehicle),
            evStatus: vehicle.fuelType.hasElectricCapability
                ? parseEVStatus(from: vehicleData, pathMap: pathMap) : nil,
            location: parseLocation(from: vehicleData, park: parkData, pathMap: pathMap),
            lockStatus: parseLockStatus(from: vehicleData, pathMap: pathMap),
            climateStatus: parseClimateStatus(from: vehicleData, pathMap: pathMap),
            odometer: odo,
            syncDate: syncDate,
            battery12V: battery12V,
            doorOpen: parseDoorOpen(from: vehicleData, pathMap: pathMap),
            trunkOpen: getBoolFromJson(from: vehicleData, key: pathMap[.trunk]),
            hoodOpen: getBoolFromJson(from: vehicleData, key: pathMap[.hood]),
            tirePressureWarning: parseTirePressure(from: vehicleData, pathMap: pathMap),
            engineOn: getBoolFromJson(from: vehicleData, key: pathMap[.engineOn])
        )
    }

    /// Fuel-kind code from the EU vehicle list: "GN"/"EV"/"PHEV"/"HV"/"PE"
    /// (per hyundai_kia_connect_api). Plain hybrids fall to .gas since the
    /// model has no HEV case.
    static func parseEuropeFuelType(_ code: String) -> FuelType {
        switch code {
        case "E", "EV": .electric
        case "P", "PE", "PHEV": .phev
        default: .gas
        }
    }

    // MARK: - Sub-parsers

    private func parseSyncDate(from resMsg: [String: Any], pathMap: HyEuResponseKeyPathMap) -> Date? {
        BluelinkDateParser.parseStatusTimestamp(getAnyFromJson(from: resMsg, key: pathMap[.syncDate]))
    }

    private func parseGasRange(
        from vehicleState: [String: Any],
        pathMap: HyEuResponseKeyPathMap,
        vehicle: Vehicle
    ) -> VehicleStatus.FuelRange? {
        // Pure EV CCS2 payloads still carry `"FuelLevel": 0` alongside
        // `DTE.Total`. Never emit a gas range for pure EVs, or the host's
        // fuel-type self-healer will reclassify them as PHEVs.
        guard vehicle.fuelType != .electric else { return nil }
        guard let fuelLevelRaw = getAnyFromJson(from: vehicleState, key: pathMap[.fuelLevel]),
              let fuelLevel: Double = extractNumber(from: fuelLevelRaw) else {
            return nil
        }

        let rangeValue: Double
        let rangeUnit: Int
        if pathMap.apiProfile == .ccs2 {
            if let iceRaw = getAnyFromJson(from: vehicleState, key: pathMap[.rangeGas]),
               let iceRange: Double = extractNumber(from: iceRaw) {
                rangeValue = iceRange
            } else if let totalRaw = getAnyFromJson(from: vehicleState, key: pathMap[.rangeTotal]),
                      let totalRange: Double = extractNumber(from: totalRaw) {
                rangeValue = totalRange
            } else {
                return nil
            }
            rangeUnit = extractNumber(from: getAnyFromJson(from: vehicleState, key: pathMap[.rangeUnit])) ?? 1
        } else {
            if let gasRaw = getAnyFromJson(from: vehicleState, key: pathMap[.rangeGas]),
               let gasRange: Double = extractNumber(from: gasRaw) {
                rangeValue = gasRange
                rangeUnit = extractNumber(from: getAnyFromJson(from: vehicleState, key: pathMap[.rangeGasUnit])) ?? 1
            } else if let fallbackRaw = getAnyFromJson(from: vehicleState, key: pathMap[.rangeGasFallback]),
                      let fallbackRange: Double = extractNumber(from: fallbackRaw) {
                rangeValue = fallbackRange
                rangeUnit = extractNumber(from: getAnyFromJson(from: vehicleState, key: pathMap[.rangeGasFallbackUnit])) ?? 1
            } else {
                return nil
            }
        }

        return VehicleStatus.FuelRange(
            range: Distance(length: rangeValue, units: Distance.Units(rangeUnit)),
            percentage: fuelLevel
        )
    }

    private func parseEVStatus(
        from vehicleState: [String: Any],
        pathMap: HyEuResponseKeyPathMap
    ) -> VehicleStatus.EVStatus? {
        let batterySOC = getDoubleFromJson(from: vehicleState, key: pathMap[.soc])
        let remainChargeTime = getDoubleFromJson(from: vehicleState, key: pathMap[.chargeTime])
        let plugCode: Int = extractNumber(from: getAnyFromJson(from: vehicleState, key: pathMap[.pluggedIn])) ?? 0
        // CCS2 PHEVs carry separate `DTE.EV`, `DTE.ICE`, and `DTE.Total`; pure
        // EVs omit `DTE.EV` and only report `DTE.Total`. Prefer `DTE.EV` when
        // present so a depleted PHEV (DTE.EV == 0) does not show its gas range
        // as EV range (BetterBlue#139).
        let estimatedRange: Double
        if pathMap.apiProfile == .ccs2,
           let evRangeRaw = getAnyFromJson(from: vehicleState, key: pathMap[.rangeEV]),
           let evRange: Double = extractNumber(from: evRangeRaw) {
            estimatedRange = evRange
        } else {
            estimatedRange = getDoubleFromJson(from: vehicleState, key: pathMap[.rangeTotal])
        }
        let driveUnit: Int = extractNumber(from: getAnyFromJson(from: vehicleState, key: pathMap[.rangeUnit])) ?? 1
        var targetAC: Double?
        var targetDC: Double?
        let isCharging: Bool
        if pathMap.apiProfile == .ccs2 {
            targetAC = extractNumber(from: getAnyFromJson(from: vehicleState, key: pathMap[.targetAC]))
            targetDC = extractNumber(from: getAnyFromJson(from: vehicleState, key: pathMap[.targetDC]))
            isCharging = getAnyFromJson(from: vehicleState, key: pathMap[.isCharging]) == nil
                ? remainChargeTime > 0
                : getBoolFromJson(from: vehicleState, key: pathMap[.isCharging])
        } else {
            let targetSocList = getAnyFromJson(from: vehicleState, key: pathMap[.targetSocList]) as? [[String: Any]] ?? []
            for target in targetSocList {
                if let plug: Int = extractNumber(from: target["plugType"]),
                   let soc: Double = extractNumber(from: target["targetSOClevel"]) {
                    if plug == 1 {
                        targetAC = soc
                    } else if plug == 0 {
                        targetDC = soc
                    }
                }
            }
            isCharging = getBoolFromJson(from: vehicleState, key: pathMap[.isCharging])
        }
        let chargePower = max(
            getDoubleFromJson(from: vehicleState, key: pathMap[.chargePowerStd]),
            getDoubleFromJson(from: vehicleState, key: pathMap[.chargePowerFst])
        )

        var status = VehicleStatus.EVStatus(
            charging: isCharging,
            chargeSpeed: isCharging ? max(0, chargePower) : 0,
            evRange: VehicleStatus.FuelRange(
                range: Distance(length: estimatedRange, units: Distance.Units(driveUnit)),
                percentage: batterySOC
            ),
            plugType: pathMap.apiProfile == .legacy ? .init(fromBatteryPlugin: plugCode) : .unplugged,
            chargeTime: .seconds(60 * remainChargeTime),
            targetSocAC: targetAC,
            targetSocDC: targetDC
        )
        if pathMap.apiProfile == .ccs2 {
            status.connectorPluggedIn = plugCode != 0
        }
        return status
    }

    private func parseDoorOpen(
        from vehicleState: [String: Any],
        pathMap: HyEuResponseKeyPathMap
    ) -> VehicleStatus.DoorStatus? {
        guard getAnyFromJson(from: vehicleState, key: pathMap[.doorFrontLeft]) != nil else {
            return nil
        }
        return VehicleStatus.DoorStatus(
            frontLeft: getBoolFromJson(from: vehicleState, key: pathMap[.doorFrontLeft]),
            frontRight: getBoolFromJson(from: vehicleState, key: pathMap[.doorFrontRight]),
            backLeft: getBoolFromJson(from: vehicleState, key: pathMap[.doorRearLeft]),
            backRight: getBoolFromJson(from: vehicleState, key: pathMap[.doorRearRight])
        )
    }

    private func parseLockStatus(
        from vehicleState: [String: Any],
        pathMap: HyEuResponseKeyPathMap
    ) -> VehicleStatus.LockStatus {
        if pathMap.apiProfile == .legacy {
            guard getAnyFromJson(from: vehicleState, key: pathMap[.lockStatus]) != nil else {
                return .unknown
            }
            return VehicleStatus.LockStatus(
                locked: getBoolFromJson(from: vehicleState, key: pathMap[.lockStatus])
            )
        }

        let lockKeys: [HyEuResponseKeys] = [.lock1L, .lock1R, .lock2L, .lock2R]
        let presentLocks: [Bool] = lockKeys.compactMap { key in
            guard getAnyFromJson(from: vehicleState, key: pathMap[key]) != nil else { return nil }
            return getBoolFromJson(from: vehicleState, key: pathMap[key], inverted: true)
        }
        guard !presentLocks.isEmpty else { return .unknown }
        return VehicleStatus.LockStatus(locked: presentLocks.allSatisfy { $0 })
    }

    private func parseClimateStatus(
        from vehicleState: [String: Any],
        pathMap: HyEuResponseKeyPathMap
    ) -> VehicleStatus.ClimateStatus {
        let rawTemp = getAnyFromJson(from: vehicleState, key: pathMap[.airTemp])
        let tempString: String? = (rawTemp as? String)
            ?? (extractNumber(from: rawTemp) as Double?).map { String($0) }
        let temp = Temperature(
            units: extractNumber(from: getAnyFromJson(from: vehicleState, key: pathMap[.tempUnit])) ?? 0,
            value: tempString
        )

        let airConOn: Bool
        if pathMap.apiProfile == .legacy {
            airConOn = getBoolFromJson(from: vehicleState, key: pathMap[.airControlOn])
        } else {
            airConOn = (extractNumber(from: getAnyFromJson(from: vehicleState, key: pathMap[.airconSpeed])) ?? 0) > 0
        }

        return VehicleStatus.ClimateStatus(
            defrostOn: getBoolFromJson(from: vehicleState, key: pathMap[.defrostOn]),
            airControlOn: airConOn,
            steeringWheelHeatingOn: getBoolFromJson(from: vehicleState, key: pathMap[.steeringWheelHeatOn]),
            temperature: temp
        )
    }

    private func parseLocation(
        from vehicleState: [String: Any],
        park: [String: Any],
        pathMap: HyEuResponseKeyPathMap
    ) -> VehicleStatus.Location {
        let berlinTimeZone = TimeZone(identifier: "Europe/Berlin")
        let locationTimeZone = pathMap.apiProfile == .legacy ? berlinTimeZone : TimeZone.gmt
        let locationDate = BluelinkDateParser.parse(
            getAnyFromJson(from: vehicleState, key: pathMap[.locationDate]) as? String,
            timeZone: locationTimeZone
        )
        // `/location/park` returns Central European wall-clock time on EU servers.
        let parkDate = BluelinkDateParser.parse(
            getAnyFromJson(from: park, key: pathMap[.parkDate]) as? String,
            timeZone: berlinTimeZone
        )

        let parkLocation = VehicleStatus.Location(
            latitude: getDoubleFromJson(from: park, key: pathMap[.parkLat]),
            longitude: getDoubleFromJson(from: park, key: pathMap[.parkLon])
        )
        let statusLocation = VehicleStatus.Location(
            latitude: getDoubleFromJson(from: vehicleState, key: pathMap[.locationLat]),
            longitude: getDoubleFromJson(from: vehicleState, key: pathMap[.locationLon])
        )

        if let parkDate, let locationDate, locationDate.compare(parkDate).rawValue <= 0,
           parkLocation.hasCoordinates {
            return parkLocation
        }
        if parkDate != nil, locationDate == nil, parkLocation.hasCoordinates {
            return parkLocation
        }
        if statusLocation.hasCoordinates {
            return statusLocation
        }
        return parkLocation.hasCoordinates ? parkLocation : statusLocation
    }

    private func parseTirePressure(
        from vehicleState: [String: Any],
        pathMap: HyEuResponseKeyPathMap
    ) -> VehicleStatus.TirePressureWarning? {
        guard let all = getAnyFromJson(from: vehicleState, key: pathMap[.tpmsStatus]) else {
            return nil
        }
        return VehicleStatus.TirePressureWarning(
            frontLeft: getBoolFromJson(from: vehicleState, key: pathMap[.tpmsFrontLeft]),
            frontRight: getBoolFromJson(from: vehicleState, key: pathMap[.tpmsFrontRight]),
            rearLeft: getBoolFromJson(from: vehicleState, key: pathMap[.tpmsRearLeft]),
            rearRight: getBoolFromJson(from: vehicleState, key: pathMap[.tpmsRearRight]),
            all: (extractNumber(from: all) ?? 0) != 0
        )
    }

    // MARK: - JSON Traversal Helpers

    func getBoolFromJson(from data: [String: Any], key keyString: String?, inverted: Bool = false) -> Bool {
        guard let keyString, !keyString.isEmpty else { return false }
        switch getAnyFromJson(from: data, key: keyString) {
        case let value as Bool:
            return inverted ? !value : value
        case let value as Int:
            return inverted ? value == 0 : value != 0
        case let value as String:
            let lower = value.lowercased()
            if inverted {
                return lower == "false" || lower == "0" || lower == "no"
            } else {
                if let intVal = Int(lower) { return intVal != 0 }
                return lower == "true" || lower == "yes"
            }
        default:
            return false
        }
    }

    func getDoubleFromJson(from data: [String: Any], key keyString: String?) -> Double {
        guard let keyString, !keyString.isEmpty else { return 0 }
        return extractNumber(from: getAnyFromJson(from: data, key: keyString)) ?? 0
    }

    func getChildFromJson(from data: [String: Any], key keyString: String?) -> [String: Any]? {
        guard let keyString, !keyString.isEmpty else { return data }
        var current = data
        for key in keyString.split(separator: ".") {
            guard let value = current[String(key)] as? [String: Any] else {
                return nil
            }
            current = value
        }
        return current
    }

    func getAnyFromJson(from data: [String: Any], key keyString: String?) -> Any? {
        guard let keyString, !keyString.isEmpty else { return nil }

        var current: Any = data

        for key in keyString.split(separator: ".") {
            let keyStr = String(key)

            if let dict = current as? [String: Any] {
                guard let next = dict[keyStr] else { return nil }
                current = next
            } else if let array = current as? [Any] {
                guard let index = Int(keyStr), array.indices.contains(index) else { return nil }
                current = array[index]
            } else {
                return nil
            }
        }

        return current
    }
}
