//
//  VehicleStatus.swift
//  BetterBlueKit
//
//  Vehicle status and related nested types
//

import Foundation

// MARK: - Vehicle Status

public struct VehicleStatus: Codable, Hashable, Sendable {
    public let vin: String
    public var lastUpdated: Date = .init(), syncDate: Date?

    public struct FuelRange: Codable, Hashable, Sendable {
        public var range: Distance, percentage: Double
        public init(range: Distance, percentage: Double) {
            (self.range, self.percentage) = (range, percentage)
        }
    }

    public var gasRange: FuelRange?

    public enum PlugType: Int, Codable, Hashable, Sendable {
        case unplugged = 0
        case acCharger = 2
        case dcCharger = 1
        /// Cable connected, but the vehicle (e.g. EU CCS2) did not report whether
        /// it is AC or DC. Stored in the existing `maybePlugType` integer column so
        /// SwiftData's schema does not change.
        case unknownPlug = 3

        /// Maps Hyundai/Kia's `batteryPlugin` int code to a typed plug.
        /// Documented values (per hyundai_kia_connect_api):
        ///   0 = unplugged
        ///   1 = DC fast charger (CCS / CHAdeMO)
        ///   2 = AC portable charger
        ///   3 = AC station charger (J1772 / Type 2)
        /// Some vehicles also report 4 — observed in the wild on
        /// IONIQ 5s plugged into J1772 AC chargers, so it's AC.
        ///
        /// The DC code is specifically 1; ANY other non-zero value is
        /// AC. Previously the default fell through to `.dcCharger`,
        /// which caused J1772-plugged cars reporting `batteryPlugin: 4`
        /// to display the CCS DC icon.
        public init(fromBatteryPlugin value: Int) {
            switch value {
            case 0:
                self = .unplugged
            case 1:
                self = .dcCharger
            default:
                self = .acCharger
            }
        }
    }

    public struct EVStatus: Codable, Hashable, Sendable {
        public var charging: Bool, chargeSpeed: Double
        public var pluggedIn: Bool { (maybePlugType ?? .unplugged) != .unplugged }
        public var evRange: FuelRange
        private var maybePlugType: PlugType?
        /// The plug type, with the existing `.unplugged` fallback when unavailable.
        /// Use `pluggedIn` to determine whether a cable is connected.
        public var plugType: PlugType { knownPlugType ?? .unplugged }
        /// Nil when the vehicle reports a connected cable of unknown type.
        public var knownPlugType: PlugType? {
            switch maybePlugType {
            case .unknownPlug: nil
            case .some(let type): type
            case .none: .unplugged
            }
        }
        /// Backing helper for CCS2 cable-fastened state without adding a new
        /// stored property (which would alter SwiftData's composite schema).
        var connectorPluggedIn: Bool? {
            get { maybePlugType == .unknownPlug ? true : nil }
            set {
                if newValue == true {
                    maybePlugType = .unknownPlug
                } else if newValue == false {
                    maybePlugType = .unplugged
                }
            }
        }
        private var maybeChargeTimeSeconds: Int64?
        public var chargeTime: Duration { .seconds(maybeChargeTimeSeconds ?? 0 ) }
        public var targetSocAC: Double?
        public var targetSocDC: Double?
        // The schedule's fields, stored flat like `maybePlugType`. The app
        // persists `EVStatus` as a SwiftData composite attribute, which
        // maps nested structs to columns and traps reading an optional
        // struct back as nil, so `chargingSchedule` can't be stored as one.
        private var offPeakStartMinutes: Int?
        private var offPeakEndMinutes: Int?
        private var maybeOffPeakPreference: ChargingSchedule.OffPeakPreference?

        /// The off-peak schedule the vehicle keeps on board, where the API
        /// reports one.
        public var chargingSchedule: ChargingSchedule? {
            get {
                guard let offPeakStartMinutes, let offPeakEndMinutes else { return nil }
                return ChargingSchedule(
                    offPeakWindow: .init(
                        start: TimeOfDay(minutesSinceMidnight: offPeakStartMinutes),
                        end: TimeOfDay(minutesSinceMidnight: offPeakEndMinutes)
                    ),
                    offPeakPreference: maybeOffPeakPreference
                )
            }
            set {
                offPeakStartMinutes = newValue?.offPeakWindow.start.minutesSinceMidnight
                offPeakEndMinutes = newValue?.offPeakWindow.end.minutesSinceMidnight
                maybeOffPeakPreference = newValue?.offPeakPreference
            }
        }
        /// The vehicle reported itself plugged in and holding off for a
        /// scheduled charge (its off-peak window or a departure time).
        /// Optional so statuses saved before this field still decode.
        public var waitingForScheduledCharge: Bool?
        /// The vehicle's own estimate of when its scheduled charge starts
        /// and finishes, where it gives one (Hyundai's `ect`).
        public var estimatedChargeStart: Date?
        public var estimatedChargeEnd: Date?

        /// Plugged in, not charging, and waiting for its schedule.
        public var isWaitingForScheduledCharge: Bool {
            !charging && pluggedIn && (waitingForScheduledCharge ?? false)
        }

        /// When a waiting charge should begin: the vehicle's estimate if
        /// it's still ahead of `now`, else the next off-peak start.
        public func expectedChargeStart(after now: Date, calendar: Calendar = .current) -> Date? {
            if let estimatedChargeStart, estimatedChargeStart > now.addingTimeInterval(-60) {
                return estimatedChargeStart
            }
            return chargingSchedule?.nextOffPeakStart(onOrAfter: now, calendar: calendar)
        }

        public var currentTargetSOC: Double? {
            switch knownPlugType {
            case .acCharger:
                return targetSocAC
            case .dcCharger:
                return targetSocDC
            case .unplugged, .unknownPlug, nil:
                return nil
            }
        }

        public init(
            charging: Bool,
            chargeSpeed: Double,
            evRange: FuelRange,
            plugType: PlugType = .unplugged,
            chargeTime: Duration,
            targetSocAC: Double? = nil,
            targetSocDC: Double? = nil,
            chargingSchedule: ChargingSchedule? = nil,
            waitingForScheduledCharge: Bool? = nil,
            estimatedChargeStart: Date? = nil,
            estimatedChargeEnd: Date? = nil
        ) {
            (self.charging, self.chargeSpeed, self.evRange, self.maybePlugType,
             self.maybeChargeTimeSeconds) = (charging, chargeSpeed, evRange, plugType,
                                              chargeTime.components.seconds)
            (self.targetSocAC, self.targetSocDC) = (targetSocAC, targetSocDC)
            self.chargingSchedule = chargingSchedule
            self.waitingForScheduledCharge = waitingForScheduledCharge
            self.estimatedChargeStart = estimatedChargeStart
            self.estimatedChargeEnd = estimatedChargeEnd
        }
    }

    public var evStatus: EVStatus?
    public struct Location: Codable, Hashable, Sendable, Equatable {
        public var latitude: Double, longitude: Double
        public init(latitude: Double, longitude: Double) {
            (self.latitude, self.longitude) = (latitude, longitude)
        }

        public var debug: String { "\(latitude)°, \(longitude)°" }

        /// True when the location carries real coordinates. The APIs use
        /// (0, 0) — null island — as their "no fix" sentinel, so treat that
        /// as absent.
        public var hasCoordinates: Bool { latitude != 0 || longitude != 0 }
    }

    public var location: Location
    public enum LockStatus: String, Codable, Hashable, Sendable {
        case locked, unlocked, unknown

        public init(locked: Bool?) { self = locked == nil ? .unknown : (locked! ? .locked : .unlocked) }

        public mutating func toggle() {
            self = self == .locked ? .unlocked : (self == .unlocked ? .locked : .unknown)
        }
    }

    public var lockStatus: LockStatus
    public struct ClimateStatus: Codable, Hashable, Sendable {
        public var defrostOn: Bool, airControlOn: Bool
        public var steeringWheelHeatingOn: Bool, temperature: Temperature
        public init(defrostOn: Bool, airControlOn: Bool, steeringWheelHeatingOn: Bool, temperature: Temperature) {
            (self.defrostOn, self.airControlOn, self.steeringWheelHeatingOn, self.temperature) =
                (defrostOn, airControlOn, steeringWheelHeatingOn, temperature)
        }
    }

    public var climateStatus: ClimateStatus, odometer: Distance?

    // Additional status fields
    public var battery12V: Int?
    public var doorOpen: DoorStatus?
    public var trunkOpen: Bool?
    public var hoodOpen: Bool?
    public var tirePressureWarning: TirePressureWarning?

    // additional flags reported by some regions (e.g. Canada)
    public var engineOn: Bool?
    public var accessoryOn: Bool?
    public var remoteIgnition: Bool?
    public var transmissionCondition: Bool?
    public var sleepMode: Bool?
    public var washerFluidLow: Bool?

    /// True when the vehicle reports active driver ignition / driving rather
    /// than parked remote preconditioning (where `acc` is false and
    /// `remoteIgnition` is true).
    public var isDriving: Bool {
        if accessoryOn == true { return true }
        if engineOn == true, remoteIgnition == false { return true }
        return false
    }

    /// Great-circle distance in meters between two valid coordinates, or nil
    /// when either coordinate is missing (`(0, 0)`).
    public static func distanceMeters(from a: Location, to b: Location) -> Double? {
        guard a.hasCoordinates, b.hasCoordinates else { return nil }
        let earthRadiusMeters = 6_371_000.0
        let lat1 = a.latitude * .pi / 180
        let lat2 = b.latitude * .pi / 180
        let dLat = (b.latitude - a.latitude) * .pi / 180
        let dLon = (b.longitude - a.longitude) * .pi / 180
        let sinHalfLat = sin(dLat / 2)
        let sinHalfLon = sin(dLon / 2)
        let h = sinHalfLat * sinHalfLat + cos(lat1) * cos(lat2) * sinHalfLon * sinHalfLon
        return 2 * earthRadiusMeters * asin(min(1, sqrt(h)))
    }

    public struct DoorStatus: Codable, Hashable, Sendable {
        public var frontLeft: Bool
        public var frontRight: Bool
        public var backLeft: Bool
        public var backRight: Bool

        public init(frontLeft: Bool, frontRight: Bool, backLeft: Bool, backRight: Bool) {
            (self.frontLeft, self.frontRight, self.backLeft, self.backRight) =
                (frontLeft, frontRight, backLeft, backRight)
        }

        public var anyOpen: Bool {
            frontLeft || frontRight || backLeft || backRight
        }

        public var openDoorsDescription: String {
            var doors: [String] = []
            if frontLeft { doors.append("FL") }
            if frontRight { doors.append("FR") }
            if backLeft { doors.append("BL") }
            if backRight { doors.append("BR") }
            return doors.isEmpty ? "None" : doors.joined(separator: ", ")
        }
    }

    public struct TirePressureWarning: Codable, Hashable, Sendable {
        public var frontLeft: Bool
        public var frontRight: Bool
        public var rearLeft: Bool
        public var rearRight: Bool
        public var all: Bool

        public init(frontLeft: Bool, frontRight: Bool, rearLeft: Bool, rearRight: Bool, all: Bool) {
            (self.frontLeft, self.frontRight, self.rearLeft, self.rearRight, self.all) =
                (frontLeft, frontRight, rearLeft, rearRight, all)
        }

        public var hasWarning: Bool {
            all || frontLeft || frontRight || rearLeft || rearRight
        }

        public var warningDescription: String {
            if all { return "All tires" }
            var tires: [String] = []
            if frontLeft { tires.append("FL") }
            if frontRight { tires.append("FR") }
            if rearLeft { tires.append("RL") }
            if rearRight { tires.append("RR") }
            return tires.isEmpty ? "OK" : tires.joined(separator: ", ")
        }
    }

    public init(vin: String, gasRange: FuelRange? = nil, evStatus: EVStatus? = nil,
                location: Location, lockStatus: LockStatus, climateStatus: ClimateStatus,
                odometer: Distance? = nil, syncDate: Date? = nil,
                battery12V: Int? = nil, doorOpen: DoorStatus? = nil,
                trunkOpen: Bool? = nil, hoodOpen: Bool? = nil,
                tirePressureWarning: TirePressureWarning? = nil,
                engineOn: Bool? = nil, accessoryOn: Bool? = nil,
                remoteIgnition: Bool? = nil, transmissionCondition: Bool? = nil,
                sleepMode: Bool? = nil, washerFluidLow: Bool? = nil) {
        (self.vin, self.gasRange, self.evStatus, self.location) = (vin, gasRange, evStatus, location)
        (self.lockStatus, self.climateStatus, self.odometer, self.syncDate) =
            (lockStatus, climateStatus, odometer, syncDate)
        (self.battery12V, self.doorOpen, self.trunkOpen, self.hoodOpen, self.tirePressureWarning,
         self.engineOn, self.accessoryOn, self.remoteIgnition, self.transmissionCondition,
         self.sleepMode, self.washerFluidLow) =
            (battery12V, doorOpen, trunkOpen, hoodOpen, tirePressureWarning,
             engineOn, accessoryOn, remoteIgnition, transmissionCondition, sleepMode, washerFluidLow)
    }
}
