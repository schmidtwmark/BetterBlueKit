//
//  HyundaiIndiaAPIClient+Commands.swift
//  BetterBlueKit
//
//  Command endpoints and payloads for Hyundai and Kia India.
//

import Foundation

extension HyundaiIndiaAPIClient {

    struct CommandRequest {
        let version: String
        let path: String
        let body: [String: Any]
        /// Sent with the PIN-derived control token instead of the access token.
        let needsControlToken: Bool
    }

    /// The longest remote start the India backend accepts, in minutes.
    static let maximumClimateMinutes = 10

    func commandRequest(for command: VehicleCommand) throws -> CommandRequest {
        switch command {
        case .lock:
            return doorRequest(action: "close")
        case .unlock:
            return doorRequest(action: "open")
        case .startClimate(let options):
            return try startClimateRequest(options)
        case .stopClimate:
            // Start is a v1 access-token call but stop is v2 and needs the
            // PIN, per KiaUvoApiIN.
            return CommandRequest(
                version: "v2", path: "control/engine", body: ["action": "stop"], needsControlToken: true
            )
        case .startCharge, .stopCharge, .setTargetSOC, .setChargingSchedule:
            throw APIError.featureNotSupported("Charging controls aren't supported in India yet.", apiName: apiName)
        }
    }

    private func doorRequest(action: String) -> CommandRequest {
        CommandRequest(
            version: "v1",
            path: "control/door",
            body: ["action": action, "deviceId": configuration.deviceId ?? ""],
            needsControlToken: false
        )
    }

    /// Starts the engine with climate on. India's payload has no fields for
    /// seat or steering-wheel heating, so those options aren't sent.
    private func startClimateRequest(_ options: ClimateOptions) throws -> CommandRequest {
        guard (1...Self.maximumClimateMinutes).contains(options.duration) else {
            throw APIError.featureNotSupported(
                "Remote start in India runs for 1 to \(Self.maximumClimateMinutes) minutes. Shorten the climate duration.",
                apiName: apiName
            )
        }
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
                    "heating1": options.rearDefrostEnabled ? 1 : 0,
                    "igniOnDuration": options.duration
                ],
                "tempCode": Temperature.encodeAirTempToHEX(celsiusValue: celsius),
                "unit": "C"
            ],
            needsControlToken: false
        )
    }
}
