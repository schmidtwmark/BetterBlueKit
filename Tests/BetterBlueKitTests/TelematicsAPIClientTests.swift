//
//  TelematicsAPIClientTests.swift
//  BetterBlueKit
//
//  Covers the client for a self-hosted telematics-backend control Worker.
//

import Foundation
import Testing
@testable import BetterBlueKit

private enum TelematicsSample {

    static let vehicles = """
    {
      "vehicles": [
        {
          "vehicle_id": "b5a8b5c0-958f-11f0-8921-76651a4c9c9b",
          "vin": "KM8KRDDF4RU272363",
          "client_id": "",
          "first_seen": "2026-12-06T21:01:17Z",
          "last_seen": "2026-12-28T21:34:13Z"
        }
      ]
    }
    """

    static let state = """
    {
      "vehicle_id": "b5a8b5c0-958f-11f0-8921-76651a4c9c9b",
      "vin": "KM8KRDDF4RU272363",
      "updated_at": "2026-12-28T21:34:13Z",
      "stale_seconds": 45,
      "projections": {
        "battery_pct": 59,
        "range_km": 186.683904,
        "range_ev_km": 186.683904,
        "odometer_km": 29057.9933952,
        "lat": 40.02906388,
        "lon": -83.0129861111111,
        "altitude_m": 2.47,
        "heading_deg": 6,
        "speed_kph": 0,
        "charging_remain_min": 1900,
        "charging_door_state": 0,
        "connector_state": 2,
        "target_soc_quick": 100,
        "target_soc_standard": 90,
        "locked": 0,
        "doors_open": 0,
        "windows_open": 0,
        "hood_open": 0,
        "trunk_open": 0,
        "climate_on": 0,
        "hvac_temp": "OFF",
        "steering_wheel_heat": 0,
        "defog_front": 0,
        "defog_rear": 0,
        "tire_pressure_low": 1,
        "driving_ready": 0,
        "ignition": 0,
        "battery_12v_pct": 94,
        "remote_control_available": 1,
        "remote_control_waiting_min": 168,
        "parking_position": 1
      },
      "state": {
        "Body": {
          "Hood": { "Open": 0 },
          "Trunk": { "Open": 0 },
          "Windshield": {
            "Front": {
              "Defog": { "State": 0 },
              "WasherFluid": { "LevelLow": 0 }
            },
            "Rear": { "Defog": { "State": 0 } }
          }
        },
        "Cabin": {
          "Door": {
            "Row1": {
              "Driver": { "Lock": 1, "Open": 0 },
              "Passenger": { "Lock": 1, "Open": 1 }
            },
            "Row2": {
              "Left": { "Lock": 1, "Open": 0 },
              "Right": { "Lock": 1, "Open": 0 }
            }
          },
          "HVAC": {
            "Row1": {
              "Driver": {
                "Blower": { "SpeedLevel": 0 },
                "Temperature": { "Unit": 1, "Value": "OFF" }
              }
            },
            "Temperature": { "RangeType": 1 }
          },
          "SteeringWheel": { "Heat": { "State": 0 } }
        },
        "Chassis": {
          "Axle": {
            "Row1": {
              "Left": { "Tire": { "PressureLow": 0 } },
              "Right": { "Tire": { "PressureLow": 1 } }
            },
            "Row2": {
              "Left": { "Tire": { "PressureLow": 0 } },
              "Right": { "Tire": { "PressureLow": 0 } }
            },
            "Tire": { "PressureLow": 1 }
          }
        },
        "Drivetrain": {
          "Odometer": 29057.9933952,
          "FuelSystem": {
            "DTE": { "EV": 116.0, "ICE": 0.0, "Total": 116.0, "Unit": 0 }
          }
        },
        "Electronics": {
          "Battery": { "Level": 94 },
          "PowerSupply": { "Ignition3": 0, "Accessory": 0 }
        },
        "Green": {
          "BatteryManagement": { "BatteryRemain": { "Ratio": 59.0 } },
          "ChargingInformation": {
            "Charging": { "RemainTime": 1900 },
            "ConnectorFastening": { "State": 2 },
            "TargetSoC": { "Quick": 100, "Standard": 90 }
          },
          "Electric": { "SmartGrid": { "RealTimePower": 1.3 } }
        },
        "Location": {
          "GeoCoord": { "Latitude": 40.02906388, "Longitude": -83.0129861111111 }
        }
      }
    }
    """
}

extension StubServerSuites {

    @Suite("Telematics backend")
    @MainActor
    struct TelematicsAPIClientTests {

        private func client(
            url: String? = "https://telematics-control.example.workers.dev",
            token: String? = "test-token"
        ) -> TelematicsAPIClient {
            TelematicsAPIClient(
                configuration: APIClientConfiguration(
                    region: .usa,
                    brand: .hyundai,
                    username: "telematics-control.example.workers.dev",
                    password: "",
                    pin: "",
                    accountId: UUID(),
                    telematicsBackendURL: url,
                    telematicsBackendToken: token
                ),
                urlSession: StubServer.session()
            )
        }

        private let token = AuthToken(
            accessToken: "test-token",
            refreshToken: "",
            expiresAt: Date().addingTimeInterval(3600)
        )

        private var car: Vehicle {
            Vehicle(
                vin: "KM8KRDDF4RU272363",
                regId: "b5a8b5c0-958f-11f0-8921-76651a4c9c9b",
                model: "IONIQ 5",
                accountId: UUID(),
                fuelType: .electric,
                generation: 2,
                odometer: Distance(length: 0, units: .kilometers)
            )
        }

        // MARK: Auth & vehicles

        @Test func `login validates token against vehicles endpoint`() async throws {
            StubServer.reset(["/v1/vehicles": [(200, TelematicsSample.vehicles)]])
            let auth = try await client().login()
            #expect(auth.accessToken == "test-token")
            #expect(StubServer.paths == ["GET /v1/vehicles"])
            #expect(StubServer.requests[0].headers["Authorization"] == "Bearer test-token")
        }

        @Test func `login rejects unauthorized token`() async {
            StubServer.reset(["/v1/vehicles": [(401, #"{"error":"unauthorized"}"#)]])
            await #expect(throws: APIError.self) {
                _ = try await client(token: "wrong").login()
            }
        }

        @Test func `fetchVehicles maps backend vehicles`() async throws {
            StubServer.reset(["/v1/vehicles": [(200, TelematicsSample.vehicles)]])
            let vehicles = try await client().fetchVehicles(authToken: token)
            #expect(vehicles.count == 1)
            let vehicle = try #require(vehicles.first)
            #expect(vehicle.vin == "KM8KRDDF4RU272363")
            #expect(vehicle.regId == "b5a8b5c0-958f-11f0-8921-76651a4c9c9b")
            #expect(vehicle.fuelType == .electric)
        }

        // MARK: State parsing

        @Test func `fetchVehicleStatus parses telematics state into VehicleStatus`() async throws {
            StubServer.reset(["/v1/state": [(200, TelematicsSample.state)]])
            let status = try await client().fetchVehicleStatus(for: car, authToken: token, cached: false)

            #expect(StubServer.paths == ["GET /v1/state"])
            #expect(StubServer.requests[0].query?.contains("vin=KM8KRDDF4RU272363") == true)
            #expect(StubServer.requests[0].query?.contains("include=full") == true)

            #expect(status.vin == car.vin)
            #expect(status.syncDate == ISO8601DateFormatter().date(from: "2026-12-28T21:34:13Z"))
            #expect(status.lastUpdated == status.syncDate)
            #expect(status.lockStatus == .unlocked)
            #expect(status.location.latitude == 40.02906388)
            #expect(status.location.longitude == -83.0129861111111)
            #expect(status.battery12V == 94)
            #expect(status.hoodOpen == false)
            #expect(status.trunkOpen == false)
            #expect(status.odometer?.length == 29057.9933952)
            #expect(status.odometer?.units == .kilometers)
            #expect(status.accessoryOn == false)
            #expect(status.engineOn == false)
            #expect(status.washerFluidLow == false)

            let ev = try #require(status.evStatus)
            #expect(ev.charging == true)
            #expect(ev.chargeSpeed == 1.3)
            #expect(ev.evRange.percentage == 59)
            #expect(ev.evRange.range.length == 186.683904)
            #expect(ev.evRange.range.units == .kilometers)
            #expect(ev.plugType == .acCharger)
            #expect(ev.chargeTime == .seconds(60 * 1900))
            #expect(ev.targetSocAC == 90)
            #expect(ev.targetSocDC == 100)

            #expect(status.climateStatus.airControlOn == false)
            #expect(status.climateStatus.defrostOn == false)
            #expect(status.climateStatus.steeringWheelHeatingOn == false)
            #expect(status.climateStatus.temperature.units == .fahrenheit)

            let doors = try #require(status.doorOpen)
            #expect(doors.frontLeft == false)
            #expect(doors.frontRight == true)
            #expect(doors.backLeft == false)
            #expect(doors.backRight == false)

            let tires = try #require(status.tirePressureWarning)
            #expect(tires.frontLeft == false)
            #expect(tires.frontRight == true)
            #expect(tires.rearLeft == false)
            #expect(tires.rearRight == false)
            #expect(tires.all == true)
            #expect(tires.hasWarning == true)
        }

        @Test func `unplugged state maps to unplugged`() async throws {
            let json = TelematicsSample.state
                .replacingOccurrences(of: "\"connector_state\": 2", with: "\"connector_state\": 0")
                .replacingOccurrences(of: "\"charging_remain_min\": 1900", with: "\"charging_remain_min\": 0")
            StubServer.reset(["/v1/state": [(200, json)]])
            let status = try await client().fetchVehicleStatus(for: car, authToken: token, cached: true)
            let ev = try #require(status.evStatus)
            #expect(ev.plugType == .unplugged)
            #expect(ev.charging == false)
            #expect(ev.chargeSpeed == 0)
        }

        @Test func `invalid state response throws`() async {
            StubServer.reset(["/v1/state": [(200, #"{"error":"vin or vehicle_id is required"}"#)]])
            await #expect(throws: APIError.self) {
                _ = try await client().fetchVehicleStatus(for: car, authToken: token, cached: false)
            }
        }

        // MARK: Commands

        @Test func `lock and unlock post to control endpoints`() async throws {
            StubServer.reset([
                "/v1/lock": [(202, #"{"job_id":"job-1","status":"queued"}"#)],
                "/v1/unlock": [(202, #"{"job_id":"job-2","status":"queued"}"#)]
            ])
            let api = client()
            try await api.sendCommand(for: car, command: .lock, authToken: token)
            try await api.sendCommand(for: car, command: .unlock, authToken: token)
            #expect(StubServer.paths == ["POST /v1/lock", "POST /v1/unlock"])
            #expect(StubServer.json(0)?["vin"] as? String == car.vin)
            #expect(StubServer.json(1)?["vin"] as? String == car.vin)
            #expect(StubServer.requests.allSatisfy { $0.headers["Authorization"] == "Bearer test-token" })
        }

        @Test func `startClimate posts preheat temperature and duration`() async throws {
            StubServer.reset(["/v1/preheat": [(202, #"{"job_id":"job-3","status":"queued"}"#)]])
            var options = ClimateOptions(preferredUnits: .celsius)
            options.temperature = Temperature(value: 21.5, units: .celsius)
            options.defrost = true
            options.duration = 15
            try await client().sendCommand(
                for: car,
                command: .startClimate(options),
                authToken: token
            )
            #expect(StubServer.paths == ["POST /v1/preheat"])
            #expect(StubServer.json(0)?["vin"] as? String == car.vin)
            #expect(StubServer.json(0)?["temperature"] as? Double == 21.5)
            #expect(StubServer.json(0)?["unit"] as? String == "C")
            #expect(StubServer.json(0)?["defrost"] as? Bool == true)
            #expect(StubServer.json(0)?["duration"] as? Int == 15)
        }

        @Test func `stopClimate posts preheat stop`() async throws {
            StubServer.reset(["/v1/preheat/stop": [(202, #"{"job_id":"job-4"}"#)]])
            try await client().sendCommand(for: car, command: .stopClimate, authToken: token)
            #expect(StubServer.paths == ["POST /v1/preheat/stop"])
            #expect(StubServer.json(0)?["vin"] as? String == car.vin)
        }

        @Test func `startCharge reads current target SOC before posting charge`() async throws {
            StubServer.reset([
                "/v1/state": [(200, TelematicsSample.state)],
                "/v1/ev/charge": [(202, #"{"job_id":"job-5"}"#)]
            ])
            try await client().sendCommand(for: car, command: .startCharge, authToken: token)
            #expect(StubServer.paths == ["GET /v1/state", "POST /v1/ev/charge"])
            #expect(StubServer.json(1)?["vin"] as? String == car.vin)
            #expect(StubServer.json(1)?["charge"] as? Int == 1)
            #expect(StubServer.json(1)?["targetSOC"] as? Int == 90)
        }

        @Test func `stopCharge posts charge zero without a state read`() async throws {
            StubServer.reset(["/v1/ev/charge": [(202, #"{"job_id":"job-6"}"#)]])
            try await client().sendCommand(for: car, command: .stopCharge, authToken: token)
            #expect(StubServer.paths == ["POST /v1/ev/charge"])
            #expect(StubServer.json(0)?["charge"] as? Int == 0)
        }

        @Test func `setTargetSOC maps AC to standard and DC to quick`() async throws {
            StubServer.reset(["/v1/ev/target_soc": [(202, #"{"job_id":"job-7"}"#)]])
            try await client().sendCommand(
                for: car,
                command: .setTargetSOC(acLevel: 80, dcLevel: 90),
                authToken: token
            )
            #expect(StubServer.paths == ["POST /v1/ev/target_soc"])
            #expect(StubServer.json(0)?["quickTargetSOC"] as? Int == 90)
            #expect(StubServer.json(0)?["standardTargetSOC"] as? Int == 80)
        }

        @Test func `charging schedule is rejected as unsupported`() async {
            let window = ChargingSchedule.OffPeakWindow(
                start: TimeOfDay(hour: 23, minute: 0),
                end: TimeOfDay(hour: 7, minute: 0)
            )
            await #expect(throws: APIError.self) {
                try await client().sendCommand(
                    for: car,
                    command: .setChargingSchedule(window),
                    authToken: token
                )
            }
        }

        @Test func `502 with job id is accepted because command stayed queued`() async throws {
            StubServer.reset([
                "/v1/lock": [(502, #"{"job_id":"job-8","error":"wake failed"}"#)]
            ])
            try await client().sendCommand(for: car, command: .lock, authToken: token)
            #expect(StubServer.paths == ["POST /v1/lock"])
        }

        @Test func `command validation errors surface backend message`() async {
            StubServer.reset([
                "/v1/preheat": [(400, #"{"error":"temperature must be between 60 and 82 F"}"#)]
            ])
            var options = ClimateOptions(preferredUnits: .fahrenheit)
            options.temperature = Temperature(value: 50, units: .fahrenheit)
            do {
                try await client().sendCommand(
                    for: car,
                    command: .startClimate(options),
                    authToken: token
                )
                Issue.record("Expected APIError")
            } catch let error as APIError {
                #expect(error.code == 400)
                #expect(error.message.contains("temperature must be between"))
            } catch {
                Issue.record("Expected APIError, got \(error)")
            }
        }

        @Test func `missing configuration is rejected`() async {
            await #expect(throws: APIError.self) {
                _ = try await client(url: "", token: "").login()
            }
        }
    }
}
