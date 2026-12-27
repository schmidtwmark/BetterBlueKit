//
//  HyundaiJapanAPIClient+Commands.swift
//  BetterBlueKit
//
//  Command endpoints and payloads for Hyundai Japan.
//

import Foundation

extension HyundaiJapanAPIClient {

    /// Every car takes the CCS2 endpoints with the control token, whatever
    /// its protocol flag. Charge limits are sent separately.
    func commandRequest(for command: VehicleCommand, profile: HyundaiJapanProfile) throws -> CommandRequest {
        var (path, body) = commandPathAndBody(for: command, ccs2: true)
        if case .startClimate(let options) = command {
            body = try climateBody(for: options, profile: profile)
        }
        return CommandRequest(version: "v2", path: path, body: body, needsControlToken: true)
    }

    /// The climate-start body the Japan app builds. It names only what the
    /// car's profile says it has.
    private func climateBody(for options: ClimateOptions, profile: HyundaiJapanProfile) throws -> [String: Any] {
        guard let type = profile.hvacTempType, [1, 2, 4].contains(type),
              let scale = profile.temperatureScale(hvacTempType: type) else {
            throw APIError.featureNotSupported(
                "This car doesn't say which climate temperatures it takes.", apiName: apiName
            )
        }
        // The app offers one temperature range for every region, so a setpoint
        // outside this car's range is clamped into it rather than rejected.
        let celsius = Temperature.hvacConvert(
            options.temperature.value, from: options.temperature.units, to: .celsius
        )
        let setpoint = min(max(Temperature.snapToHalfDegreeCelsius(celsius), scale.minimum), scale.maximum)

        var body: [String: Any] = [
            "command": "start",
            "hvacTemp": String(setpoint),
            "hvacTempType": type,
            "tempUnit": "C",
            "windshieldFrontDefogState": options.defrost
        ]
        if profile.allowsIgnitionDuration {
            // Clamped for the same reason: the car takes 1 to 10 minutes.
            body["ignitionDuration"] = min(max(options.duration, 1), 10)
        }
        try addSeats(to: &body, options: options, profile: profile)
        addHeaters(to: &body, options: options, profile: profile)
        return body
    }

    /// Maps the physical front seats onto driver and passenger.
    private func addSeats(
        to body: inout [String: Any], options: ClimateOptions, profile: HyundaiJapanProfile
    ) throws {
        let requested = [
            convertSeatSetting(options.frontLeftSeat, options.frontLeftVentilationEnabled),
            convertSeatSetting(options.frontRightSeat, options.frontRightVentilationEnabled),
            convertSeatSetting(options.rearLeftSeat, options.rearLeftVentilationEnabled),
            convertSeatSetting(options.rearRightSeat, options.rearRightVentilationEnabled)
        ]
        guard requested.contains(where: { $0 != 0 }) else { return }
        guard let location = profile.drvSeatLoc else {
            throw APIError.featureNotSupported("This car's seat climate isn't known.", apiName: apiName)
        }
        let driver = (capability: "drvSeatHeat", field: "drvSeatClimateState")
        let passenger = (capability: "astSeatHeat", field: "psgSeatClimateState")
        let seats = [
            location == "L" ? driver : passenger,
            location == "L" ? passenger : driver,
            (capability: "rlSeatHeat", field: "rlSeatClimateState"),
            (capability: "rrSeatHeat", field: "rrSeatClimateState")
        ]
        var info: [String: Int] = [:]
        for (value, seat) in zip(requested, seats) where value != 0 {
            guard let capability = profile.seatHeaterVent[seat.capability], (1...6).contains(capability) else {
                throw APIError.featureNotSupported(
                    "This car can't heat or cool one of the chosen seats.", apiName: apiName
                )
            }
            info[seat.field] = value
        }
        body["drvSeatLoc"] = location
        body["seatClimateInfo"] = info
    }

    /// Cars with separate heaters take a key per heater; the others fold the
    /// rear window/mirrors and steering wheel into `heating1`.
    private func addHeaters(
        to body: inout [String: Any], options: ClimateOptions, profile: HyundaiJapanProfile
    ) {
        let mirrors = options.rearDefrostEnabled
        if let steps = profile.steeringWheelHeatSteps {
            body["heating1"] = NSNull()
            body["sideRearMirrorHeating"] = mirrors ? 1 : 0
            body["strgWhlHeating"] = min(max(options.steeringWheel, 0), steps)
            return
        }
        // 0 off, 1 both, 2 rear window and mirrors, 3 steering wheel.
        body["heating1"] = switch (mirrors, options.steeringWheel != 0) {
        case (true, true): 1
        case (true, false): 2
        case (false, true): 3
        case (false, false): 0
        }
    }

    // MARK: - Charge limits

    func validateChargeLimits(acLevel: Int, dcLevel: Int) throws {
        let allowed = stride(from: 50, through: 100, by: 10)
        guard allowed.contains(acLevel), allowed.contains(dcLevel) else {
            throw APIError.logError("Charge limits must be 50% to 100% in steps of 10.", apiName: apiName)
        }
    }

    /// `current` is the `charge/target` answer. Plug type 0 is DC; AC is 1 or
    /// 2 depending on the car.
    func chargeLimitBody(acLevel: Int, dcLevel: Int, current: Data) throws -> [String: Any] {
        let targets = try resMsg(in: current)["targetSOClist"] as? [[String: Any]] ?? []
        let plugTypes: [Int] = targets.compactMap { extractNumber(from: $0["plugType"]) }
        let acTypes = plugTypes.filter { $0 == 1 || $0 == 2 }
        guard plugTypes.contains(0), acTypes.count == 1 else {
            throw APIError.logError("The server didn't say which charge limits this car has.", apiName: apiName)
        }
        return ["targetSOClist": [
            ["plugType": 0, "targetSOClevel": dcLevel],
            ["plugType": acTypes[0], "targetSOClevel": acLevel]
        ]]
    }
}
