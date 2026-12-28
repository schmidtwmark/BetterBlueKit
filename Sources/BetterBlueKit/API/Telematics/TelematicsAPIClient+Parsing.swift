//
//  TelematicsAPIClient+Parsing.swift
//  BetterBlueKit
//
//  Maps telematics-backend `/v1/state` JSON (projections + full state tree)
//  into BetterBlueKit's `VehicleStatus`.
//

import Foundation

enum TelematicsStateParser {

    static func parse(data: Data, vin: String, apiName: String) throws -> VehicleStatus {
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw APIError.logError("Invalid state response", apiName: apiName)
        }
        if let message = json["error"] as? String, !message.isEmpty {
            throw APIError(message: message, apiName: apiName)
        }
        guard let projections = json["projections"] as? [String: Any] else {
            throw APIError.logError("Invalid state response", apiName: apiName)
        }
        let state = json["state"]

        func projection(_ key: String) -> Any? {
            clean(projections[key])
        }

        func stateValue(_ path: String) -> Any? {
            clean(value(at: path, in: state))
        }

        func doubleValue(_ value: Any?) -> Double? {
            guard let value = clean(value) else { return nil }
            if let bool = value as? Bool {
                return bool ? 1 : 0
            }
            return extractNumber(from: value)
        }

        func intValue(_ value: Any?) -> Int? {
            guard let value = clean(value) else { return nil }
            if let bool = value as? Bool {
                return bool ? 1 : 0
            }
            return extractNumber(from: value)
        }

        func flag(_ value: Any?) -> Bool? {
            guard let number = doubleValue(value) else { return nil }
            return number != 0
        }

        let updatedAt = parseISO8601(json["updated_at"] as? String) ?? Date()

        // MARK: Energy / EV

        let batteryPct = doubleValue(projection("battery_pct"))
            ?? doubleValue(stateValue("Green.BatteryManagement.BatteryRemain.Ratio"))
            ?? 0

        let evRangeKm = doubleValue(projection("range_ev_km"))
            ?? doubleValue(stateValue("Drivetrain.FuelSystem.DTE.EV")).map { $0 * 1.609344 }
            ?? doubleValue(projection("range_km"))
            ?? doubleValue(stateValue("Drivetrain.FuelSystem.DTE.Total")).map { $0 * 1.609344 }
            ?? 0

        let odometerKm = doubleValue(projection("odometer_km"))
            ?? doubleValue(stateValue("Drivetrain.Odometer"))

        let connectorState = intValue(projection("connector_state"))
            ?? intValue(stateValue("Green.ChargingInformation.ConnectorFastening.State"))
        let plugType: VehicleStatus.PlugType = switch connectorState {
        case 0: .unplugged
        case 1: .dcCharger
        case 2: .acCharger
        default: .unplugged
        }

        let chargingRemainMin = intValue(projection("charging_remain_min"))
            ?? intValue(stateValue("Green.ChargingInformation.Charging.RemainTime"))
        let realTimePower = doubleValue(stateValue("Green.Electric.SmartGrid.RealTimePower")) ?? 0
        let charging = (chargingRemainMin ?? 0) > 0
            || (connectorState != 0 && realTimePower > 0)

        let targetSocStandard = doubleValue(projection("target_soc_standard"))
            ?? doubleValue(stateValue("Green.ChargingInformation.TargetSoC.Standard"))
        let targetSocQuick = doubleValue(projection("target_soc_quick"))
            ?? doubleValue(stateValue("Green.ChargingInformation.TargetSoC.Quick"))

        let chargingSchedule = parseChargingSchedule(stateValue: stateValue)

        let evStatus = VehicleStatus.EVStatus(
            charging: charging,
            chargeSpeed: charging ? realTimePower : 0,
            evRange: VehicleStatus.FuelRange(
                range: Distance(length: evRangeKm, units: .kilometers),
                percentage: batteryPct
            ),
            plugType: plugType,
            chargeTime: .seconds(60 * max(0, chargingRemainMin ?? 0)),
            targetSocAC: targetSocStandard,
            targetSocDC: targetSocQuick,
            chargingSchedule: chargingSchedule,
            waitingForScheduledCharge: nil,
            estimatedChargeStart: nil,
            estimatedChargeEnd: nil
        )

        // MARK: Location, locks, climate

        let latitude = doubleValue(projection("lat"))
            ?? doubleValue(stateValue("Location.GeoCoord.Latitude"))
            ?? 0
        let longitude = doubleValue(projection("lon"))
            ?? doubleValue(stateValue("Location.GeoCoord.Longitude"))
            ?? 0
        let location = VehicleStatus.Location(latitude: latitude, longitude: longitude)

        let lockedValue = intValue(projection("locked"))
        let lockStatus: VehicleStatus.LockStatus = switch lockedValue {
        case 1: .locked
        case 0: .unlocked
        default: .unknown
        }

        let temperatureUnit = stateValue("Cabin.HVAC.Row1.Driver.Temperature.Unit")
        let temperatureRaw = stateValue("Cabin.HVAC.Row1.Driver.Temperature.Value")
        let temperatureValue: String?
        if let raw = temperatureRaw as? String {
            temperatureValue = raw
        } else if let raw = temperatureRaw {
            temperatureValue = String(describing: raw)
        } else {
            temperatureValue = nil
        }
        let temperature = Temperature(
            units: intValue(temperatureUnit),
            value: temperatureValue
        )

        let blowerSpeed = doubleValue(stateValue("Cabin.HVAC.Row1.Driver.Blower.SpeedLevel"))
        let climateOn = flag(projection("climate_on"))
            ?? blowerSpeed.map { $0 > 0 }
        let defrostOn = flag(projection("defog_front"))
            ?? flag(stateValue("Body.Windshield.Front.Defog.State"))
        let steeringWheelHeating = flag(projection("steering_wheel_heat"))
            ?? flag(stateValue("Cabin.SteeringWheel.Heat.State"))

        let climateStatus = VehicleStatus.ClimateStatus(
            defrostOn: defrostOn ?? false,
            airControlOn: climateOn ?? false,
            steeringWheelHeatingOn: steeringWheelHeating ?? false,
            temperature: temperature
        )

        // MARK: Doors / closures / tires / 12V

        let doorStatus: VehicleStatus.DoorStatus? = {
            let doors = [
                ("Row1.Driver", "Cabin.Door.Row1.Driver.Open"),
                ("Row1.Passenger", "Cabin.Door.Row1.Passenger.Open"),
                ("Row2.Left", "Cabin.Door.Row2.Left.Open"),
                ("Row2.Right", "Cabin.Door.Row2.Right.Open")
            ]
            let values = doors.map { flag(stateValue($0.1)) }
            if values.allSatisfy({ $0 != nil }) {
                return VehicleStatus.DoorStatus(
                    frontLeft: values[0] ?? false,
                    frontRight: values[1] ?? false,
                    backLeft: values[2] ?? false,
                    backRight: values[3] ?? false
                )
            }
            if let aggregate = flag(projection("doors_open")) {
                return VehicleStatus.DoorStatus(
                    frontLeft: aggregate,
                    frontRight: aggregate,
                    backLeft: aggregate,
                    backRight: aggregate
                )
            }
            return nil
        }()

        let trunkOpen = flag(projection("trunk_open"))
            ?? flag(stateValue("Body.Trunk.Open"))
        let hoodOpen = flag(projection("hood_open"))
            ?? flag(stateValue("Body.Hood.Open"))

        let tirePressure: VehicleStatus.TirePressureWarning? = {
            let paths = [
                "Chassis.Axle.Row1.Left.Tire.PressureLow",
                "Chassis.Axle.Row1.Right.Tire.PressureLow",
                "Chassis.Axle.Row2.Left.Tire.PressureLow",
                "Chassis.Axle.Row2.Right.Tire.PressureLow"
            ]
            let values = paths.map { flag(stateValue($0)) }
            let all = flag(stateValue("Chassis.Axle.Tire.PressureLow"))
                ?? flag(projection("tire_pressure_low"))
            if values.allSatisfy({ $0 != nil }) || all != nil {
                let frontLeft = values[0] ?? false
                let frontRight = values[1] ?? false
                let rearLeft = values[2] ?? false
                let rearRight = values[3] ?? false
                return VehicleStatus.TirePressureWarning(
                    frontLeft: frontLeft,
                    frontRight: frontRight,
                    rearLeft: rearLeft,
                    rearRight: rearRight,
                    all: all ?? (frontLeft || frontRight || rearLeft || rearRight)
                )
            }
            return nil
        }()

        let battery12V = intValue(projection("battery_12v_pct"))
            ?? intValue(stateValue("Electronics.Battery.Level"))

        // MARK: Driving/power state

        let drivingReady = flag(projection("driving_ready"))
            ?? flag(stateValue("DrivingReady"))
            ?? flag(stateValue("Green.DrivingReady"))
        let ignition = flag(projection("ignition"))
            ?? flag(stateValue("Electronics.PowerSupply.Ignition3"))
        let accessory = flag(stateValue("Electronics.PowerSupply.Accessory"))
        let washerFluidLow = flag(stateValue("Body.Windshield.Front.WasherFluid.LevelLow"))

        var status = VehicleStatus(
            vin: vin,
            gasRange: nil,
            evStatus: evStatus,
            location: location,
            lockStatus: lockStatus,
            climateStatus: climateStatus,
            odometer: odometerKm.map { Distance(length: $0, units: .kilometers) },
            syncDate: updatedAt,
            battery12V: battery12V,
            doorOpen: doorStatus,
            trunkOpen: trunkOpen,
            hoodOpen: hoodOpen,
            tirePressureWarning: tirePressure,
            engineOn: ignition,
            accessoryOn: accessory ?? drivingReady,
            remoteIgnition: nil,
            transmissionCondition: nil,
            sleepMode: nil,
            washerFluidLow: washerFluidLow
        )
        status.lastUpdated = updatedAt
        return status
    }

    // MARK: - Path helpers

    private static func clean(_ value: Any?) -> Any? {
        guard let value, !(value is NSNull) else { return nil }
        return value
    }

    private static func value(at path: String, in root: Any?) -> Any? {
        var node = clean(root)
        for segment in path.split(separator: ".") {
            guard let dictionary = node as? [String: Any],
                  let next = dictionary[String(segment)] else {
                return nil
            }
            node = clean(next)
        }
        return node
    }

    private static func parseChargingSchedule(
        stateValue: (String) -> Any?
    ) -> ChargingSchedule? {
        guard let startHour: Int = extractNumber(from: stateValue("Green.Reservation.OffPeakTime.StartHour")),
              let startMin: Int = extractNumber(from: stateValue("Green.Reservation.OffPeakTime.StartMin")),
              let endHour: Int = extractNumber(from: stateValue("Green.Reservation.OffPeakTime.EndHour")),
              let endMin: Int = extractNumber(from: stateValue("Green.Reservation.OffPeakTime.EndMin")),
              (0 ..< 24).contains(startHour),
              (0 ..< 24).contains(endHour) else {
            // Unused schedules report sentinel hours (31:10) and must not be
            // surfaced as a real off-peak window.
            return nil
        }
        return ChargingSchedule(
            offPeakWindow: .init(
                start: TimeOfDay(hour: startHour, minute: startMin),
                end: TimeOfDay(hour: endHour, minute: endMin)
            ),
            offPeakPreference: nil
        )
    }

    private static func parseISO8601(_ raw: String?) -> Date? {
        guard let raw, !raw.isEmpty else { return nil }
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = formatter.date(from: raw) {
            return date
        }
        formatter.formatOptions = [.withInternetDateTime]
        return formatter.date(from: raw)
    }
}
