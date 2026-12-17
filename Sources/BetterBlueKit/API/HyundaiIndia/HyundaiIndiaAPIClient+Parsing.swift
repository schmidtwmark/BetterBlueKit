//
//  HyundaiIndiaAPIClient+Parsing.swift
//  BetterBlueKit
//
//  Response parsing for Hyundai and Kia India. Unlike Europe, the status fields sit
//  directly in `resMsg`, and the odometer comes from the maintenance endpoint.
//

import Foundation

extension HyundaiIndiaAPIClient {

    // MARK: - Login

    func parseAuthorizationCode(_ data: Data) throws -> String {
        let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        if let redirect = json?["redirectUrl"] as? String,
           let code = URLComponents(string: redirect)?.queryItems?.first(where: { $0.name == "code" })?.value,
           !code.isEmpty {
            return code
        }
        // `{"step": 5, "upgrade": false}` instead of a redirect means the
        // account has something to finish first (hyundai_kia_connect_api#1271).
        // The password was accepted, so don't report it as wrong.
        if let step: Int = extractNumber(from: json?["step"]) {
            throw APIError.logError(signInStepMessage(step), apiName: apiName)
        }
        throw APIError.invalidCredentials(apiName: apiName)
    }

    /// What each `step` asks for, from the `toStep` routing in the sign-in
    /// page's own script (`/web/v1/user`): 0 and 4 open the agreements,
    /// 5 `/newpassword`, 9 `/account-block`.
    private func signInStepMessage(_ step: Int) -> String {
        let action = switch step {
        case 0, 4: "\(brand.displayName) needs you to accept its updated terms."
        case 5: "\(brand.displayName) needs you to change your password."
        case 9: "\(brand.displayName) has blocked this account."
        default: "\(brand.displayName) needs an extra sign-in step (step \(step))."
        }
        return "\(action) Sort this out in the official app, then sign in here again."
    }

    func parseAuthToken(_ data: Data) throws -> AuthToken {
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let accessToken = json["access_token"] as? String else {
            throw APIError.invalidCredentials("Sign-in returned no access token", apiName: apiName)
        }
        let lifetime: Double = extractNumber(from: json["expires_in"]) ?? 3600
        return AuthToken(
            accessToken: accessToken,
            refreshToken: json["refresh_token"] as? String ?? configuration.refreshToken ?? "",
            expiresAt: Date().addingTimeInterval(lifetime)
        )
    }

    // MARK: - Vehicles

    package func parseVehiclesResponse(_ data: Data) throws -> [Vehicle] {
        guard let entries = try resMsg(in: data)["vehicles"] as? [[String: Any]] else {
            throw APIError.logError("Invalid vehicles response", apiName: apiName)
        }
        return entries.compactMap { entry in
            guard let vehicleId = entry["vehicleId"] as? String,
                  let vin = entry["vin"] as? String else { return nil }
            let names = [entry["nickname"], entry["vehicleName"]].compactMap { $0 as? String }
            let fuelType: FuelType = switch entry["type"] as? String {
            case "EV": .electric
            case "PHEV", "PE": .phev
            default: .gas
            }
            return Vehicle(
                vin: vin,
                regId: vehicleId,
                model: names.first { !$0.isEmpty } ?? brand.displayName,
                accountId: accountId,
                fuelType: fuelType,
                generation: 2,
                odometer: Distance(length: 0, units: .kilometers),
                marketOptions: marketOptions(entry),
                modelYear: extractNumber(from: entry["year"])
            )
        }
    }

    /// Reuses Europe's cases for their CCS2 flag, the only thing read from
    /// them. The app persists this enum to iCloud, so a new case would be a
    /// schema change.
    private func marketOptions(_ entry: [String: Any]) -> VehicleMarketOptions {
        let ccs2 = Self.parseCCS2Flag(entry["ccuCCS2ProtocolSupport"])
        return brand == .kia ? .kiaEurope(ccs2Supported: ccs2) : .hyundaiEurope(ccs2Supported: ccs2)
    }

    // MARK: - Status

    package func parseVehicleStatusResponse(
        _ data: Data,
        location: Data? = nil,
        maintenance: Data? = nil,
        for vehicle: Vehicle
    ) throws -> VehicleStatus {
        let state = try resMsg(in: data)
        // An empty or unrecognized payload must not be shown as a closed,
        // switched-off car.
        guard state["doorLock"] != nil || state["engine"] != nil else {
            throw APIError.logError("Invalid status response: missing vehicle state", apiName: apiName)
        }
        let airTemp = state["airTemp"] as? [String: Any]
        let battery = state["battery"] as? [String: Any]

        return VehicleStatus(
            vin: vehicle.vin,
            gasRange: parseGasRange(state, vehicle: vehicle),
            location: parseLocation(location),
            lockStatus: .init(locked: Self.flag(state["doorLock"])),
            climateStatus: .init(
                defrostOn: Self.flag(state["defrost"]) ?? false,
                airControlOn: Self.flag(state["airCtrlOn"]) ?? false,
                // 0 and 2 both mean off here, so only 1 counts.
                steeringWheelHeatingOn: extractNumber(from: state["steerWheelHeat"]) == 1,
                temperature: Temperature(
                    units: extractNumber(from: airTemp?["unit"]), value: airTemp?["value"] as? String
                )
            ),
            odometer: parseOdometer(maintenance),
            syncDate: BluelinkDateParser.parse(
                state["time"] as? String, timeZone: TimeZone(identifier: "Asia/Kolkata")
            ),
            battery12V: extractNumber(from: battery?["batSoc"]),
            doorOpen: parseDoors(state),
            trunkOpen: Self.flag(state["trunkOpen"]),
            hoodOpen: Self.flag(state["hoodOpen"]),
            tirePressureWarning: parseTirePressure(state),
            engineOn: Self.flag(state["engine"]),
            accessoryOn: Self.flag(state["acc"]),
            transmissionCondition: Self.flag(state["transCond"]),
            sleepMode: Self.flag(state["sleepModeCheck"]),
            washerFluidLow: Self.flag(state["washerFluidStatus"])
        )
    }

    private func parseGasRange(_ state: [String: Any], vehicle: Vehicle) -> VehicleStatus.FuelRange? {
        // The app reclassifies an EV that reports a gas range as a PHEV.
        guard vehicle.fuelType != .electric,
              let fuelLevel: Double = extractNumber(from: state["fuelLevel"]),
              let dte = state["dte"] as? [String: Any],
              let range: Double = extractNumber(from: dte["value"]) else { return nil }
        // 2 and 3 are miles; anything else is kilometers.
        let unit: Int = extractNumber(from: dte["unit"]) ?? 1
        return .init(
            range: Distance(length: range, units: [2, 3].contains(unit) ? .miles : .kilometers),
            percentage: fuelLevel
        )
    }

    private func parseLocation(_ data: Data?) -> VehicleStatus.Location {
        guard let data,
              let coord = (try? resMsg(in: data))?["coord"] as? [String: Any],
              let latitude: Double = extractNumber(from: coord["lat"]),
              let longitude: Double = extractNumber(from: coord["lon"]) else {
            return .init(latitude: 0, longitude: 0)
        }
        return .init(latitude: latitude, longitude: longitude)
    }

    private func parseOdometer(_ data: Data?) -> Distance? {
        guard let data,
              let odometer: Double = extractNumber(from: (try? resMsg(in: data))?["odometer"]),
              odometer > 0 else { return nil }
        return Distance(length: odometer, units: .kilometers)
    }

    private func parseDoors(_ state: [String: Any]) -> VehicleStatus.DoorStatus? {
        guard let doors = state["doorOpen"] as? [String: Any] else { return nil }
        return .init(
            frontLeft: Self.flag(doors["frontLeft"]) ?? false,
            frontRight: Self.flag(doors["frontRight"]) ?? false,
            backLeft: Self.flag(doors["backLeft"]) ?? false,
            backRight: Self.flag(doors["backRight"]) ?? false
        )
    }

    private func parseTirePressure(_ state: [String: Any]) -> VehicleStatus.TirePressureWarning? {
        guard let lamps = state["tirePressureLamp"] as? [String: Any] else { return nil }
        return .init(
            frontLeft: Self.flag(lamps["tirePressureLampFL"]) ?? false,
            frontRight: Self.flag(lamps["tirePressureLampFR"]) ?? false,
            rearLeft: Self.flag(lamps["tirePressureLampRL"]) ?? false,
            rearRight: Self.flag(lamps["tirePressureLampRR"]) ?? false,
            all: Self.flag(lamps["tirePressureLampAll"]) ?? false
        )
    }

    // MARK: - Helpers

    private func resMsg(in data: Data) throws -> [String: Any] {
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let resMsg = json["resMsg"] as? [String: Any] else {
            throw APIError.logError("Unexpected response from the India backend", apiName: apiName)
        }
        return resMsg
    }

    /// The API mixes `true`/`false` with `0`/`1` for flags.
    private static func flag(_ value: Any?) -> Bool? {
        if let value, isJSONBooleanValue(value) { return value as? Bool }
        let number: Int? = extractNumber(from: value)
        return number.map { $0 != 0 }
    }
}
