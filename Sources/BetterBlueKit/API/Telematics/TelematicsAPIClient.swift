//
//  TelematicsAPIClient.swift
//  BetterBlueKit
//
//  Client for a self-hosted telematics-backend control Worker.
//
//  Instead of talking to Hyundai/Kia's cloud API this client reads the
//  vehicle state that telematics-logger feeds into telematics-backend
//  (`GET /v1/state`) and queues commands through its control API
//  (`POST /v1/lock`, `/v1/preheat`, `/v1/ev/charge`, ...).
//

import Foundation

@MainActor
public final class TelematicsAPIClient: APIClientBase, APIClientProtocol {

    public override var apiName: String { "Telematics" }

    var telematicsBaseURL: String {
        var raw = configuration.telematicsBackendURL?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        while raw.hasSuffix("/") {
            raw.removeLast()
        }
        return raw
    }

    var telematicsToken: String {
        configuration.telematicsBackendToken?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    }

    var telematicsHeaders: [String: String] {
        [
            "Authorization": "Bearer \(telematicsToken)",
            "Accept": "application/json"
        ]
    }

    func requireTelematicsConfiguration() throws {
        guard !telematicsBaseURL.isEmpty else {
            throw APIError(message: "Telematics backend URL is not configured", apiName: apiName)
        }
        guard !telematicsToken.isEmpty else {
            throw APIError.invalidCredentials(
                "Telematics backend API token is not configured",
                apiName: apiName
            )
        }
    }

    func telematicsEndpoint(_ path: String, queryItems: [URLQueryItem] = []) -> String {
        let suffix = path.hasPrefix("/") ? path : "/\(path)"
        guard var components = URLComponents(string: telematicsBaseURL + suffix) else {
            return telematicsBaseURL + suffix
        }
        if !queryItems.isEmpty {
            components.queryItems = queryItems
        }
        return components.url?.absoluteString ?? telematicsBaseURL + suffix
    }

    // MARK: - APIClientProtocol

    public func login() async throws -> AuthToken {
        try requireTelematicsConfiguration()
        // Validate the configured Bearer token before the app inserts the
        // account. `/v1/vehicles` is protected by CONTROL_API_TOKEN, unlike
        // the open `/health` probe.
        _ = try await performJSONRequest(
            url: telematicsEndpoint("/v1/vehicles"),
            method: .GET,
            headers: telematicsHeaders,
            requestType: .login
        )
        return AuthToken(
            accessToken: telematicsToken,
            refreshToken: "",
            expiresAt: Date().addingTimeInterval(24 * 3600)
        )
    }

    public func fetchVehicles(authToken _: AuthToken) async throws -> [Vehicle] {
        try requireTelematicsConfiguration()
        let (_, json, _) = try await performJSONRequest(
            url: telematicsEndpoint("/v1/vehicles"),
            method: .GET,
            headers: telematicsHeaders,
            requestType: .fetchVehicles
        )
        let rows = json["vehicles"] as? [[String: Any]] ?? []
        return rows.compactMap { row in
            guard let vin = (row["vin"] as? String)?
                .trimmingCharacters(in: .whitespacesAndNewlines),
                !vin.isEmpty else {
                return nil
            }
            let vehicleId = (row["vehicle_id"] as? String) ?? vin
            return Vehicle(
                vin: vin,
                regId: vehicleId,
                model: "IONIQ 5",
                accountId: configuration.accountId,
                fuelType: .electric,
                generation: 2,
                odometer: Distance(length: 0, units: .kilometers)
            )
        }
    }

    public func fetchVehicleStatus(
        for vehicle: Vehicle,
        authToken _: AuthToken,
        cached _: Bool
    ) async throws -> VehicleStatus {
        try requireTelematicsConfiguration()
        let (data, _, _) = try await performJSONRequest(
            url: telematicsEndpoint(
                "/v1/state",
                queryItems: [
                    URLQueryItem(name: "vin", value: vehicle.vin),
                    URLQueryItem(name: "include", value: "full")
                ]
            ),
            method: .GET,
            headers: telematicsHeaders,
            requestType: .fetchVehicleStatus,
            vin: vehicle.vin
        )
        return try TelematicsStateParser.parse(data: data, vin: vehicle.vin, apiName: apiName)
    }

    public func sendCommand(
        for vehicle: Vehicle,
        command: VehicleCommand,
        authToken _: AuthToken
    ) async throws {
        try requireTelematicsConfiguration()
        try ensureSupported(command)

        let request: (path: String, body: [String: Any])
        switch command {
        case .lock:
            request = ("/v1/lock", ["vin": vehicle.vin])
        case .unlock:
            request = ("/v1/unlock", ["vin": vehicle.vin])
        case .startClimate(let options):
            let unit = options.temperature.units == .fahrenheit ? "F" : "C"
            let duration = min(max(options.duration, 5), 30)
            request = (
                "/v1/preheat",
                [
                    "vin": vehicle.vin,
                    "temperature": options.temperature.value,
                    "unit": unit,
                    "defrost": options.defrost,
                    "duration": duration
                ]
            )
        case .stopClimate:
            request = ("/v1/preheat/stop", ["vin": vehicle.vin])
        case .startCharge:
            var body: [String: Any] = ["vin": vehicle.vin, "charge": 1]
            if let targetSOC = await currentChargeTargetSOC(for: vehicle) {
                body["targetSOC"] = targetSOC
            }
            request = ("/v1/ev/charge", body)
        case .stopCharge:
            request = ("/v1/ev/charge", ["vin": vehicle.vin, "charge": 0])
        case .setTargetSOC(let acLevel, let dcLevel):
            // telematics-backend's targetSOClist uses plugType 0 = quick/DC
            // and plugType 1 = standard/AC.
            request = (
                "/v1/ev/target_soc",
                [
                    "vin": vehicle.vin,
                    "quickTargetSOC": dcLevel,
                    "standardTargetSOC": acLevel
                ]
            )
        case .setChargingSchedule:
            throw APIError.featureNotSupported(
                "Charging schedules aren't supported by telematics-backend",
                apiName: apiName
            )
        }

        try await performCommand(
            path: request.path,
            body: request.body,
            vin: vehicle.vin
        )
    }

    public func optionalFeaturesSupported() -> [OptionalAPIFeature] {
        []
    }

    // MARK: - Command transport

    private func performCommand(path: String, body: [String: Any], vin: String) async throws {
        let (_, json, response) = try await performJSONRequest(
            url: telematicsEndpoint(path),
            method: .POST,
            headers: telematicsHeaders,
            body: body,
            requestType: .sendCommand,
            vin: vin,
            validateStatus: false
        )

        let status = response.statusCode
        if (200 ... 299).contains(status) {
            return
        }

        // A command is queued before its Hyundai wake is attempted. If the
        // wake enqueue fails telematics-backend answers 502 with the job id
        // while the command itself stays queued — don't report a false
        // failure in that case (the car will still pick it up on its next
        // `/request` poll).
        if status == 502, json["job_id"] != nil {
            BBLogger.warning(
                .api,
                "\(apiName): command queued but wake failed (job \(json["job_id"] ?? "?")); continuing"
            )
            return
        }

        if status == 401 {
            throw APIError.invalidCredentials(
                "Telematics backend rejected the API token",
                apiName: apiName
            )
        }

        let message = (json["error"] as? String).flatMap { $0.isEmpty ? nil : $0 }
            ?? "HTTP \(status): \(HTTPURLResponse.localizedString(forStatusCode: status))"
        throw APIError(
            message: message,
            code: status,
            apiName: apiName,
            errorType: status >= 500 ? .serverError : .general
        )
    }

    /// Target SOC currently configured on the car, read from telematics
    /// state. Starting a charge sends it as the car's `chargeRatio` so the
    /// command doesn't silently rewrite the owner's charge limit.
    private func currentChargeTargetSOC(for vehicle: Vehicle) async -> Int? {
        do {
            let (_, json, _) = try await performJSONRequest(
                url: telematicsEndpoint(
                    "/v1/state",
                    queryItems: [URLQueryItem(name: "vin", value: vehicle.vin)]
                ),
                method: .GET,
                headers: telematicsHeaders,
                requestType: .fetchVehicleStatus,
                vin: vehicle.vin
            )
            let projections = json["projections"] as? [String: Any]
            let standard: Int? = extractNumber(from: projections?["target_soc_standard"])
            let quick: Int? = extractNumber(from: projections?["target_soc_quick"])
            if let standard, (0 ... 100).contains(standard) { return standard }
            if let quick, (0 ... 100).contains(quick) { return quick }
            return nil
        } catch {
            return nil
        }
    }
}
