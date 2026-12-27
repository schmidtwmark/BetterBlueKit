//
//  HyundaiJapanAPIClient+Parsing.swift
//  BetterBlueKit
//
//  Response parsing for Hyundai Japan, on top of the shared European parsers.
//

import Foundation

/// The parts of a car's profile (`resMsg.vinInfo[0]`) that requests and
/// parsing depend on.
struct HyundaiJapanProfile {
    /// `ccuCCS2ProtocolSupport`: 0 for older cars, 1 or more for CCS2.
    var protocolNumber: Int?
    /// "L" or "R"; nil when the profile doesn't say.
    var drvSeatLoc: String?
    var hvacTempType: Int?
    var climateTempRangeOption: Int?
    var allowsIgnitionDuration = false
    /// Capability code per seat, keyed like `drvSeatHeat`.
    var seatHeaterVent: [String: Int] = [:]
    /// Set on cars whose steering wheel and mirror heaters are separate.
    var steeringWheelHeatSteps: Int?

    /// The legacy temperature codes this car uses: `firstCode` means
    /// `minimum`, and each further code up to `lastCode` is half a degree.
    struct TemperatureScale {
        let firstCode: Int
        let lastCode: Int
        let minimum: Double

        var maximum: Double { minimum + Double(lastCode - firstCode) / 2 }
    }

    /// Nil when neither the profile nor `hvacTempType` establishes a scale.
    func temperatureScale(hvacTempType type: Int?) -> TemperatureScale? {
        let range = climateTempRangeOption
        if range == 0 || (range != 1 && (type == 1 || type == 2)) {
            return TemperatureScale(firstCode: 0x06, lastCode: 0x1A, minimum: 17)
        }
        if range == 1 { return TemperatureScale(firstCode: 0x03, lastCode: 0x1F, minimum: 15.5) }
        if type == 4 { return TemperatureScale(firstCode: 0x02, lastCode: 0x20, minimum: 15) }
        return nil
    }
}

extension HyundaiJapanAPIClient {

    /// Takes the vehicle list with each car's VIN and protocol flag merged in
    /// from its profile.
    package func parseVehiclesResponse(_ data: Data) throws -> [Vehicle] {
        try euParseVehiclesResponse(data)
    }

    func parseProfile(_ data: Data) throws -> (HyundaiJapanProfile, basic: [String: Any]) {
        guard let info = (try resMsg(in: data)["vinInfo"] as? [[String: Any]])?.first,
              let basic = info["basic"] as? [String: Any],
              // Guessing the protocol would read a car from the wrong endpoint.
              let protocolNumber: Int = extractNumber(from: basic["ccuCCS2ProtocolSupport"]) else {
            throw APIError.logError("Incomplete vehicle profile", apiName: apiName)
        }
        let option = info["option"] as? [String: Any] ?? [:]
        let seats = option["seatHeaterVent"] as? [String: Any] ?? [:]
        let durationOption: Int? = extractNumber(from: option["clmtCtrlOption"])
        let heatOption = option["strgWhlHeatOption"] as? String
        let location = option["drvSeatLoc"] as? String
        let profile = HyundaiJapanProfile(
            protocolNumber: protocolNumber,
            drvSeatLoc: location == "L" || location == "R" ? location : nil,
            hvacTempType: extractNumber(from: option["hvacTempType"]),
            climateTempRangeOption: extractNumber(from: option["climateTempRangeOption"]),
            allowsIgnitionDuration: durationOption == 1,
            seatHeaterVent: seats.compactMapValues { extractNumber(from: $0) },
            steeringWheelHeatSteps: heatOption == "1" ? 1 : heatOption == "2" ? 2 : nil
        )
        return (profile, basic)
    }

    package func parseVehicleStatusResponse(
        _ data: Data,
        location: Data? = nil,
        for vehicle: Vehicle
    ) throws -> VehicleStatus {
        let message = try resMsg(in: data)
        let profile = profiles[vehicle.regId] ?? HyundaiJapanProfile()
        let ccs2 = vehicle.marketOptions?.ccs2Supported == true
        var status = ccs2
            ? try parseCCS2Status(message, data: data, for: vehicle, profile: profile)
            : try parseLegacyStatus(message, for: vehicle, profile: profile)

        // Either position can be the stale one: some cars' statuses carry one
        // that is months old, and a car on the road has left the parked one.
        // With a time missing, the status's own stays.
        if let location, let parked = parkedPosition(location), parked.location.hasCoordinates,
           !status.location.hasCoordinates
            || (parked.date ?? .distantPast) > (positionDate(in: message, ccs2: ccs2) ?? .distantFuture) {
            status.location = parked.location
        }
        // Zero means "not reported"; nil keeps the app's last reading.
        if status.odometer?.length == 0 { status.odometer = nil }
        return status
    }

    private static let tokyo = TimeZone(identifier: "Asia/Tokyo")

    private func parkedPosition(_ data: Data) -> (location: VehicleStatus.Location, date: Date?)? {
        guard let message = try? resMsg(in: data) else { return nil }
        let detail = message["gpsDetail"] as? [String: Any] ?? message
        guard let coord = detail["coord"] as? [String: Any] else { return nil }
        let location = VehicleStatus.Location(
            latitude: getDoubleFromJson(from: coord, key: "lat"),
            longitude: getDoubleFromJson(from: coord, key: "lon")
        )
        return (location, BluelinkDateParser.parse(detail["time"] as? String, timeZone: Self.tokyo))
    }

    /// When the status's own position was taken. A CCS2 `Location.Date` is in
    /// UTC; the `TimeStamp` beside it is in local time on some cars.
    private func positionDate(in message: [String: Any], ccs2: Bool) -> Date? {
        let key = ccs2 ? "state.Vehicle.Location.Date" : "vehicleStatusInfo.vehicleLocation.time"
        return BluelinkDateParser.parse(
            getAnyFromJson(from: message, key: key) as? String, timeZone: ccs2 ? .gmt : Self.tokyo
        )
    }

    private func parseCCS2Status(
        _ message: [String: Any], data: Data, for vehicle: Vehicle, profile: HyundaiJapanProfile
    ) throws -> VehicleStatus {
        // `Date` is when the car reported. An empty payload has none, and must
        // not be shown as a car with a flat battery.
        guard let date = getAnyFromJson(from: message, key: "state.Vehicle.Date") as? String else {
            throw APIError.logError("Invalid status response: missing vehicle state", apiName: apiName)
        }
        var status = try euParseVehicleStatusResponse(data, nil, for: vehicle)
        // Always in UTC. The shared parser takes the server's own time instead.
        status.syncDate = BluelinkDateParser.parse(date, timeZone: .gmt)
        // The front row is reported as driver/passenger, which the shared
        // parser reads as left/right. Japan's cars are right-hand drive
        // unless the profile says otherwise.
        if profile.drvSeatLoc != "L", let doors = status.doorOpen {
            status.doorOpen = .init(
                frontLeft: doors.frontRight, frontRight: doors.frontLeft,
                backLeft: doors.backLeft, backRight: doors.backRight
            )
        }
        return status
    }

    /// Older cars send Europe's legacy envelope, with Japan's times and
    /// temperature codes.
    private func parseLegacyStatus(
        _ message: [String: Any], for vehicle: Vehicle, profile: HyundaiJapanProfile
    ) throws -> VehicleStatus {
        // An empty or unrecognized payload must not be shown as a closed,
        // switched-off car.
        guard var info = message["vehicleStatusInfo"] as? [String: Any],
              let state = info["vehicleStatus"] as? [String: Any],
              state["doorLock"] != nil || state["engine"] != nil else {
            throw APIError.logError("Invalid status response: missing vehicle state", apiName: apiName)
        }
        // The shared parser looks for the odometer beside `vehicleStatus`.
        if info["odometer"] == nil { info["odometer"] = state["odometer"] }
        let nested = try JSONSerialization.data(withJSONObject: ["resMsg": ["vehicleStatusInfo": info]])

        var status = try euParseVehicleStatusResponse(nested, nil, for: vehicle)
        status.syncDate = BluelinkDateParser.parse(state["time"] as? String, timeZone: Self.tokyo)
        status.climateStatus.temperature = legacyTemperature(state["airTemp"], profile: profile)
        return status
    }

    /// Decodes a code like "0CH" on this car's scale. An unknown scale or an
    /// out-of-range code means no reading, shown as the same "LO" stand-in the
    /// shared parser gives an unreadable one.
    private func legacyTemperature(_ raw: Any?, profile: HyundaiJapanProfile) -> Temperature {
        var celsius = Temperature.Units.fahrenheit.convert(Temperature.minimum, to: .celsius)
        let airTemp = raw as? [String: Any]
        let unit: Int = extractNumber(from: airTemp?["unit"]) ?? 0
        let type: Int? = extractNumber(from: airTemp?["hvacTempType"]) ?? profile.hvacTempType
        if unit == 0,
           let value = airTemp?["value"] as? String,
           let code = Int(value.hasSuffix("H") ? String(value.dropLast()) : value, radix: 16),
           let scale = profile.temperatureScale(hvacTempType: type),
           (scale.firstCode...scale.lastCode).contains(code) {
            celsius = scale.minimum + Double(code - scale.firstCode) / 2
        }
        return Temperature(value: celsius, units: .celsius)
    }
}
