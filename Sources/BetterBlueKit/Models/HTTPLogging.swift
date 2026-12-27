//
//  HTTPLogging.swift
//  BetterBlueKit
//
//  HTTP logging models and types
//

import Foundation

// MARK: - HTTP Logging

public enum HTTPRequestType: String, CaseIterable, Codable, Sendable {
    case login, fetchVehicles, fetchVehicleStatus, sendCommand
    case sendMFA, verifyMFA
    case fetchEVTripSummary, fetchEVTripInfo
    case requestSurroundView, fetchSurroundView
    case telemetry

    /// Logs are persisted with the raw value, so renaming a case orphans
    /// existing rows: decoding "fetchEVTripDetails" (the pre-rename name of
    /// `fetchEVTripSummary`) would otherwise throw and take down whatever
    /// fetched the row — the HTTP log list or a debug export.
    public init(from decoder: Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        if let value = HTTPRequestType(rawValue: raw) {
            self = value
        } else if raw == "fetchEVTripDetails" {
            self = .fetchEVTripSummary
        } else {
            throw DecodingError.dataCorrupted(.init(
                codingPath: decoder.codingPath,
                debugDescription: "Unknown HTTPRequestType: \(raw)"
            ))
        }
    }

    public var displayName: String {
        switch self {
        case .login: "Login"
        case .fetchVehicles: "Fetch Vehicles"
        case .fetchVehicleStatus: "Fetch Status"
        case .sendCommand: "Send Command"
        case .sendMFA: "Send MFA"
        case .verifyMFA: "Verify MFA"
        case .fetchEVTripSummary: "Fetch Trip Summary"
        case .fetchEVTripInfo: "Fetch Trip Info"
        case .requestSurroundView: "Request Surround View"
        case .fetchSurroundView: "Fetch Surround View"
        case .telemetry: "Diagnostics"
        }
    }
}

public typealias HTTPLogSink = @Sendable (HTTPLog) -> Void

public struct HTTPLog: Identifiable, Codable, Sendable {
    public let timestamp: Date, accountId: UUID
    public let requestType: HTTPRequestType, method: String, url: String
    public let requestHeaders: [String: String], requestBody: String?
    public let responseStatus: Int?, responseHeaders: [String: String]
    public let responseBody: String?, error: String?
    public let apiError: String?, duration: TimeInterval, stackTrace: String?
    /// VIN of the vehicle this request pertains to, if any. Populated for
    /// per-vehicle requests (status fetch, commands). Nil for account-wide
    /// requests (login, fetchVehicles).
    public let vin: String?

    /// Deterministic computed identifier derived from existing stored fields.
    /// Kept computed (not stored) because SwiftData decomposes `BBHTTPLog.log`
    /// into individual SQLite columns, so adding a stored `id` column alters
    /// the SwiftData/CloudKit schema and breaks opening existing stores.
    public var id: UUID {
        var h1: UInt64 = 0xcbf29ce484222325
        var h2: UInt64 = 0xaf63dc4c8601ec8c
        func mix(_ byte: UInt8) {
            h1 ^= UInt64(byte)
            h1 &*= 0x100000001b3
            h2 ^= UInt64(byte) &+ 0x9e
            h2 &*= 0x100000001b3
        }
        func mixString(_ value: String) {
            for b in value.utf8 { mix(b) }
            mix(0xff)
        }
        func mixUInt64(_ value: UInt64) {
            var v = value.littleEndian
            withUnsafeBytes(of: &v) { bytes in
                for b in bytes { mix(b) }
            }
        }
        mixUInt64(timestamp.timeIntervalSinceReferenceDate.bitPattern)
        withUnsafeBytes(of: accountId.uuid) { bytes in
            for b in bytes { mix(b) }
        }
        mixString(requestType.rawValue)
        mixString(method)
        mixString(url)
        mixUInt64(duration.bitPattern)
        mixUInt64(UInt64(bitPattern: Int64(responseStatus ?? -1)))
        if let vin { mixString(vin) }

        var bytes = [UInt8](repeating: 0, count: 16)
        var le1 = h1.littleEndian
        var le2 = h2.littleEndian
        withUnsafeBytes(of: &le1) { src in
            for i in 0 ..< 8 { bytes[i] = src[i] }
        }
        withUnsafeBytes(of: &le2) { src in
            for i in 0 ..< 8 { bytes[8 + i] = src[i] }
        }
        // RFC 4122 version 5 / variant bits
        bytes[6] = (bytes[6] & 0x0f) | 0x50
        bytes[8] = (bytes[8] & 0x3f) | 0x80
        return UUID(uuid: (
            bytes[0], bytes[1], bytes[2], bytes[3],
            bytes[4], bytes[5], bytes[6], bytes[7],
            bytes[8], bytes[9], bytes[10], bytes[11],
            bytes[12], bytes[13], bytes[14], bytes[15]
        ))
    }

    public init(timestamp: Date, accountId: UUID, requestType: HTTPRequestType, method: String, url: String,
                requestHeaders: [String: String], requestBody: String?, responseStatus: Int?,
                responseHeaders: [String: String], responseBody: String?, error: String?,
                apiError: String? = nil, duration: TimeInterval, stackTrace: String? = nil,
                vin: String? = nil) {
        (self.timestamp, self.accountId, self.requestType, self.method, self.url) =
            (timestamp, accountId, requestType, method, url)
        (self.requestHeaders, self.requestBody, self.responseStatus, self.responseHeaders, self.responseBody) =
            (requestHeaders, requestBody, responseStatus, responseHeaders, responseBody)
        (self.error, self.apiError, self.duration, self.stackTrace) = (error, apiError, duration, stackTrace)
        self.vin = vin
    }

    public var statusText: String {
        guard let status = responseStatus else { return error != nil ? "Error" : "Pending" }
        return apiError != nil ? "\(status) (API Error)" : "\(status)"
    }

    public var isSuccess: Bool {
        guard let status = responseStatus else { return false }
        return (200 ... 299).contains(status) && error == nil && apiError == nil
    }

    public var formattedDuration: String {
        String(format: "%.2fs", duration)
    }

    public var preciseTimestamp: String {
        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm:ss.SSS"
        return formatter.string(from: timestamp)
    }
}
