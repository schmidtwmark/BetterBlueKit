//
//  HyundaiCanada.swift
//  BetterBlueKit
//
//  Hyundai Canada shared helpers, also used for Kia Canada
//

import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

extension HyundaiCanadaAPIClient {

    // MARK: - Headers

    /// The default header profile for the client's brand.
    func headers() -> [String: String] {
        brand == .kia ? kiaPortalHeaders() : hyundaiAppHeaders()
    }

    /// Clean mobile-app header profile matching hyundai_kia_connect_api's
    /// `_CA_APP_HEADERS` (myHyundai CA 2.0.47, PR #1543 / kia_uvo#2054):
    /// `from: SPA` + `okhttp/4.12.0` + stable per-account `deviceid` (which
    /// lets the backend recognize the install and skip OTP — BetterBlue#95),
    /// with no web-portal `Origin`/`Referer`/`Sec-Fetch-*` headers.
    /// Cookies are NOT set manually: URLSession's shared cookie storage
    /// carries whatever Cloudflare mints.
    private func hyundaiAppHeaders() -> [String: String] {
        [
            "User-Agent": Self.userAgent,
            "Accept-Encoding": "gzip, deflate",
            "Content-Type": "application/json;charset=UTF-8",
            "from": "SPA",
            "offset": timezoneOffsetHeader,
            "language": "0",
            "client_id": clientId,
            "client_secret": clientSecret,
            "deviceid": deviceId
        ]
    }

    /// Web-portal profile for kiaconnect.ca, from hyundai_kia_connect_api's
    /// `_CA_PORTAL_HEADERS`. Kia refuses an app-shaped `v2/login` with error
    /// 7404 (PR #1543). `Accept-Encoding` is left to URLSession, which only
    /// advertises what it can decode.
    private func kiaPortalHeaders() -> [String: String] {
        [
            "client_id": clientId,
            "client_secret": clientSecret,
            "deviceid": deviceId,
            "from": "CWP",
            "language": "0",
            "offset": timezoneOffsetHeader,
            "User-Agent": Self.kiaUserAgent,
            "Content-Type": "application/json;charset=UTF-8",
            "Accept": "application/json, text/plain, */*",
            "Accept-Language": "en-CA,en-US;q=0.8,en;q=0.5,fr;q=0.3",
            "Origin": baseURL,
            "Referer": "\(baseURL)/login",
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

    /// Headers for the "remote function" family (`fndmcr`, SVM).
    /// On Hyundai Canada's app profile (`_CA_APP_HEADERS`), upstream does not
    /// attach the Kia web-portal `Referer: /remote/` header. Kia does need it,
    /// with `from: SPA`: the server answers `from: CWP` with 6459.
    func remoteFunctionHeaders(
        authToken: AuthToken,
        vehicleId: String,
        pAuth: String
    ) -> [String: String] {
        var result = authorizedHeaders(authToken: authToken, vehicleId: vehicleId, pAuth: pAuth)
        if brand == .kia {
            result["from"] = "SPA"
            result["Referer"] = "\(baseURL)/remote/"
        }
        return result
    }

    /// Kia's `evc/setsoc` wants the SPA channel plus portal extras. The
    /// reference also pins `offset: -8`, which is one capture's timezone, so
    /// the computed offset is kept.
    func applyingKiaChargeLimitHeaders(to headers: [String: String]) -> [String: String] {
        var result = headers
        result["from"] = "SPA"
        result["Referer"] = "\(baseURL)/remote/"
        result["priority"] = "u=1, i"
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

        if isCanadaResponseSuccess(responseHeader["responseCode"]), errorCode == nil {
            return json
        }

        let errorDesc = (error?["errorDesc"] as? String)
            ?? "Unknown Canada API error (code: \(errorCode ?? "unknown"))"

        // Classify by errorCode first — upstream's documented map. The
        // description text is localized (this API serves French too), so
        // substring matching on it is a fallback, not the mechanism.
        //   7402 account locked, 7403/7406 auth expired, 7404 bad credentials,
        //   7549 captcha challenge at login (kia_uvo#2025) or refused OTP,
        //   7602 access token deleted, 7606 token bound to a changed IP.
        // 7406 is what an expired access token gets on every endpoint, under
        // a generic "could not be processed" message the substring fallback
        // can't see; unmapped, the app never re-logged in (Nov 2026 reports).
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

    func canadaErrorCode(in json: [String: Any]) -> String? {
        let error = json["error"] as? [String: Any]
        guard let code = (error?["errorCode"] as? String)
            ?? extractNumber(from: error?["errorCode"]).map({ (code: Int) in String(code) }),
            !code.isEmpty, Int(code) != 0 else {
            return nil
        }
        return code
    }

    /// Hyundai Canada's `responseCode` is `0` on success and `1` on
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
