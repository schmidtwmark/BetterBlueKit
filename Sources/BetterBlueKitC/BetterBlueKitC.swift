//
//  BetterBlueKitC.swift
//  BetterBlueKitC
//
//  Platform-agnostic C-ABI facade exposing BetterBlueKit to any host language
//  or runtime (Android JNI, Rust, Python, Go, C#, Flutter/Dart, Node, C/C++).
//

import BetterBlueKit
import CBetterBlueKit
import Foundation
#if canImport(Darwin)
import Darwin
#elseif canImport(Android)
import Android
#elseif canImport(Glibc)
import Glibc
#elseif canImport(Musl)
import Musl
#elseif canImport(WinSDK)
import WinSDK
#endif

// MARK: - Concurrency & C String Utilities

private struct SendableRawPointer: @unchecked Sendable {
    let raw: UnsafeMutableRawPointer?
}

private struct SendableCompletionCallback: @unchecked Sendable {
    let fn: bbk_completion_callback?
    let ctx: SendableRawPointer

    func invoke(ok: Bool, json: String) {
        guard let fn else { return }
        json.withCString { cstr in
            fn(ctx.raw, ok, cstr)
        }
    }
}

private struct SendableEventCallback: @unchecked Sendable {
    let fn: bbk_event_callback?
    let ctx: SendableRawPointer

    func emit(type: String, json: String) {
        guard let fn else { return }
        type.withCString { typePtr in
            json.withCString { payloadPtr in
                fn(ctx.raw, typePtr, payloadPtr)
            }
        }
    }
}

private func duplicateCString(_ string: String) -> UnsafeMutablePointer<CChar>? {
    string.withCString { cstr in
        #if canImport(WinSDK)
        return _strdup(cstr)
        #else
        return strdup(cstr)
        #endif
    }
}

private func makeEncoder() -> JSONEncoder {
    let encoder = JSONEncoder()
    encoder.dateEncodingStrategy = .millisecondsSince1970
    return encoder
}

private func makeDecoder() -> JSONDecoder {
    let decoder = JSONDecoder()
    decoder.dateDecodingStrategy = .millisecondsSince1970
    return decoder
}

private func encodeJSON<T: Encodable>(_ value: T) -> String {
    do {
        let data = try makeEncoder().encode(value)
        return String(decoding: data, as: UTF8.self)
    } catch {
        return "{\"message\":\"JSON encoding error: \(error.localizedDescription)\",\"errorType\":\"general\"}"
    }
}

private func decodeJSON<T: Decodable>(_ type: T.Type, from cString: UnsafePointer<CChar>?) throws -> T {
    guard let cString else {
        throw APIError(message: "Missing JSON request payload", apiName: "BetterBlueKitC")
    }
    let string = String(cString: cString)
    let data = Data(string.utf8)
    return try makeDecoder().decode(type, from: data)
}

private struct ErrorEnvelope: Codable, Sendable {
    let message: String
    let code: Int?
    let apiName: String?
    let errorType: String
    let displayLabel: String
    let userInfo: [String: String]?
}

private func encodeError(_ error: Error) -> String {
    if let apiError = error as? APIError {
        return encodeJSON(ErrorEnvelope(
            message: apiError.message,
            code: apiError.code,
            apiName: apiError.apiName,
            errorType: apiError.errorType.rawValue,
            displayLabel: apiError.errorType.displayLabel,
            userInfo: apiError.userInfo
        ))
    }
    return encodeJSON(ErrorEnvelope(
        message: error.localizedDescription,
        code: nil,
        apiName: "BetterBlueKitC",
        errorType: APIError.ErrorType.general.rawValue,
        displayLabel: APIError.ErrorType.general.displayLabel,
        userInfo: nil
    ))
}

// MARK: - Handle Store & Log Sink

private final class ClientStore: @unchecked Sendable {
    static let shared = ClientStore()

    private let lock = NSLock()
    private var nextHandle: UInt64 = 1
    private var clients: [UInt64: any APIClientProtocol] = [:]

    func insert(_ client: any APIClientProtocol) -> UInt64 {
        lock.lock()
        defer { lock.unlock() }
        let handle = nextHandle
        nextHandle &+= 1
        if nextHandle == 0 { nextHandle = 1 }
        clients[handle] = client
        return handle
    }

    func get(_ handle: UInt64) -> (any APIClientProtocol)? {
        lock.lock()
        defer { lock.unlock() }
        return clients[handle]
    }

    func remove(_ handle: UInt64) {
        lock.lock()
        defer { lock.unlock() }
        clients.removeValue(forKey: handle)
    }
}

private struct BBLogEnvelope: Codable, Sendable {
    let timestampMs: Int64
    let level: String
    let category: String
    let message: String
}

private final class CallbackLogSink: BBLogSink, @unchecked Sendable {
    private let callback: SendableEventCallback

    init(callback: SendableEventCallback) {
        self.callback = callback
    }

    func log(level: BBLogLevel, category: BBLogCategory, message: String) {
        let levelName: String = switch level {
        case .debug: "debug"
        case .info: "info"
        case .warning: "warning"
        case .error: "error"
        }
        let payload = encodeJSON(BBLogEnvelope(
            timestampMs: Int64(Date().timeIntervalSince1970 * 1000.0),
            level: levelName,
            category: category.rawValue,
            message: message
        ))
        callback.emit(type: "bbLog", json: payload)
    }
}

// MARK: - Request / Response DTOs

private struct CreateClientRequest: Decodable, Sendable {
    let brand: String
    let region: String
    let username: String
    let password: String
    let pin: String?
    let accountId: String?
    let refreshToken: String?
    let rememberMeToken: String?
    let deviceId: String?
    let redactPII: Bool?
}

private struct TokenRotationEvent: Encodable, Sendable {
    let token: String
}

private struct HTTPLogEnvelope: Encodable, Sendable {
    let id: String
    let timestampMs: Int64
    let accountId: String
    let requestType: String
    let requestTypeDisplayName: String
    let method: String
    let url: String
    let requestHeaders: [String: String]
    let requestBody: String?
    let responseStatus: Int?
    let responseHeaders: [String: String]
    let responseBody: String?
    let error: String?
    let apiError: String?
    let duration: Double
    let isSuccess: Bool
    let statusText: String
    let vin: String?

    init(from log: HTTPLog) {
        self.id = log.id.uuidString
        self.timestampMs = Int64(log.timestamp.timeIntervalSince1970 * 1000.0)
        self.accountId = log.accountId.uuidString
        self.requestType = log.requestType.rawValue
        self.requestTypeDisplayName = log.requestType.displayName
        self.method = log.method
        self.url = log.url
        self.requestHeaders = log.requestHeaders
        self.requestBody = log.requestBody
        self.responseStatus = log.responseStatus
        self.responseHeaders = log.responseHeaders
        self.responseBody = log.responseBody
        self.error = log.error
        self.apiError = log.apiError
        self.duration = log.duration
        self.isSuccess = log.isSuccess
        self.statusText = log.statusText
        self.vin = log.vin
    }
}

private struct RegisterDeviceResponse: Encodable, Sendable {
    let deviceId: String?
}

private struct SendMFACodeRequest: Decodable, Sendable {
    let xid: String
    let otpKey: String
    let method: String
}

private struct VerifyMFACodeRequest: Decodable, Sendable {
    let xid: String
    let otpKey: String
    let code: String
}

private struct VerifyMFACodeResponse: Encodable, Sendable {
    let rememberMeToken: String
    let sid: String
}

private struct CompleteMFALoginRequest: Decodable, Sendable {
    let sid: String
    let rmToken: String
}

private struct FetchVehiclesRequest: Decodable, Sendable {
    let authToken: AuthToken
}

private struct FetchVehicleStatusRequest: Decodable, Sendable {
    let vehicle: Vehicle
    let authToken: AuthToken
    let cached: Bool?
}

private struct SendCommandRequest: Decodable, Sendable {
    let vehicle: Vehicle
    let authToken: AuthToken
    let command: CommandPayload
}

private struct FetchEVTripSummaryRequest: Decodable, Sendable {
    let vehicle: Vehicle
    let authToken: AuthToken
}

private struct SurroundViewCaptureSnapshot: Codable, Sendable {
    let id: String
    let vin: String
    let capturedAtMs: Int64?
    let location: VehicleStatus.Location?
    let heading: Int?
    let doorOpen: VehicleStatus.DoorStatus?
    let trunkOpen: Bool?
    let sideMirrorOpen: Bool?
    let framesBase64: [String]
    let tiles: [SurroundViewTile]
    let providerID: String?
    let isLoaded: Bool
    let byteCount: Int

    init(from capture: SurroundViewCapture) {
        self.id = capture.id
        self.vin = capture.vin
        self.capturedAtMs = capture.capturedAt.map { Int64($0.timeIntervalSince1970 * 1000.0) }
        self.location = capture.location
        self.heading = capture.heading
        self.doorOpen = capture.doorOpen
        self.trunkOpen = capture.trunkOpen
        self.sideMirrorOpen = capture.sideMirrorOpen
        self.framesBase64 = capture.frames.map { $0.base64EncodedString() }
        self.tiles = capture.tiles
        self.providerID = capture.providerID
        self.isLoaded = capture.isLoaded
        self.byteCount = capture.byteCount
    }

    func toCapture() -> SurroundViewCapture {
        SurroundViewCapture(
            vin: vin,
            capturedAt: capturedAtMs.map { Date(timeIntervalSince1970: Double($0) / 1000.0) },
            location: location,
            heading: heading,
            doorOpen: doorOpen,
            trunkOpen: trunkOpen,
            sideMirrorOpen: sideMirrorOpen,
            frames: framesBase64.compactMap { Data(base64Encoded: $0) },
            tiles: tiles,
            providerID: providerID
        )
    }
}

private struct FetchSurroundViewImageryRequest: Decodable, Sendable {
    let capture: SurroundViewCaptureSnapshot
    let vehicle: Vehicle
    let authToken: AuthToken
}

private struct CommandPayload: Decodable, Sendable {
    let type: String
    let climateOptions: ClimateOptions?
    let acLevel: Int?
    let dcLevel: Int?
    let startHour: Int?
    let startMinute: Int?
    let endHour: Int?
    let endMinute: Int?

    func toVehicleCommand() throws -> VehicleCommand {
        switch type {
        case "lock":
            return .lock
        case "unlock":
            return .unlock
        case "startClimate":
            return .startClimate(climateOptions ?? ClimateOptions())
        case "stopClimate":
            return .stopClimate
        case "startCharge":
            return .startCharge
        case "stopCharge":
            return .stopCharge
        case "setTargetSOC":
            guard let ac = acLevel, let dc = dcLevel else {
                throw APIError(message: "setTargetSOC requires acLevel and dcLevel", apiName: "BetterBlueKitC")
            }
            return .setTargetSOC(acLevel: ac, dcLevel: dc)
        case "setChargingSchedule":
            guard let sh = startHour, let sm = startMinute, let eh = endHour, let em = endMinute else {
                throw APIError(
                    message: "setChargingSchedule requires startHour, startMinute, endHour, endMinute",
                    apiName: "BetterBlueKitC"
                )
            }
            return .setChargingSchedule(
                ChargingSchedule.OffPeakWindow(
                    start: TimeOfDay(hour: sh, minute: sm),
                    end: TimeOfDay(hour: eh, minute: em)
                )
            )
        default:
            throw APIError(message: "Unknown command type: \(type)", apiName: "BetterBlueKitC")
        }
    }
}

private struct ActionAck: Encodable, Sendable {
    let sent: Bool
}

private struct EVStatusSnapshot: Encodable, Sendable {
    let charging: Bool
    let chargeSpeed: Double
    let pluggedIn: Bool
    let plugType: Int
    let evRange: VehicleStatus.FuelRange
    let chargeTimeSeconds: Int64
    let targetSocAC: Double?
    let targetSocDC: Double?
    let waitingForScheduledCharge: Bool
    let chargingSchedule: ChargingSchedule?

    init(from ev: VehicleStatus.EVStatus) {
        self.charging = ev.charging
        self.chargeSpeed = ev.chargeSpeed
        self.pluggedIn = ev.pluggedIn
        self.plugType = ev.plugType.rawValue
        self.evRange = ev.evRange
        self.chargeTimeSeconds = ev.chargeTime.components.seconds
        self.targetSocAC = ev.targetSocAC
        self.targetSocDC = ev.targetSocDC
        self.waitingForScheduledCharge = ev.isWaitingForScheduledCharge
        self.chargingSchedule = ev.chargingSchedule
    }
}

private struct VehicleStatusSnapshot: Encodable, Sendable {
    let vin: String
    let lastUpdatedMs: Int64
    let syncDateMs: Int64?
    let gasRange: VehicleStatus.FuelRange?
    let evStatus: EVStatusSnapshot?
    let location: VehicleStatus.Location
    let hasCoordinates: Bool
    let lockStatus: String
    let climateStatus: VehicleStatus.ClimateStatus
    let odometer: Distance?
    let battery12V: Int?
    let doorOpen: VehicleStatus.DoorStatus?
    let trunkOpen: Bool?
    let hoodOpen: Bool?
    let tirePressureWarning: VehicleStatus.TirePressureWarning?
    let engineOn: Bool?
    let accessoryOn: Bool?
    let remoteIgnition: Bool?
    let isDriving: Bool
    let washerFluidLow: Bool?

    init(from status: VehicleStatus) {
        self.vin = status.vin
        self.lastUpdatedMs = Int64(status.lastUpdated.timeIntervalSince1970 * 1000.0)
        self.syncDateMs = status.syncDate.map { Int64($0.timeIntervalSince1970 * 1000.0) }
        self.gasRange = status.gasRange
        self.evStatus = status.evStatus.map(EVStatusSnapshot.init(from:))
        self.location = status.location
        self.hasCoordinates = status.location.hasCoordinates
        self.lockStatus = status.lockStatus.rawValue
        self.climateStatus = status.climateStatus
        self.odometer = status.odometer
        self.battery12V = status.battery12V
        self.doorOpen = status.doorOpen
        self.trunkOpen = status.trunkOpen
        self.hoodOpen = status.hoodOpen
        self.tirePressureWarning = status.tirePressureWarning
        self.engineOn = status.engineOn
        self.accessoryOn = status.accessoryOn
        self.remoteIgnition = status.remoteIgnition
        self.isDriving = status.isDriving
        self.washerFluidLow = status.washerFluidLow
    }
}

private struct EVTripSummarySnapshot: Encodable, Sendable {
    let id: String
    let distance: Distance
    let odometer: Distance
    let accessoriesEnergy: Int
    let totalEnergyUsed: Int
    let regenEnergy: Int
    let climateEnergy: Int
    let drivetrainEnergy: Int
    let batteryCareEnergy: Int
    let startDateMs: Int64
    let durationSeconds: Int64
    let avgSpeed: Double
    let maxSpeed: Double

    init(from trip: EVTripSummary) {
        self.id = trip.id
        self.distance = trip.distance
        self.odometer = trip.odometer
        self.accessoriesEnergy = trip.accessoriesEnergy
        self.totalEnergyUsed = trip.totalEnergyUsed
        self.regenEnergy = trip.regenEnergy
        self.climateEnergy = trip.climateEnergy
        self.drivetrainEnergy = trip.drivetrainEnergy
        self.batteryCareEnergy = trip.batteryCareEnergy
        self.startDateMs = Int64(trip.startDate.timeIntervalSince1970 * 1000.0)
        self.durationSeconds = trip.duration.components.seconds
        self.avgSpeed = trip.avgSpeed
        self.maxSpeed = trip.maxSpeed
    }
}

// MARK: - C-ABI Entry Points

@_cdecl("bbk_init")
public func bbk_init(_ caBundlePath: UnsafePointer<CChar>?) -> Bool {
    guard let caBundlePath else { return true }
    let path = String(cString: caBundlePath)
    if path.isEmpty { return true }
    return BetterBlueRuntime.configureCACertificates(bundlePath: path)
}

@_cdecl("bbk_set_log_callback")
public func bbk_set_log_callback(
    _ cb: bbk_event_callback?,
    _ ctx: UnsafeMutableRawPointer?
) {
    if let cb {
        let sendable = SendableEventCallback(fn: cb, ctx: SendableRawPointer(raw: ctx))
        BBLogger.sink = CallbackLogSink(callback: sendable)
    } else {
        BBLogger.sink = BBPrintLogSink.shared
    }
}

@_cdecl("bbk_version")
public func bbk_version() -> UnsafeMutablePointer<CChar>? {
    duplicateCString(encodeJSON(BetterBlueRuntime.platformInfo))
}

@_cdecl("bbk_supported_regions")
public func bbk_supported_regions(_ brandPtr: UnsafePointer<CChar>?) -> UnsafeMutablePointer<CChar>? {
    guard let brandPtr, let brand = Brand(rawValue: String(cString: brandPtr).lowercased()) else {
        return duplicateCString("[]")
    }
    return duplicateCString(encodeJSON(supportedRegions(for: brand).map(\.rawValue)))
}

@_cdecl("bbk_beta_regions")
public func bbk_beta_regions(_ brandPtr: UnsafePointer<CChar>?) -> UnsafeMutablePointer<CChar>? {
    guard let brandPtr, let brand = Brand(rawValue: String(cString: brandPtr).lowercased()) else {
        return duplicateCString("[]")
    }
    return duplicateCString(encodeJSON(betaRegions(for: brand).map(\.rawValue)))
}

@_cdecl("bbk_requires_pin")
public func bbk_requires_pin(
    _ brandPtr: UnsafePointer<CChar>?,
    _ regionPtr: UnsafePointer<CChar>?
) -> Bool {
    guard let brandPtr,
          let regionPtr,
          let brand = Brand(rawValue: String(cString: brandPtr).lowercased()),
          let region = Region(rawValue: String(cString: regionPtr).uppercased()) else {
        return false
    }
    return requiresPin(brand: brand, region: region)
}

@_cdecl("bbk_client_create")
public func bbk_client_create(
    _ configJson: UnsafePointer<CChar>?,
    _ eventCb: bbk_event_callback?,
    _ eventCtx: UnsafeMutableRawPointer?,
    _ errorOut: UnsafeMutablePointer<UnsafeMutablePointer<CChar>?>?
) -> UInt64 {
    errorOut?.pointee = nil
    do {
        let req = try decodeJSON(CreateClientRequest.self, from: configJson)
        guard let brand = Brand(rawValue: req.brand.lowercased()) else {
            throw APIError(message: "Unsupported brand: \(req.brand)", apiName: "BetterBlueKitC")
        }
        guard let region = Region(rawValue: req.region.uppercased()) else {
            throw APIError(message: "Unsupported region: \(req.region)", apiName: "BetterBlueKitC")
        }
        let accountId = req.accountId.flatMap(UUID.init(uuidString:)) ?? UUID()
        let callback = SendableEventCallback(fn: eventCb, ctx: SendableRawPointer(raw: eventCtx))

        let logSink: HTTPLogSink? = eventCb == nil ? nil : { @Sendable httpLog in
            callback.emit(type: "httpLog", json: encodeJSON(HTTPLogEnvelope(from: httpLog)))
        }
        let onRememberMe: (@Sendable (String) -> Void)? = eventCb == nil ? nil : { @Sendable token in
            callback.emit(type: "rememberMeTokenRotated", json: encodeJSON(TokenRotationEvent(token: token)))
        }
        let onRefresh: (@Sendable (String) -> Void)? = eventCb == nil ? nil : { @Sendable token in
            callback.emit(type: "refreshTokenRotated", json: encodeJSON(TokenRotationEvent(token: token)))
        }

        let config = APIClientConfiguration(
            region: region,
            brand: brand,
            username: req.username,
            password: req.password,
            refreshToken: req.refreshToken?.isEmpty == true ? nil : req.refreshToken,
            pin: req.pin ?? "",
            accountId: accountId,
            logSink: logSink,
            rememberMeToken: req.rememberMeToken?.isEmpty == true ? nil : req.rememberMeToken,
            redactPII: req.redactPII ?? true,
            deviceId: req.deviceId?.isEmpty == true ? nil : req.deviceId,
            onRememberMeTokenRotated: onRememberMe,
            onRefreshTokenRotated: onRefresh
        )
        let client = try createBetterBlueKitAPIClient(configuration: config)
        return ClientStore.shared.insert(client)
    } catch {
        errorOut?.pointee = duplicateCString(encodeError(error))
        return 0
    }
}

@_cdecl("bbk_client_destroy")
public func bbk_client_destroy(_ handle: UInt64) {
    ClientStore.shared.remove(handle)
}

@_cdecl("bbk_client_optional_features")
public func bbk_client_optional_features(_ handle: UInt64) -> UnsafeMutablePointer<CChar>? {
    guard let client = ClientStore.shared.get(handle) else {
        return duplicateCString("[]")
    }
    return duplicateCString(encodeJSON(client.optionalFeaturesSupported().map(\.rawValue)))
}

private func dispatchClientTask<ResultPayload: Encodable & Sendable>(
    handle: UInt64,
    ctx: UnsafeMutableRawPointer?,
    cb: bbk_completion_callback?,
    operation: @escaping @Sendable (any APIClientProtocol) async throws -> ResultPayload
) {
    let completion = SendableCompletionCallback(fn: cb, ctx: SendableRawPointer(raw: ctx))
    guard let client = ClientStore.shared.get(handle) else {
        completion.invoke(
            ok: false,
            json: encodeError(APIError(message: "Invalid or destroyed BetterBlueKit client handle", apiName: "BetterBlueKitC"))
        )
        return
    }
    Task.detached {
        do {
            let result = try await operation(client)
            completion.invoke(ok: true, json: encodeJSON(result))
        } catch {
            completion.invoke(ok: false, json: encodeError(error))
        }
    }
}

@_cdecl("bbk_client_register_device")
public func bbk_client_register_device(
    _ handle: UInt64,
    _ ctx: UnsafeMutableRawPointer?,
    _ cb: bbk_completion_callback?
) {
    dispatchClientTask(handle: handle, ctx: ctx, cb: cb) { client in
        let deviceId = try await client.registerDevice()
        return RegisterDeviceResponse(deviceId: deviceId)
    }
}

@_cdecl("bbk_client_login")
public func bbk_client_login(
    _ handle: UInt64,
    _ ctx: UnsafeMutableRawPointer?,
    _ cb: bbk_completion_callback?
) {
    dispatchClientTask(handle: handle, ctx: ctx, cb: cb) { client in
        try await client.login()
    }
}

@_cdecl("bbk_client_send_mfa_code")
public func bbk_client_send_mfa_code(
    _ handle: UInt64,
    _ requestJson: UnsafePointer<CChar>?,
    _ ctx: UnsafeMutableRawPointer?,
    _ cb: bbk_completion_callback?
) {
    let completion = SendableCompletionCallback(fn: cb, ctx: SendableRawPointer(raw: ctx))
    let req: SendMFACodeRequest
    let method: MFAMethod
    do {
        req = try decodeJSON(SendMFACodeRequest.self, from: requestJson)
        guard let parsed = MFAMethod(rawValue: req.method.lowercased()) else {
            throw APIError(message: "Unsupported MFA method: \(req.method)", apiName: "BetterBlueKitC")
        }
        method = parsed
    } catch {
        completion.invoke(ok: false, json: encodeError(error))
        return
    }
    dispatchClientTask(handle: handle, ctx: ctx, cb: cb) { client in
        try await client.sendMFACode(xid: req.xid, otpKey: req.otpKey, method: method)
        return ActionAck(sent: true)
    }
}

@_cdecl("bbk_client_verify_mfa_code")
public func bbk_client_verify_mfa_code(
    _ handle: UInt64,
    _ requestJson: UnsafePointer<CChar>?,
    _ ctx: UnsafeMutableRawPointer?,
    _ cb: bbk_completion_callback?
) {
    let completion = SendableCompletionCallback(fn: cb, ctx: SendableRawPointer(raw: ctx))
    let req: VerifyMFACodeRequest
    do {
        req = try decodeJSON(VerifyMFACodeRequest.self, from: requestJson)
    } catch {
        completion.invoke(ok: false, json: encodeError(error))
        return
    }
    dispatchClientTask(handle: handle, ctx: ctx, cb: cb) { client in
        let (rmToken, sid) = try await client.verifyMFACode(xid: req.xid, otpKey: req.otpKey, code: req.code)
        return VerifyMFACodeResponse(rememberMeToken: rmToken, sid: sid)
    }
}

@_cdecl("bbk_client_complete_mfa_login")
public func bbk_client_complete_mfa_login(
    _ handle: UInt64,
    _ requestJson: UnsafePointer<CChar>?,
    _ ctx: UnsafeMutableRawPointer?,
    _ cb: bbk_completion_callback?
) {
    let completion = SendableCompletionCallback(fn: cb, ctx: SendableRawPointer(raw: ctx))
    let req: CompleteMFALoginRequest
    do {
        req = try decodeJSON(CompleteMFALoginRequest.self, from: requestJson)
    } catch {
        completion.invoke(ok: false, json: encodeError(error))
        return
    }
    dispatchClientTask(handle: handle, ctx: ctx, cb: cb) { client in
        try await client.completeMFALogin(sid: req.sid, rmToken: req.rmToken)
    }
}

@_cdecl("bbk_client_fetch_vehicles")
public func bbk_client_fetch_vehicles(
    _ handle: UInt64,
    _ requestJson: UnsafePointer<CChar>?,
    _ ctx: UnsafeMutableRawPointer?,
    _ cb: bbk_completion_callback?
) {
    let completion = SendableCompletionCallback(fn: cb, ctx: SendableRawPointer(raw: ctx))
    let req: FetchVehiclesRequest
    do {
        req = try decodeJSON(FetchVehiclesRequest.self, from: requestJson)
    } catch {
        completion.invoke(ok: false, json: encodeError(error))
        return
    }
    dispatchClientTask(handle: handle, ctx: ctx, cb: cb) { client in
        try await client.fetchVehicles(authToken: req.authToken)
    }
}

@_cdecl("bbk_client_fetch_vehicle_status")
public func bbk_client_fetch_vehicle_status(
    _ handle: UInt64,
    _ requestJson: UnsafePointer<CChar>?,
    _ ctx: UnsafeMutableRawPointer?,
    _ cb: bbk_completion_callback?
) {
    let completion = SendableCompletionCallback(fn: cb, ctx: SendableRawPointer(raw: ctx))
    let req: FetchVehicleStatusRequest
    do {
        req = try decodeJSON(FetchVehicleStatusRequest.self, from: requestJson)
    } catch {
        completion.invoke(ok: false, json: encodeError(error))
        return
    }
    let cached = req.cached ?? true
    dispatchClientTask(handle: handle, ctx: ctx, cb: cb) { client in
        let status = try await client.fetchVehicleStatus(for: req.vehicle, authToken: req.authToken, cached: cached)
        return VehicleStatusSnapshot(from: status)
    }
}

@_cdecl("bbk_client_send_command")
public func bbk_client_send_command(
    _ handle: UInt64,
    _ requestJson: UnsafePointer<CChar>?,
    _ ctx: UnsafeMutableRawPointer?,
    _ cb: bbk_completion_callback?
) {
    let completion = SendableCompletionCallback(fn: cb, ctx: SendableRawPointer(raw: ctx))
    let req: SendCommandRequest
    let command: VehicleCommand
    do {
        req = try decodeJSON(SendCommandRequest.self, from: requestJson)
        command = try req.command.toVehicleCommand()
    } catch {
        completion.invoke(ok: false, json: encodeError(error))
        return
    }
    dispatchClientTask(handle: handle, ctx: ctx, cb: cb) { client in
        try await client.sendCommand(for: req.vehicle, command: command, authToken: req.authToken)
        return ActionAck(sent: true)
    }
}

@_cdecl("bbk_client_fetch_ev_trip_summary")
public func bbk_client_fetch_ev_trip_summary(
    _ handle: UInt64,
    _ requestJson: UnsafePointer<CChar>?,
    _ ctx: UnsafeMutableRawPointer?,
    _ cb: bbk_completion_callback?
) {
    let completion = SendableCompletionCallback(fn: cb, ctx: SendableRawPointer(raw: ctx))
    let req: FetchEVTripSummaryRequest
    do {
        req = try decodeJSON(FetchEVTripSummaryRequest.self, from: requestJson)
    } catch {
        completion.invoke(ok: false, json: encodeError(error))
        return
    }
    dispatchClientTask(handle: handle, ctx: ctx, cb: cb) { client in
        let trips = try await client.fetchEVTripSummary(for: req.vehicle, authToken: req.authToken) ?? []
        return trips.map(EVTripSummarySnapshot.init(from:))
    }
}

@_cdecl("bbk_client_request_surround_view_capture")
public func bbk_client_request_surround_view_capture(
    _ handle: UInt64,
    _ requestJson: UnsafePointer<CChar>?,
    _ ctx: UnsafeMutableRawPointer?,
    _ cb: bbk_completion_callback?
) {
    let completion = SendableCompletionCallback(fn: cb, ctx: SendableRawPointer(raw: ctx))
    let req: FetchEVTripSummaryRequest
    do {
        req = try decodeJSON(FetchEVTripSummaryRequest.self, from: requestJson)
    } catch {
        completion.invoke(ok: false, json: encodeError(error))
        return
    }
    dispatchClientTask(handle: handle, ctx: ctx, cb: cb) { client in
        try await client.requestSurroundViewCapture(for: req.vehicle, authToken: req.authToken)
        return ActionAck(sent: true)
    }
}

@_cdecl("bbk_client_fetch_surround_view_captures")
public func bbk_client_fetch_surround_view_captures(
    _ handle: UInt64,
    _ requestJson: UnsafePointer<CChar>?,
    _ ctx: UnsafeMutableRawPointer?,
    _ cb: bbk_completion_callback?
) {
    let completion = SendableCompletionCallback(fn: cb, ctx: SendableRawPointer(raw: ctx))
    let req: FetchEVTripSummaryRequest
    do {
        req = try decodeJSON(FetchEVTripSummaryRequest.self, from: requestJson)
    } catch {
        completion.invoke(ok: false, json: encodeError(error))
        return
    }
    dispatchClientTask(handle: handle, ctx: ctx, cb: cb) { client in
        let captures = try await client.fetchSurroundViewCaptures(for: req.vehicle, authToken: req.authToken)
        return captures.map(SurroundViewCaptureSnapshot.init(from:))
    }
}

@_cdecl("bbk_client_fetch_surround_view_imagery")
public func bbk_client_fetch_surround_view_imagery(
    _ handle: UInt64,
    _ requestJson: UnsafePointer<CChar>?,
    _ ctx: UnsafeMutableRawPointer?,
    _ cb: bbk_completion_callback?
) {
    let completion = SendableCompletionCallback(fn: cb, ctx: SendableRawPointer(raw: ctx))
    let req: FetchSurroundViewImageryRequest
    do {
        req = try decodeJSON(FetchSurroundViewImageryRequest.self, from: requestJson)
    } catch {
        completion.invoke(ok: false, json: encodeError(error))
        return
    }
    dispatchClientTask(handle: handle, ctx: ctx, cb: cb) { client in
        let loaded = try await client.fetchSurroundViewImagery(
            for: req.capture.toCapture(),
            vehicle: req.vehicle,
            authToken: req.authToken
        )
        return SurroundViewCaptureSnapshot(from: loaded)
    }
}

@_cdecl("bbk_troubleshooting_markdown")
public func bbk_troubleshooting_markdown() -> UnsafeMutablePointer<CChar>? {
    duplicateCString(TroubleshootingDocument.markdown)
}

@_cdecl("bbk_string_free")
public func bbk_string_free(_ ptr: UnsafeMutablePointer<CChar>?) {
    guard let ptr else { return }
    free(ptr)
}
