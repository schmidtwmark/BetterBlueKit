//
//  GenesisCanada.swift
//  BetterBlueKit
//
//  Genesis Canada shared helpers
//

import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

extension GenesisCanadaAPIClient {

    // MARK: - Headers

    /// The one header identity this client uses: `from: CWP` on every
    /// request (login, status, and commands alike), plus a browser
    /// User-Agent and the stable per-account `deviceid`.
    /// Cookies are NOT set manually: URLSession's shared cookie storage
    /// carries whatever Cloudflare mints, like `requests.Session` does
    /// for the Python reference.
    func headers() -> [String: String] {
        [
            "client_id": clientId,
            "client_secret": clientSecret,
            "deviceid": deviceId,
            "from": "CWP",
            "language": "0",
            "offset": timezoneOffsetHeader,
            "User-Agent": Self.userAgent,
            "Content-Type": "application/json;charset=UTF-8",
            "Accept": "application/json, text/plain, */*",
            "Accept-Language": "en-CA,en-US;q=0.8,en;q=0.5,fr;q=0.3",
            "Origin": "https://\(apiHost)",
            "Referer": "https://\(apiHost)/login",
            "Sec-Fetch-Dest": "empty",
            "Sec-Fetch-Mode": "cors",
            "Sec-Fetch-Site": "same-origin",
            "Pragma": "no-cache",
            "Cache-Control": "no-cache"
        ]
    }

    func authorizedHeaders(
        authToken: AuthToken,
        vehicleId: String? = nil,
        pAuth: String? = nil
    ) -> [String: String] {
        var result = headers()
        result["Accesstoken"] = authToken.accessToken

        if let vehicleId {
            result["Vehicleid"] = vehicleId
        }
        if let pAuth {
            result["Pauth"] = pAuth
        }

        return result
    }

    /// Headers for the "remote function" family (`fndmcr`): the standard
    /// set (`from: CWP`) with Hyundai Canada's `/remote/` referer pattern.
    /// This fallback remains unverified for Genesis.
    func remoteFunctionHeaders(
        authToken: AuthToken,
        vehicleId: String,
        pAuth: String
    ) -> [String: String] {
        var result = authorizedHeaders(authToken: authToken, vehicleId: vehicleId, pAuth: pAuth)
        result["Referer"] = "https://\(apiHost)/remote/"
        return result
    }

    // MARK: - Shared Response Parser

    func parseCanadaResponse(_ data: Data, context: String) throws -> [String: Any] {
        guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw APIError.logError(
                "Invalid JSON in Canada \(context) response",
                apiName: apiName
            )
        }

        guard let responseHeader = json["responseHeader"] as? [String: Any] else {
            throw APIError.logError(
                "Missing responseHeader in Canada \(context) response",
                apiName: apiName
            )
        }

        let error = json["error"] as? [String: Any]
        let errorCode = canadaErrorCode(in: json)

        // Genesis can pair `responseCode: 0` with an error block (the
        // 7110 OTP challenge arrives that way), so a success code alone
        // doesn't mean success: a populated errorCode wins.
        if isCanadaResponseSuccess(responseHeader["responseCode"]), errorCode == nil {
            return json
        }

        let errorDesc = (error?["errorDesc"] as? String)
            ?? "Unknown Canada API error (code: \(errorCode ?? "unknown"))"

        // Classify by errorCode first — upstream's documented map. The
        // description text is localized (this API serves French too), so
        // substring matching on it is a fallback, not the mechanism.
        //   7402 account locked, 7403/7406 auth expired, 7404 bad credentials,
        //   7549 OTP verification failed, 7602 access token deleted,
        //   7606 token bound to a changed IP.
        let credentialCodes: Set<String> = ["7402", "7403", "7404", "7406", "7549", "7602", "7606"]
        if errorCode == "6533" {
            throw APIError.concurrentRequest(errorDesc, apiName: apiName)
        }
        if let errorCode, ["7310", "7311", "7312", "7313", "7314", "7315", "7316"].contains(errorCode) {
            throw APIError.invalidPin(errorDesc, apiName: apiName)
        }
        if let errorCode, credentialCodes.contains(errorCode) {
            throw APIError.invalidCredentials(errorDesc, apiName: apiName)
        }

        let lower = errorDesc.lowercased()
        if lower.contains("expired") || lower.contains("deleted") || lower.contains("ip validation") {
            throw APIError.invalidCredentials(errorDesc, apiName: apiName)
        }

        throw APIError.logError("Canada \(context) failed: \(errorDesc)", apiName: apiName)
    }

    /// `error.errorCode` as a string, sent as either a string or a number.
    /// Nil when there is no error block, or when the code is empty or zero
    /// (no error).
    func canadaErrorCode(in json: [String: Any]) -> String? {
        let error = json["error"] as? [String: Any]
        guard let code = (error?["errorCode"] as? String)
            ?? extractNumber(from: error?["errorCode"]).map({ (code: Int) in String(code) }),
            !code.isEmpty, Int(code) != 0 else {
            return nil
        }
        return code
    }

    /// Uses Hyundai Canada's `responseCode` rules: `0` on success and `1` on
    /// failure. Every raw capture found shows integers: bbcli's log on
    /// BetterBlue#52 (May 2026) and hyundai_kia_connect_api's Canadian
    /// logs (kia_uvo#1017, #1190). BetterBlue#98's debug export showed
    /// `false` / `true`, but that build's exporter wrote every JSON 0/1
    /// as a boolean, so the wire value was most likely still 0/1.
    /// Booleans (`false` = success, matching the header's
    /// `responseDesc: "Success"`) and strings (`"0"`) are accepted anyway.
    func isCanadaResponseSuccess(_ value: Any?) -> Bool {
        if let bool = value as? Bool { return bool == false }
        if let int = value as? Int { return int == 0 }
        if let string = value as? String { return string == "0" || string.lowercased() == "false" }
        return false
    }

    var timezoneOffsetHeader: String {
        // Unpadded signed hours ("-5", not "-05") — the form upstream
        // sends and the only one the server is proven to take.
        let hours = TimeZone.current.secondsFromGMT() / 3600
        return String(format: "%+d", hours)
    }
}
