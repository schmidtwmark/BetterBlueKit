//
//  HyundaiAustraliaAPIClient+Commands.swift
//  BetterBlueKit
//
//  Command endpoints and payloads for the Australia and New Zealand client.
//

import Foundation

extension HyundaiAustraliaAPIClient {

    /// Lowest setpoint of the older cars' temperature scale, where `tempCode`
    /// counts half degrees up from here. Europe and India count from 14°C.
    static let temperatureScaleBase = 17.0
    private static let temperatureScaleSteps = 20

    static func temperatureCode(celsius: Double) -> String {
        let index = Int(((celsius - temperatureScaleBase) * 2).rounded())
        return String(format: "%02XH", max(0, min(temperatureScaleSteps - 1, index)))
    }

    func commandRequest(for command: VehicleCommand, vehicle: Vehicle) -> CommandRequest {
        let ccs2 = vehicle.marketOptions?.ccs2Supported == true
        var (path, body) = commandPathAndBody(for: command, ccs2: ccs2, drvSeatLoc: "R")
        if !ccs2, case .startClimate(let options) = command {
            body["tempCode"] = Self.temperatureCode(celsius: Self.celsius(options.temperature))
        }
        // Charge limits are a v1 access-token call on every car.
        var isChargeLimit = false
        if case .setTargetSOC = command { isChargeLimit = true }
        let usesControlToken = ccs2 && !isChargeLimit
        return CommandRequest(
            version: usesControlToken ? "v2" : "v1", path: path, body: body, needsControlToken: usesControlToken
        )
    }

    /// Remote start/stop for petrol and diesel CCS2 cars; nil for anything the
    /// engine endpoint doesn't cover.
    func engineRequest(for command: VehicleCommand, vehicle: Vehicle) -> CommandRequest? {
        guard vehicle.marketOptions?.ccs2Supported == true, vehicle.fuelType == .gas else { return nil }
        let body: [String: Any]
        switch command {
        case .startClimate(let options):
            body = [
                "command": "start",
                "ignitionDuration": options.duration,
                "hvacCtrl": 1,
                "hvacTempType": 1,
                // Unlike the climate endpoint, this one takes a string.
                "hvacTemp": String(Self.celsius(options.temperature)),
                "tempUnit": "C",
                "windshieldFrontDefogState": options.defrost,
                "drvSeatLoc": "R"
            ]
        case .stopClimate:
            body = ["command": "stop"]
        default:
            return nil
        }
        return CommandRequest(version: "v2", path: "ccs2/control/engine", body: body, needsControlToken: true)
    }

    private static func celsius(_ temperature: Temperature) -> Double {
        Temperature.hvacConvert(temperature.value, from: temperature.units, to: .celsius)
    }
}
