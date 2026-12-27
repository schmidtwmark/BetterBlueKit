//
//  HyundaiChinaAPIClient+Commands.swift
//  BetterBlueKit
//
//  Command endpoints and payloads for Hyundai and Kia China.
//

import Foundation

extension HyundaiChinaAPIClient {

    /// The reference sends this on the door and climate-stop calls only.
    private static let legacyProtocolHeader = ["ccuCCS2ProtocolSupport": "0"]

    func commandRequest(for command: VehicleCommand) throws -> CommandRequest {
        switch command {
        case .lock, .unlock:
            return sharedRequest(for: command, headers: Self.legacyProtocolHeader)
        case .startCharge, .stopCharge, .setTargetSOC:
            return sharedRequest(for: command)
        case .startClimate(let options):
            return startClimateRequest(options)
        case .stopClimate:
            // Start is a v1 access-token call but stop is v2 and needs the PIN.
            return CommandRequest(
                version: "v2", path: "control/engine", body: ["action": "stop"], needsControlToken: true,
                headers: Self.legacyProtocolHeader
            )
        case .setChargingSchedule:
            throw APIError.featureNotSupported("Charging schedules aren't supported in China yet.", apiName: apiName)
        }
    }

    /// Commands China takes in Europe's older-car shape.
    private func sharedRequest(for command: VehicleCommand, headers: [String: String] = [:]) -> CommandRequest {
        let (path, body) = commandPathAndBody(for: command, ccs2: false)
        return CommandRequest(version: "v1", path: path, body: body, needsControlToken: false, headers: headers)
    }

    /// Climate runs on the engine endpoint. The payload has no fields for
    /// duration or seat heating, so those aren't sent. `heating1` carries the
    /// steering wheel and rear window together, as in the other regions; its
    /// values are unverified on a China car.
    private func startClimateRequest(_ options: ClimateOptions) -> CommandRequest {
        let celsius = Temperature.hvacConvert(
            options.temperature.value, from: options.temperature.units, to: .celsius
        )
        return CommandRequest(
            version: "v1",
            path: "control/engine",
            body: [
                "action": "start",
                "hvacType": 1,
                "options": [
                    "defrost": options.defrost,
                    "heating1": options.heatValue
                ],
                "tempCode": Temperature.encodeAirTempToHEX(celsiusValue: celsius),
                "unit": "C"
            ],
            needsControlToken: false
        )
    }
}
