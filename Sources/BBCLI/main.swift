//
//  main.swift
//  BBCLI - BetterBlueKit Command Line Interface
//
//  A CLI tool for testing BetterBlueKit API functionality.
//

import BetterBlueKit
import Dispatch
import Foundation

// MARK: - CLI State

// Use a simple class for state since we're single-threaded CLI
@MainActor
final class CLIState {
    var client: (any APIClientProtocol)?
    var authToken: AuthToken?
    var vehicles: [Vehicle] = []
    var username: String = ""
    var password: String = ""
    var pin: String = ""
    var refreshToken: String = ""

    var brand: Brand = .hyundai
    var region: Region = .usa
    var redactPII: Bool = true

    /// This account's persisted device id and tokens.
    var session = CLISession()
    /// Set by `--forget`: clear the saved session instead of using it.
    var forgetSession = false

    /// Mutates the session and writes it straight through.
    ///
    /// Flushed immediately rather than at exit on purpose: the device id
    /// and remember-me token are what the backend recognizes next launch,
    /// and losing them to a crash or a Ctrl-C means another MFA prompt.
    func updateSession(_ mutate: (inout CLISession) -> Void) {
        mutate(&session)
        SessionStore.save(session, brand: brand, region: region, username: username)
    }
}

// MARK: - Helpers

func printHeader(_ text: String) {
    print("\n" + String(repeating: "=", count: 60))
    print(" \(text)")
    print(String(repeating: "=", count: 60))
}

func printSubheader(_ text: String) {
    print("\n--- \(text) ---")
}

func printError(_ text: String) {
    print("❌ ERROR: \(text)")
}

func printSuccess(_ text: String) {
    print("✅ \(text)")
}

func prompt(_ message: String) -> String {
    print(message, terminator: "")
    fflush(nil)
    return readLine() ?? ""
}

func prettyPrintJSON(_ jsonString: String) -> String {
    guard let data = jsonString.data(using: .utf8),
          let json = try? JSONSerialization.jsonObject(with: data),
          let prettyData = try? JSONSerialization.data(withJSONObject: json, options: [.prettyPrinted, .sortedKeys]),
          let prettyString = String(data: prettyData, encoding: .utf8) else {
        return jsonString
    }
    return prettyString
}

func redactVIN(_ vin: String) -> String {
    guard vin.count > 6 else { return "[REDACTED]" }
    return String(vin.prefix(3)) + String(repeating: "*", count: vin.count - 6) + String(vin.suffix(3))
}

// MARK: - Argument Parsing

@MainActor
func parseArguments(state: CLIState) {
    let args = CommandLine.arguments
    var argIndex = 1

    while argIndex < args.count {
        switch args[argIndex] {
        case "-u", "--username":
            if argIndex + 1 < args.count {
                state.username = args[argIndex + 1]
                argIndex += 1
            }
        case "-p", "--password":
            if argIndex + 1 < args.count {
                state.password = args[argIndex + 1]
                argIndex += 1
            }
        case "-rt", "--token":
            if argIndex + 1 < args.count {
                state.refreshToken = args[argIndex + 1]
                argIndex += 1
            }
        case "--pin":
            if argIndex + 1 < args.count {
                state.pin = args[argIndex + 1]
                argIndex += 1
            }
        case "-b", "--brand":
            if argIndex + 1 < args.count {
                let brandArg = args[argIndex + 1].lowercased()
                if let brand = Brand(rawValue: brandArg) {
                    state.brand = brand
                } else {
                    printError("Unknown brand: \(args[argIndex + 1]). Use 'hyundai', 'kia', or 'genesis'.")
                    exit(1)
                }
                argIndex += 1
            }
        case "-r", "--region":
            if argIndex + 1 < args.count {
                let regionArg = args[argIndex + 1]
                if let parsedRegion = Region(rawValue: regionArg.uppercased()) {
                    state.region = parsedRegion
                } else {
                    printError("Unknown region: \(args[argIndex + 1]). Use \(Region.allCases.map { $0.rawValue }).")
                    exit(1)
                }
                argIndex += 1
            }
        case "--forget":
            state.forgetSession = true
        case "--no-redaction":
            state.redactPII = false
        case "-h", "--help":
            printUsage()
            exit(0)
        default:
            break
        }
        argIndex += 1
    }
}

func printUsage() {
    print("""
    BetterBlueKit CLI - Test tool for Hyundai/Kia/Genesis API

    Usage: bbcli [OPTIONS]
           bbcli parse [OPTIONS] <json-string-or-file>

    Interactive Mode Options:
      -u, --username <email>    Account username/email
      -p, --password <pass>     Account password
      -rt, --token <token>      Account refresh token (optional, no password in case of use needed)
      --pin <pin>               Vehicle PIN (required for Hyundai except BR, Kia except US, and Genesis)
      -b, --brand <brand>       Brand: 'hyundai', 'kia', or 'genesis' (default: hyundai)
      -r, --region <region>     Region: 'US', 'CA', 'EU', 'IN', 'AU', 'NZ', 'JP', 'CN', 'BR' (default: US; Genesis: US/CA/EU/AU; JP/BR: Hyundai)
      --no-redaction            Disable PII redaction in HTTP logs
      --forget                  Discard the saved session for this account and log in fresh
      -h, --help                Show this help message

    Parse Mode:
      bbcli parse -b <brand> -r <region> -t <type> [--vin <vin>] [--electric] <json>

      Parses a raw API response JSON and outputs the parsed BetterBlueKit struct.

      -t, --type <type>         Parse type: 'vehicles', 'vehicleStatus', or 'surroundView'
      --vin <vin>               VIN for vehicleStatus parsing (default: TESTVIN0000000000)
      --electric                Mark vehicle as electric for parsing (auto-detected from
                                evStatus field in vehicles response if not specified)
      <json>                    JSON string or path to a JSON file (last argument)

      If the JSON contains a top-level "responseBody" key, it will be automatically
      unwrapped before parsing.

    Examples:
      bbcli -u user@email.com -p password --pin 1234 -b hyundai
      bbcli -b kia -u user@email.com -p password
      bbcli -b genesis -r CA
      bbcli -b genesis -r US --pin 1234
      bbcli parse -b hyundai -r US -t vehicleStatus response.json
      bbcli parse -b hyundai -r US -t vehicleStatus '{"vehicleStatus": {...}}'
      bbcli parse -b kia -r US -t vehicles --electric response.json
      bbcli parse -b hyundai -r CA -t surroundView lastmcrsvm.json
    """)
}

// MARK: - API Commands

@MainActor
func fetchVehicles(state: CLIState) async throws {
    printSubheader("Fetching Vehicles")

    guard let token = state.authToken else {
        throw APIError(message: "Not logged in")
    }

    guard let client = state.client else {
        throw APIError(message: "No API client initialized")
    }

    let vehicles = try await client.fetchVehicles(authToken: token)
    state.vehicles = vehicles

    printSuccess("Found \(vehicles.count) vehicle(s)")

    for (index, vehicle) in vehicles.enumerated() {
        let displayVIN = state.redactPII ? redactVIN(vehicle.vin) : vehicle.vin
        print("\n[\(index + 1)] \(vehicle.model)")
        print("    VIN: \(displayVIN)")
        print("    Model: \(vehicle.model)")
        if let modelYear = vehicle.modelYear {
            print("    Model Year: \(modelYear)")
        }
        print("    Fuel Type: \(vehicle.fuelType.rawValue)")
        print("    Generation: \(vehicle.generation)")
        if let key = vehicle.vehicleKey {
            let displayKey = state.redactPII ? "[REDACTED]" : key
            print("    Vehicle Key: \(displayKey)")
        }
    }
}

@MainActor
func selectVehicle(state: CLIState) -> Vehicle? {
    let vehicles = state.vehicles

    if vehicles.isEmpty {
        printError("No vehicles loaded. Fetch vehicles first.")
        return nil
    }

    if vehicles.count == 1 {
        return vehicles[0]
    }

    print("\nSelect a vehicle:")
    for (index, vehicle) in vehicles.enumerated() {
        let displayVIN = state.redactPII ? redactVIN(vehicle.vin) : vehicle.vin
        print("  \(index + 1). \(vehicle.model) (\(displayVIN))")
    }

    let choice = prompt("Vehicle number: ")
    if let index = Int(choice), index > 0, index <= vehicles.count {
        return vehicles[index - 1]
    }

    printError("Invalid selection")
    return nil
}

@MainActor
func fetchVehicleStatus(state: CLIState, cached: Bool) async throws {
    guard let vehicle = selectVehicle(state: state) else { return }
    guard let token = state.authToken else {
        throw APIError(message: "Not logged in")
    }

    guard let client = state.client else {
        throw APIError(message: "No API client initialized")
    }

    printSubheader("Fetching Status for \(vehicle.model)")

    // cached: false → wake the car and read fresh state. On EU CCS2 vehicles
    // this adds a ~20s wait but is the only way to see a just-sent command
    // (e.g. climate) actually reflected, instead of a stale cached snapshot.
    let status = try await client.fetchVehicleStatus(for: vehicle, authToken: token, cached: cached)

    printSuccess("Status fetched successfully")

    // Print summary
    print("\n📊 Status Summary:")
    print("  Lock Status: \(status.lockStatus)")
    print("  Climate On: \(status.climateStatus.airControlOn)")
    print("  Climate Temp: \(status.climateStatus.temperature.value)°\(status.climateStatus.temperature.units == .celsius ? "C" : "F")")
    if let engineOn = status.engineOn {
        print("  Engine On: \(engineOn)")
    }
    if let doors = status.doorOpen {
        print("  Open Doors: \(doors.openDoorsDescription)")
    }
    if let trunkOpen = status.trunkOpen {
        print("  Trunk Open: \(trunkOpen)")
    }
    if let hoodOpen = status.hoodOpen {
        print("  Hood Open: \(hoodOpen)")
    }
    if status.location.hasCoordinates {
        print("  Location: \(state.redactPII ? "[redacted]" : status.location.debug)")
    } else {
        print("  Location: Unknown")
    }
    if let syncDate = status.syncDate {
        print("  Last Vehicle Update: \(syncDate)")
    } else {
        print("  Last Vehicle Update: Unknown")
    }
    if let odometer = status.odometer {
        print("  Odometer: \(odometer.length) \(odometer.units == .miles ? "mi" : "km")")
    }

    if let evStatus = status.evStatus {
        print("  🔋 EV Status:")
        print("     Battery: \(Int(evStatus.evRange.percentage))%")
        print("     Range: \(Int(evStatus.evRange.range.length)) \(evStatus.evRange.range.units == .miles ? "mi" : "km")")
        print("     Plugged In: \(evStatus.pluggedIn)")
        print("     Charging: \(evStatus.charging)")
        if let targetAC = evStatus.targetSocAC {
            print("     Target SOC (AC): \(Int(targetAC))%")
        }
        if let targetDC = evStatus.targetSocDC {
            print("     Target SOC (DC): \(Int(targetDC))%")
        }
    }

    if let gasRange = status.gasRange {
        print("  ⛽ Fuel Status:")
        print("     Fuel: \(Int(gasRange.percentage))%")
        print("     Range: \(Int(gasRange.range.length)) \(gasRange.range.units == .miles ? "mi" : "km")")
    }
}

@MainActor
func sendCommand(_ command: VehicleCommand, description: String, state: CLIState) async throws {
    guard let vehicle = selectVehicle(state: state) else { return }
    guard let token = state.authToken else {
        throw APIError(message: "Not logged in")
    }

    guard let client = state.client else {
        throw APIError(message: "No API client initialized")
    }

    printSubheader("Sending \(description) to \(vehicle.model)")

    try await client.sendCommand(for: vehicle, command: command, authToken: token)

    printSuccess("\(description) request accepted. Vehicle state is not yet confirmed.")
}

@MainActor
func fetchEVTripSummary(state: CLIState) async throws {
    guard let vehicle = selectVehicle(state: state) else { return }
    guard let token = state.authToken else {
        throw APIError(message: "Not logged in")
    }

    guard let client = state.client else {
        throw APIError(message: "No API client initialized")
    }

    printSubheader("Fetching EV Trip Summary for \(vehicle.model)")

    let trips = try await client.fetchEVTripSummary(for: vehicle, authToken: token) ?? []

    printSuccess("Found \(trips.count) trip(s)")

    for (index, trip) in trips.prefix(5).enumerated() {
        print("\n[\(index + 1)] Trip on \(trip.startDate)")
        print("    Distance: \(trip.distance.length) \(trip.distance.units.abbreviation)")
        print("    Duration: \(trip.formattedDuration)")
        print("    Energy Used: \(Double(trip.totalEnergyUsed) / 1000.0) kWh")
    }
}

@MainActor
func fetchEVTripInfo(state: CLIState) async throws {
    guard let vehicle = selectVehicle(state: state) else { return }
    guard let token = state.authToken else {
        throw APIError(message: "Not logged in")
    }

    guard let client = state.client else {
        throw APIError(message: "No API client initialized")
    }

    let dateString = prompt("Enter date (yyyyMMdd): ")
    guard !dateString.isEmpty else { return }

    let dateFormatter = DateFormatter()
    dateFormatter.locale = Locale(identifier: "en_US_POSIX")
    dateFormatter.dateFormat = "yyyyMMdd"
    guard let date = dateFormatter.date(from: dateString) else {
        printError("Invalid date format")
        return
    }

    printSubheader("Fetching EV Trip Info for \(vehicle.model) on \(dateString)")

    let trips = try await client.fetchEVTripInfo(for: vehicle, authToken: token, date: date) ?? []

    printSuccess("Found \(trips.count) individual trip(s) for the day")

    for (index, info) in trips.enumerated() {
        print("\n[\(index + 1)] Time: \(info.date)")
        print("    Distance: \(info.distance.length) \(info.distance.units.abbreviation)")

        let driveTimeMinutes = info.driveTime.components.seconds / 60
        let idleTimeMinutes = info.idleTime.components.seconds / 60
        print("    Drive Time: \(driveTimeMinutes) min")
        print("    Idle Time: \(idleTimeMinutes) min")
        print("    Avg Speed: \(info.avgSpeed)")
        print("    Max Speed: \(info.maxSpeed)")
    }
}

// MARK: - Interactive Menu

func showMenu() {
    printHeader("BetterBlueKit CLI")

    print("""

    Commands:
      1. Fetch Vehicles
      2. Fetch Vehicle Status (fresh)
      3. Lock Vehicle
      4. Unlock Vehicle
      5. Start Climate
      6. Stop Climate
      7. Start Charge
      8. Stop Charge
      9. Set Charge Limits
     10. Fetch EV Trip Summary
     11. Fetch EV Trip Info
     12. Request Surround View Capture
     13. Fetch Surround View Images
     14. Probe Vehicle Features (Kia US)
     15. Probe 360 View Trigger (Kia US)
     16. Confirm 360 View Trigger (Kia US)
     17. Fetch Vehicle Status (cached)
     18. Show / Set Off-Peak Charging Window (Hyundai US)
      0. Exit

    """)
}

/// Prompts for climate options, then starts climate. Extracted from the
/// menu dispatch verbatim — the prompting is why case 5 was multi-line.
@MainActor
func promptAndStartClimate(state: CLIState) async throws {
    print("Climate options (press Enter for defaults):")
    let tempStr = prompt("Temperature (default 72°F): ")
    let temp = Double(tempStr) ?? 72.0
    var options = ClimateOptions()
    options.temperature = Temperature(value: temp, units: .fahrenheit)
    try await sendCommand(.startClimate(options), description: "Start Climate", state: state)
}

/// Prompts for AC/DC charge limits, then applies them.
@MainActor
func promptAndSetChargeLimits(state: CLIState) async throws {
    let acStr = prompt("AC Charge Limit (50-100): ")
    let dcStr = prompt("DC Charge Limit (50-100): ")
    let acLimit = Int(acStr) ?? 80
    let dcLimit = Int(dcStr) ?? 80
    try await sendCommand(
        .setTargetSOC(acLevel: acLimit, dcLevel: dcLimit),
        description: "Set Charge Limits",
        state: state
    )
}

/// Shows the vehicle's charging schedule, then optionally moves its
/// off-peak window. The write replaces the whole schedule, so it starts
/// from the one in a fresh status and changes only the window.
@MainActor
func promptAndSetOffPeakWindow(state: CLIState) async throws {
    guard let vehicle = selectVehicle(state: state) else { return }
    guard let token = state.authToken, let client = state.client else {
        throw APIError(message: "Not logged in")
    }

    let status = try await client.fetchVehicleStatus(for: vehicle, authToken: token, cached: true)
    guard let schedule = status.evStatus?.chargingSchedule else {
        printError("This vehicle's status has no charging schedule")
        return
    }

    func show(_ time: TimeOfDay) -> String {
        String(format: "%02d:%02d", time.hour, time.minute)
    }
    printSubheader("Charging Schedule")
    print("  Off-peak: \(show(schedule.offPeakWindow.start)) – \(show(schedule.offPeakWindow.end))"
        + " (\(schedule.offPeakPreference?.rawValue ?? "off"))")
    if let ev = status.evStatus, ev.isWaitingForScheduledCharge {
        print("  Waiting to charge; car estimates \(ev.estimatedChargeStart.map { "\($0)" } ?? "—")")
    }

    let startInput = prompt("New off-peak start as HH:MM, 24-hour (Enter to leave as is): ")
    guard !startInput.isEmpty else { return }
    func parse(_ text: String) -> TimeOfDay? {
        let parts = text.split(separator: ":").compactMap { Int($0) }
        guard parts.count == 2, (0..<24).contains(parts[0]), (0..<60).contains(parts[1]) else { return nil }
        return TimeOfDay(hour: parts[0], minute: parts[1])
    }
    guard let start = parse(startInput) else {
        printError("Couldn't read \(startInput)")
        return
    }
    let endInput = prompt("New off-peak end as HH:MM (Enter to keep \(show(schedule.offPeakWindow.end))): ")
    guard let end = endInput.isEmpty ? schedule.offPeakWindow.end : parse(endInput) else {
        printError("Couldn't read the end time")
        return
    }

    try await sendCommand(
        .setChargingSchedule(.init(start: start, end: end)),
        description: "Set Off-Peak Window",
        state: state
    )
}

/// Runs one menu selection. Split out of `runInteractiveLoop` so the
/// dispatch table can keep growing without the loop tripping SwiftLint's
/// cyclomatic-complexity cap — the loop owns prompting and error
/// reporting, this owns "which command".
///
/// Returns false when the user asked to quit.
@MainActor
func runMenuChoice(_ choice: String, state: CLIState) async throws -> Bool {
    switch choice {
    case "1": try await fetchVehicles(state: state)
    case "2": try await fetchVehicleStatus(state: state, cached: false)
    case "3": try await sendCommand(.lock, description: "Lock", state: state)
    case "4": try await sendCommand(.unlock, description: "Unlock", state: state)
    case "5": try await promptAndStartClimate(state: state)
    case "6": try await sendCommand(.stopClimate, description: "Stop Climate", state: state)
    case "7": try await sendCommand(.startCharge, description: "Start Charge", state: state)
    case "8": try await sendCommand(.stopCharge, description: "Stop Charge", state: state)
    case "9": try await promptAndSetChargeLimits(state: state)
    case "10": try await fetchEVTripSummary(state: state)
    case "11": try await fetchEVTripInfo(state: state)
    case "12": try await requestSurroundView(state: state)
    case "13": try await fetchSurroundView(state: state)
    case "14": try await probeVehicleFeatures(state: state)
    case "15": try await probeSurroundViewTrigger(state: state)
    case "16": try await confirmSurroundViewTrigger(state: state)
    case "17": try await fetchVehicleStatus(state: state, cached: true)
    case "18": try await promptAndSetOffPeakWindow(state: state)
    case "0", "q", "quit", "exit":
        print("\nGoodbye!")
        return false
    default:
        printError("Invalid command")
    }
    return true
}

@MainActor
func runInteractiveLoop(state: CLIState) async {
    while true {
        showMenu()
        let choice = prompt("Enter command number: ")

        do {
            guard try await runMenuChoice(choice, state: state) else { return }
        } catch let error as APIError {
            printError("\(error.errorType): \(error.message)")
            if let userInfo = error.userInfo {
                print("User Info: \(userInfo)")
            }

            if error.errorType == .invalidCredentials, state.authToken != nil {
                state.authToken = nil
                state.updateSession { $0.authToken = nil }
                print("\nSession rejected. Sign-in uses the saved device identity.")
                do {
                    try await performLogin(state: state)
                    printSuccess("Session restored. Select the command again.")
                } catch {
                    printError("Sign-in failed: \(error.localizedDescription)")
                    print("Run bbcli again to retry sign-in with the saved device identity.")
                }
            } else if error.errorType == .invalidVehicleSession || error.errorType == .invalidCredentials {
                // Some session errors require a fresh device identity.
                print("\nThe saved session looks stale. Re-run with `--forget` to log in fresh.")
            }
        } catch {
            printError(error.localizedDescription)
        }

        print("\nPress Enter to continue...")
        _ = readLine()
    }
}

// MARK: - Parse Mode

enum ParseType: String {
    case vehicles
    case vehicleStatus
    case surroundView
}

struct ParseOptions {
    var brand: Brand = .hyundai
    var region: Region = .usa
    var parseType: ParseType?
    var vin: String = "TESTVIN0000000000"
    var fuelType: FuelType?  // nil = auto-detect
    var jsonInput: String?
}

func parseParseArguments() -> ParseOptions {
    let args = CommandLine.arguments
    var options = ParseOptions()
    var argIndex = 2  // Skip "bbcli" and "parse"

    while argIndex < args.count {
        switch args[argIndex] {
        case "-b", "--brand":
            if argIndex + 1 < args.count {
                let brandArg = args[argIndex + 1].lowercased()
                if let brand = Brand(rawValue: brandArg) {
                    options.brand = brand
                } else {
                    printError("Unknown brand: \(args[argIndex + 1]). Use 'hyundai', 'kia', or 'genesis'.")
                    exit(1)
                }
                argIndex += 1
            }
        case "-r", "--region":
            if argIndex + 1 < args.count {
                let regionArg = args[argIndex + 1]
                if let parsedRegion = Region(rawValue: regionArg.uppercased()) {
                    options.region = parsedRegion
                } else {
                    printError("Unknown region: \(args[argIndex + 1]). Use \(Region.allCases.map { $0.rawValue }).")
                    exit(1)
                }
                argIndex += 1
            }
        case "-t", "--type":
            if argIndex + 1 < args.count {
                let typeArg = args[argIndex + 1]
                switch typeArg.lowercased() {
                case "vehicles":
                    options.parseType = .vehicles
                case "vehiclestatus", "status":
                    options.parseType = .vehicleStatus
                case "surroundview", "svm":
                    options.parseType = .surroundView
                default:
                    printError("Unknown parse type: \(typeArg). Use 'vehicles', 'vehicleStatus', or 'surroundView'.")
                    exit(1)
                }
                argIndex += 1
            }
        case "--vin":
            if argIndex + 1 < args.count {
                options.vin = args[argIndex + 1]
                argIndex += 1
            }
        case "--electric":
            options.fuelType = .electric
        case "-h", "--help":
            printUsage()
            exit(0)
        default:
            // Last unknown argument is the JSON input
            options.jsonInput = args[argIndex]
        }
        argIndex += 1
    }

    return options
}

func loadJSONData(from input: String) throws -> Data {
    // Check if it's a file path
    let fileManager = FileManager.default
    let path = (input as NSString).expandingTildeInPath
    if fileManager.fileExists(atPath: path) {
        print("Reading JSON from file: \(path)")
        return try Data(contentsOf: URL(fileURLWithPath: path))
    }

    // Try as raw JSON string
    guard let data = input.data(using: .utf8) else {
        throw APIError(message: "Could not convert input to data")
    }

    // Validate it's actually JSON
    guard (try? JSONSerialization.jsonObject(with: data)) != nil else {
        throw APIError(message: "Input is neither a valid file path nor valid JSON")
    }

    return data
}

/// Unwraps a `{"responseBody": {...}}` wrapper if present, returning the inner data.
func unwrapResponseBody(_ data: Data) -> Data {
    guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
          let responseBody = json["responseBody"],
          json.count <= 2  // responseBody + maybe one other key like "responseHeader"
    else {
        return data
    }

    if let unwrapped = try? JSONSerialization.data(withJSONObject: responseBody) {
        print("Auto-unwrapped 'responseBody' wrapper")
        return unwrapped
    }
    return data
}

func encodePrettyJSON<T: Encodable>(_ value: T) -> String {
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
    encoder.dateEncodingStrategy = .iso8601
    guard let data = try? encoder.encode(value),
          let string = String(data: data, encoding: .utf8) else {
        return "\(value)"
    }
    return string
}

@MainActor
func runParseMode() async -> Int32 {
    let options = parseParseArguments()

    guard let parseType = options.parseType else {
        printError("Parse type is required. Use -t vehicles or -t vehicleStatus")
        return 1
    }

    guard let jsonInput = options.jsonInput else {
        printError("JSON input is required (JSON string or path to file)")
        return 1
    }

    do {
        let rawData = try loadJSONData(from: jsonInput)
        let data = unwrapResponseBody(rawData)

        // Create a dummy API client for parsing
        let config = APIClientConfiguration(
            region: options.region,
            brand: options.brand,
            username: "parse-mode",
            password: "",
            pin: "",
            accountId: UUID()
        )

        let client = try createBetterBlueKitAPIClient(configuration: config)

        printHeader("Parsing \(parseType.rawValue) (\(options.brand.displayName) \(options.region.rawValue))")

        switch parseType {
        case .vehicles:
            let vehicles = try await parseVehicles(client: client, data: data, options: options)
            printSuccess("Parsed \(vehicles.count) vehicle(s)")
            print(encodePrettyJSON(vehicles))

        case .vehicleStatus:
            let fuelType = options.fuelType ?? .gas
            // The vehicle list would say whether the car speaks CCS2. Here only
            // the shape of the response can.
            let json = try JSONSerialization.jsonObject(with: data) as? [String: Any]
            let state = (json?["resMsg"] as? [String: Any])?["state"] as? [String: Any]
            let vehicle = Vehicle(
                vin: options.vin,
                regId: "parse-mode",
                model: "parse-mode",
                accountId: UUID(),
                fuelType: fuelType,
                generation: 2,
                odometer: Distance(length: 0, units: .miles),
                marketOptions: state?["Vehicle"] == nil ? .generic : .hyundaiEurope(ccs2Supported: true)
            )
            let status = try await parseVehicleStatus(client: client, data: data, vehicle: vehicle)
            printSuccess("Parsed vehicle status")
            print(encodePrettyJSON(status))

        case .surroundView:
            let vehicle = Vehicle(
                vin: options.vin,
                regId: "parse-mode",
                model: "parse-mode",
                accountId: UUID(),
                fuelType: options.fuelType ?? .gas,
                generation: 2,
                odometer: Distance(length: 0, units: .miles)
            )
            let captures = try await parseSurroundView(client: client, data: data, vehicle: vehicle)
            printSuccess("Parsed \(captures.count) surround view capture(s)")
            try describeSurroundViewCaptures(captures)
        }

        return 0
    } catch let error as APIError {
        printError("\(error.errorType): \(error.message)")
        return 1
    } catch {
        printError(error.localizedDescription)
        return 1
    }
}

@BetterBlueActor
func parseVehicles(client: any APIClientProtocol, data: Data, options: ParseOptions) throws -> [Vehicle] {
    if let hyundaiUSA = client as? HyundaiUSAAPIClient {
        return try hyundaiUSA.parseVehiclesResponse(data)
    } else if let hyundaiCanada = client as? HyundaiCanadaAPIClient {
        return try hyundaiCanada.parseCanadaVehiclesResponse(data)
    } else if let genesisCanada = client as? GenesisCanadaAPIClient {
        return try genesisCanada.parseCanadaVehiclesResponse(data)
    } else if let hyundaiEurope = client as? HyundaiEuropeAPIClient {
        return try hyundaiEurope.parseVehiclesResponse(data)
    } else if let kiaEurope = client as? KiaEuropeAPIClient {
        return try kiaEurope.parseVehiclesResponse(data)
    } else if let genesisEurope = client as? GenesisEuropeAPIClient {
        return try genesisEurope.parseVehiclesResponse(data)
    } else if let hyundaiIndia = client as? HyundaiIndiaAPIClient {
        return try hyundaiIndia.parseVehiclesResponse(data)
    } else if let australia = client as? HyundaiAustraliaAPIClient {
        return try australia.parseVehiclesResponse(data)
    } else if let japan = client as? HyundaiJapanAPIClient {
        return try japan.parseVehiclesResponse(data)
    } else if let china = client as? HyundaiChinaAPIClient {
        return try china.parseVehiclesResponse(data)
    } else if let brazil = client as? HyundaiBrazilAPIClient {
        return try brazil.parseVehiclesResponse(data)
    } else if let kiaUSA = client as? KiaUSAAPIClient {
        return try kiaUSA.parseVehiclesResponse(data)
    } else {
        throw APIError(message: "Unsupported client type for vehicle parsing")
    }
}

@BetterBlueActor
func parseVehicleStatus(client: any APIClientProtocol, data: Data, vehicle: Vehicle) throws -> VehicleStatus {
    if let hyundaiUSA = client as? HyundaiUSAAPIClient {
        return try hyundaiUSA.parseVehicleStatusResponse(data, for: vehicle)
    } else if let hyundaiCanada = client as? HyundaiCanadaAPIClient {
        return try hyundaiCanada.parseCanadaVehicleStatusResponse(data, for: vehicle)
    } else if let genesisCanada = client as? GenesisCanadaAPIClient {
        return try genesisCanada.parseCanadaVehicleStatusResponse(data, for: vehicle)
    } else if let hyundaiEurope = client as? HyundaiEuropeAPIClient {
        return try hyundaiEurope.parseVehicleStatusResponse(data, nil, for: vehicle)
    } else if let kiaEurope = client as? KiaEuropeAPIClient {
        return try kiaEurope.parseVehicleStatusResponse(data, nil, for: vehicle)
    } else if let genesisEurope = client as? GenesisEuropeAPIClient {
        return try genesisEurope.parseVehicleStatusResponse(data, nil, for: vehicle)
    } else if let hyundaiIndia = client as? HyundaiIndiaAPIClient {
        return try hyundaiIndia.parseVehicleStatusResponse(data, for: vehicle)
    } else if let australia = client as? HyundaiAustraliaAPIClient {
        return try australia.parseVehicleStatusResponse(data, for: vehicle)
    } else if let japan = client as? HyundaiJapanAPIClient {
        return try japan.parseVehicleStatusResponse(data, for: vehicle)
    } else if let china = client as? HyundaiChinaAPIClient {
        return try china.parseVehicleStatusResponse(data, for: vehicle)
    } else if let brazil = client as? HyundaiBrazilAPIClient {
        return try brazil.parseVehicleStatusResponse(data, for: vehicle)
    } else if let kiaUSA = client as? KiaUSAAPIClient {
        return try kiaUSA.parseVehicleStatusResponse(data, for: vehicle)
    } else {
        throw APIError(message: "Unsupported client type for status parsing")
    }
}

// MARK: - Main

@MainActor
func runCLI() async -> Int32 {
    let state = CLIState()
    parseArguments(state: state)

    guard supportedRegions(for: state.brand).contains(state.region) else {
        printError("\(state.brand.displayName) is not yet supported in \(state.region.rawValue).")
        return 1
    }

    // Prompt for missing credentials
    if state.username.isEmpty {
        state.username = prompt("Username/Email: ")
    }
    if state.password.isEmpty && state.refreshToken.isEmpty {
        state.password = prompt("Password: ")
    }
    if state.password.isEmpty && state.refreshToken.isEmpty {
        state.refreshToken = prompt("Refresh Token: ")
    }
    if requiresPin(brand: state.brand, region: state.region) && state.pin.isEmpty {
        let rawPin = prompt("PIN: ")
        // Filter to digits only - PIN should be numeric
        state.pin = rawPin.filter { $0.isNumber }
    }

    if state.forgetSession {
        SessionStore.clear(brand: state.brand, region: state.region, username: state.username)
        printSuccess("Cleared the saved session for \(state.username).")
        print("A new device id will be registered on the next login, so expect one MFA prompt.")
    }

    // Perform login
    do {
        try await performLogin(state: state)
        await runInteractiveLoop(state: state)
        return 0
    } catch let error as APIError {
        printError("\(error.errorType): \(error.message)")
        if let userInfo = error.userInfo {
            print("User Info: \(userInfo)")
        }
        return 1
    } catch {
        printError(error.localizedDescription)
        return 1
    }
}

Task { @MainActor in
    // Check if first argument is "parse" subcommand
    let exitCode: Int32
    if CommandLine.arguments.count > 1 && CommandLine.arguments[1] == "parse" {
        exitCode = await runParseMode()
    } else {
        exitCode = await runCLI()
    }
    exit(exitCode)
}

dispatchMain()
