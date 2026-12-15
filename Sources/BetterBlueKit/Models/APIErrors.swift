//
//  APIErrors.swift
//  BetterBlueKit
//
//  API error types and handling
//

import Foundation

// MARK: - Error Types

public struct APIError: LocalizedError, Codable {
    public let message: String, code: Int?
    public let apiName: String?, errorType: ErrorType
    public let userInfo: [String: String]?

    public enum ErrorType: String, Codable, Sendable {
        case general, invalidVehicleSession, invalidCredentials
        case serverError, invalidPin, concurrentRequest, failedRetryLogin
        case requiresMFA, kiaInvalidRequest, regionNotSupported
        /// The service refused because this vehicle lacks the hardware
        /// or subscription for the feature (e.g. surround view on a trim
        /// without the cameras). Permanent for this vehicle — retrying
        /// won't help, and UIs should explain rather than alarm.
        case featureNotSupported
        /// The command was accepted, but post-command status polling didn't
        /// observe the expected change in time. NOT a command failure — the
        /// backends (especially Kia US) can take minutes to reflect a state
        /// change, so UIs should render this as a soft "awaiting
        /// confirmation" state rather than a failure (BetterBlue#83).
        case statusVerificationTimeout

        /// Human-readable label for UI. Prefer this over the raw enum
        /// name when rendering the error type to users.
        public var displayLabel: String {
            switch self {
            case .general: "Error"
            case .invalidVehicleSession: "Session Expired"
            case .invalidCredentials: "Invalid Credentials"
            case .serverError: "Server Error"
            case .invalidPin: "Invalid PIN"
            case .concurrentRequest: "Request In Progress"
            case .failedRetryLogin: "Reauthentication Failed"
            case .requiresMFA: "Verification Required"
            case .kiaInvalidRequest: "Request Rejected"
            case .regionNotSupported: "Region Not Supported"
            case .featureNotSupported: "Not Supported by Vehicle"
            case .statusVerificationTimeout: "Awaiting Confirmation"
            }
        }
    }

    // `LocalizedError` is what `Error.localizedDescription` actually
    // dispatches to. Without this conformance `NSError` picks up the
    // Codable type and emits strings like
    // "The operation couldn't be completed. (BetterBlueKit.APIError error 1.)"
    // which are useless to users and to support.
    public var errorDescription: String? { message }
    public var failureReason: String? { errorType.displayLabel }

    public init(
        message: String,
        code: Int? = nil,
        apiName: String? = nil,
        errorType: ErrorType = .general,
        userInfo: [String: String]? = nil
    ) {
        (self.message, self.code, self.apiName, self.errorType, self.userInfo) =
            (SensitiveDataRedactor.redactErrorText(message) ?? "", code, apiName, errorType, userInfo)
    }

    public static func logError(
        _ message: String,
        code: Int? = nil,
        apiName: String? = nil,
        errorType: ErrorType = .general,
        userInfo: [String: String]? = nil
    ) -> APIError {
        let error = APIError(
            message: message,
            code: code,
            apiName: apiName,
            errorType: errorType,
            userInfo: userInfo
        )
        var logMessage = "\(apiName ?? "Unknown"): \(error.message)"
        if let code { logMessage += " | Status Code: \(code)" }
        if errorType != .general { logMessage += " | Error Type: \(errorType.rawValue)" }
        if let userInfo, !userInfo.isEmpty {
            let safeKeys: Set<String> = ["hasEmail", "hasPhone", "rmTokenExpired"]
            let sanitized = userInfo.mapValues { _ in "[REDACTED]" }
                .merging(userInfo.filter { safeKeys.contains($0.key) }) { _, safe in safe }
            logMessage += " | User Info: \(sanitized)"
        }
        BBLogger.error(.api, logMessage)
        return error
    }

    public static func requiresMFA(
        xid: String,
        otpKey: String? = nil,
        hasEmail: Bool = false,
        hasPhone: Bool = false,
        email: String? = nil,
        phone: String? = nil,
        rmTokenExpired: Bool = false,
        apiName: String? = nil
    ) -> APIError {
        var info = ["xid": xid]
        if let otpKey {
            info["otpKey"] = otpKey
        }
        info["hasEmail"] = hasEmail ? "true" : "false"
        info["hasPhone"] = hasPhone ? "true" : "false"
        if let email {
            info["email"] = email
        }
        if let phone {
            info["phone"] = phone
        }
        if rmTokenExpired {
            info["rmTokenExpired"] = "true"
        }

        let message = rmTokenExpired
            ? "Session expired - verification required"
            : "Multi-Factor Authentication Required"

        return logError(
            message,
            apiName: apiName,
            errorType: .requiresMFA,
            userInfo: info
        )
    }

    public static func invalidVehicleSession(
        _ message: String = "Invalid vehicle for current session",
        apiName: String? = nil,
    ) -> APIError {
        logError(message, code: 1005, apiName: apiName, errorType: .invalidVehicleSession)
    }

    public static func invalidCredentials(
        _ message: String = "Invalid username or password",
        apiName: String? = nil,
    ) -> APIError {
        logError(message, code: 401, apiName: apiName, errorType: .invalidCredentials)
    }

    public static func serverError(
        _ message: String = "Server temporarily unavailable",
        apiName: String? = nil,
    ) -> APIError {
        logError(message, code: 502, apiName: apiName, errorType: .serverError)
    }

    public static func invalidPin(_ message: String, apiName: String? = nil) -> APIError {
        logError(message, apiName: apiName, errorType: .invalidPin)
    }

    public static func concurrentRequest(
        _ message: String = "Another request is already in progress. Please wait and try again.",
        apiName: String? = nil,
    ) -> APIError {
        logError(message, code: 502, apiName: apiName, errorType: .concurrentRequest)
    }

    public static func failedRetryLogin(
        _ message: String = "Failed to reauthenticate",
        apiName: String? = nil,
    ) -> APIError {
        logError(message, code: 502, apiName: apiName, errorType: .failedRetryLogin)
    }

    public static func kiaInvalidRequest(
        _ message: String = "Invalid request",
        apiName: String? = nil,
    ) -> APIError {
        logError(message, code: 502, apiName: apiName, errorType: .kiaInvalidRequest)
    }

    public static func featureNotSupported(
        _ message: String = "This vehicle does not support this feature",
        apiName: String? = nil,
    ) -> APIError {
        logError(message, code: 502, apiName: apiName, errorType: .featureNotSupported)
    }

    public static func regionNotSupported(
        _ message: String = "This region is not yet supported",
        apiName: String? = nil,
    ) -> APIError {
        logError(message, apiName: apiName, errorType: .regionNotSupported)
    }
}
