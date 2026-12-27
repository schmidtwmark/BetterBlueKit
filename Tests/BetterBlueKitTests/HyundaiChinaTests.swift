//
//  HyundaiChinaTests.swift
//  BetterBlueKit
//
//  Hyundai and Kia China. Payloads are adapted, trimmed, from
//  hyundai_kia_connect_api: the callback page from `test_kia_uvo_api_cn.py`,
//  the vehicle list from `fixtures/vehicle_lists/cn_kia.json` and the status
//  from `fixtures/cn_kia_ev6_2024_with_soc.json`.
//

import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import Testing
@testable import BetterBlueKit

private enum Sample {
    static let bundle = """
    {"code":0,"status":true,"id":"UARS-COM-040","data":{"uarsToken":"UARS-SECRET","tokenCode":"CODE-SECRET",
    "ccspToken":{"accessToken":"ACCESS-SECRET","refreshToken":"REFRESH-SECRET","tokenType":"Bearer",
    "expiresIn":21600},"profile":{"email":"user@example.com","name":"NAME-SECRET","hasPin":true}}}
    """
    static let page = "<html><script>var loginInfo = `\(bundle)`;</script></html>"
    static let pageWithoutTemplate = "<html><style>a{}</style>prefix \(bundle) suffix</html>"

    static func signIn(_ url: String) -> String { #"{"redirectUrl":"\#(url)"}"# }
    static func callback(host: String) -> String {
        "https://\(host)/join/ccsp/loginCallback.do?code=CODE-1&state=STATE-1&ticket=QUERY-SECRET"
    }

    static let vehicles = """
    {"retCode":"S","resCode":"0000","resMsg":{"vehicles":[{"vin":"TESTVIN0000000001","vehicleId":"VEHICLE-1",
    "vehicleName":"库斯途","type":"GN","nickname":"库斯途","year":"2025",
    "regDate":"2025-07-13 20:12:40.283"}]}}
    """
    static let status = """
    {"retCode":"S","resCode":"0000","resMsg":{"status":{"time":"20240810140000",
    "odometer":{"value":8500,"unit":1},"battery":{"batSoc":82},"engine":false,"airTemp":{"value":"12H","unit":0},
    "defrost":false,"steerWheelHeat":0,"doorLock":true,
    "doorOpen":{"frontLeft":0,"frontRight":0,"backLeft":0,"backRight":0},"hoodOpen":false,"trunkOpen":false,
    "tirePressureLamp":{"tirePressureLampAll":0},"fuelLevel":0,"airCtrlOn":false,
    "evStatus":{"batteryStatus":55,"batteryCharge":true,"batteryPlugin":1,
    "drvDistance":[{"rangeByFuel":{"evModeRange":{"value":225,"unit":1}}}],"remainTime2":{"atc":{"value":240}},
    "reservChargeInfos":{"targetSOClist":[{"plugType":0,"targetSOClevel":90},
    {"plugType":1,"targetSOClevel":100}]}}},
    "vehicleLocation":{"coord":{"lat":31.2304,"lon":121.4737},"time":"20240810140000"}}}
    """
    /// No distance unit, or an unknown one, and no temperature reading.
    static let bareStatus = """
    {"retCode":"S","resMsg":{"status":{"time":"20240810140000","doorLock":true,"engine":false,
    "airTemp":{"value":"FFH","unit":0},"odometer":{"value":13552},"fuelLevel":40,"dte":{"value":500,"unit":0}}}}
    """
    static let register = #"{"retCode":"S","resMsg":{"deviceId":"DEVICE-2"}}"#
    static let controlToken = #"{"controlToken":"control-1","expiresTime":600}"#
    static let accepted = #"{"retCode":"S","resCode":"0000","resMsg":null,"msgId":"cmd-1"}"#
    static let badDevice = #"{"retCode":"F","resCode":"4002","resMsg":"deviceId is not exist."}"#
}

private final class LogBox: @unchecked Sendable {
    var logs: [HTTPLog] = []
}

extension StubServerSuites {

    @Suite("Hyundai and Kia China")
    @BetterBlueActor
    struct HyundaiChinaTests {

        private func client(
            brand: Brand = .hyundai, username: String = "owner@example.com", logs: LogBox? = nil
        ) -> HyundaiChinaAPIClient {
            HyundaiChinaAPIClient(
                configuration: APIClientConfiguration(
                    region: .china, brand: brand, username: username, password: "hunter2",
                    pin: "1234", accountId: UUID(),
                    logSink: logs.map { box in { @Sendable log in box.logs.append(log) } },
                    deviceId: "DEVICE-1"
                ),
                urlSession: StubServer.session()
            )
        }

        private let token = AuthToken(
            accessToken: "access-1", refreshToken: "refresh-1", expiresAt: Date().addingTimeInterval(3600)
        )

        private func car(_ fuelType: FuelType = .gas, ccs2: Bool = false) -> Vehicle {
            Vehicle(
                vin: "TESTVIN0000000001", regId: "VEHICLE-1", model: "Test", accountId: UUID(), fuelType: fuelType,
                generation: 2, odometer: Distance(length: 0, units: .kilometers),
                marketOptions: .hyundaiEurope(ccs2Supported: ccs2)
            )
        }

        private func stubSignIn(redirect: String, page: String = Sample.page, callbackStatus: Int = 200) {
            StubServer.reset([
                "/loginInit.do": [(200, "<html></html>")], "/oauth2/authorize": [(200, "<html></html>")],
                "/user/signin": [(200, Sample.signIn(redirect))], "/loginCallback.do": [(callbackStatus, page)]
            ])
        }

        private func queryValue(_ name: String, ofRequest index: Int) -> String? {
            URLComponents(string: "?\(StubServer.requests[index].query ?? "")")?
                .queryItems?.first { $0.name == name }?.value
        }

        private let hyundaiCallback = Sample.callback(host: "uars-h.hmgmobility.com.cn")

        // MARK: Wiring

        @Test(arguments: [(Brand.hyundai, "HyundaiChina"), (.kia, "KiaChina")])
        func `Factory builds the China client as a beta region`(brand: Brand, name: String) throws {
            let built = try createBetterBlueKitAPIClient(configuration: client(brand: brand).configuration)
            #expect((built as? HyundaiChinaAPIClient)?.apiName == name)
            #expect(supportedRegions(for: brand).contains(.china))
            #expect(betaRegions(for: brand).contains(.china))
            #expect(requiresPin(brand: brand, region: .china))
        }

        @Test func `China has its own app credentials`() {
            for brand in [Brand.hyundai, .kia] {
                let china = CCSPAppCredentials.app(for: brand, in: .china)
                let india = CCSPAppCredentials.app(for: brand, in: .india)
                #expect(china.serviceId != india.serviceId)
                #expect(china.appId != india.appId)
                #expect(china.serviceSecret.isEmpty && china.stampKey.isEmpty)
                #expect(china.pushType == "APNS")
            }
        }

        // MARK: Login

        @Test(arguments: [
            (Brand.hyundai, "hyundai", "uars-h.hmgmobility.com.cn",
             "72b3d019-5bc7-443d-a437-08f307cf06e2", "b09e4d17-c30c-40f1-a1ec-8ac11d6665cf"),
            (.kia, "kia", "uars-k.hmgmobility.com.cn",
             "9d5df92a-06ae-435f-b459-8304f2efcc67", "5519a969-295f-4c5a-a27e-9d9fab2bd50c")
        ])
        func `Signs in through UARS`(
            brand: Brand, domain: String, uars: String, serviceId: String, appId: String
        ) async throws {
            stubSignIn(redirect: Sample.callback(host: uars))
            let result = try await client(brand: brand).login()

            #expect(result.accessToken == "ACCESS-SECRET")
            #expect(result.refreshToken == "REFRESH-SECRET")
            #expect(abs(result.expiresAt.timeIntervalSinceNow - 21600) < 60)
            #expect(StubServer.paths == [
                "GET /join/account/loginInit.do", "GET /api/v1/user/oauth2/authorize",
                "POST /api/v1/user/signin", "GET /join/ccsp/loginCallback.do"
            ])
            let ccapi = "prd.cn-ccapi.\(domain).com"
            #expect(StubServer.requests.map(\.host) == [uars, ccapi, ccapi, uars])
            #expect(StubServer.requests[0].query?.hasPrefix("cocd=H&deviceUuid=") == true)

            let query = try #require(StubServer.requests[1].query)
            #expect(query.hasPrefix("response_type=code&client_id=\(serviceId)&"))
            #expect(query.contains("redirect_uri=https://\(uars)%2Fjoin%2Fccsp%2FloginCallback.do&state="))
            #expect(query.hasSuffix("&lang=zh&scope=url.login"))

            // Base64url without padding, naming the device the first request did.
            let deviceUUID = try #require(queryValue("deviceUuid", ofRequest: 0))
            var state = try #require(queryValue("state", ofRequest: 1))
            #expect(!state.contains { "+/=".contains($0) })
            state = state.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
            state += String(repeating: "=", count: (4 - state.count % 4) % 4)
            let blob = try #require(Data(base64Encoded: state))
            #expect(String(bytes: blob, encoding: .utf8)
                == #"{"interfaceId":"UARS-COM-040","accUnqNo":"","deviceUuid":"\#(deviceUUID)","webRedirect":""}"#)

            let signIn = StubServer.requests[2]
            #expect(signIn.headers["ccsp-service-id"] == serviceId)
            #expect(signIn.headers["ccsp-application-id"] == appId)
            #expect(signIn.headers["Stamp"] == nil)
            #expect(signIn.headers["Authorization"] == nil)
            #expect(StubServer.json(2) == ["email": "owner@example.com", "password": "hunter2", "mobileNum": ""])
            #expect(StubServer.requests.allSatisfy {
                $0.headers["User-Agent"] == "BlueLink/109 CFNetwork/3896.100.1.2.1 Darwin/27.0.0"
            })
        }

        @Test func `Reads a callback page without a template literal`() async throws {
            stubSignIn(redirect: hyundaiCallback, page: Sample.pageWithoutTemplate)
            let result = try await client().login()
            #expect(result.accessToken == "ACCESS-SECRET")
        }

        @Test func `Callback page without tokens is an error`() async {
            stubSignIn(redirect: hyundaiCallback, page: "<html>var x = `{\"code\":1}`;</html>")
            await #expect(throws: APIError.self) { _ = try await client().login() }
        }

        @Test(arguments: [
            "https://example.com/join/ccsp/loginCallback.do?code=1",
            "http://uars-h.hmgmobility.com.cn/join/ccsp/loginCallback.do?code=1",
            "https://uars-k.hmgmobility.com.cn/join/ccsp/loginCallback.do?code=1",
            "https://uars-h.hmgmobility.com.cn@example.com/join/ccsp/loginCallback.do?code=1"
        ])
        func `A redirect off the UARS host is not fetched`(redirect: String) async {
            stubSignIn(redirect: redirect)
            let error = await #expect(throws: APIError.self) { _ = try await client().login() }
            #expect(error?.message.contains("unexpected") == true)
            #expect(StubServer.requests.count == 3)
        }

        @Test(arguments: [
            (200, "{}"), (400, #"{"errMsg":"no"}"#), (401, ""), (403, ""),
            (400, #"{"retCode":"F","resCode":"4010","resMsg":"Invalid request"}"#)
        ])
        func `No redirect means the sign-in was refused`(code: Int, body: String) async {
            StubServer.reset([
                "/loginInit.do": [(200, "")], "/oauth2/authorize": [(200, "")], "/user/signin": [(code, body)]
            ])
            let error = await #expect(throws: APIError.self) { _ = try await client().login() }
            #expect(error?.errorType == .invalidCredentials)
            #expect(error?.message.contains("SMS or WeChat") == true)
        }

        @Test(arguments: [
            (200, #"{"step":9,"upgrade":false}"#, "blocked"),
            (400, #"{"step":5,"upgrade":false}"#, "change your password"),
            (200, #"{"redirectUrl":"","step":4}"#, "updated terms")
        ])
        func `A sign-in step is named, not reported as a wrong password`(
            code: Int, body: String, hint: String
        ) async {
            StubServer.reset([
                "/loginInit.do": [(200, "")], "/oauth2/authorize": [(200, "")], "/user/signin": [(code, body)]
            ])
            let error = await #expect(throws: APIError.self) { _ = try await client().login() }
            #expect(error?.errorType == .general)
            #expect(error?.message.contains(hint) == true)
        }

        @Test(arguments: [
            (500, #"{"retCode":"F","resCode":"5001","resMsg":"internal error"}"#),
            (503, ""),
            (429, "{}"),
            (200, "<html>maintenance</html>"),
            (200, #"{"retCode":"F","resCode":"5091","resMsg":"Exceeds number of requests"}"#)
        ])
        func `A server fault is not reported as a wrong password`(code: Int, body: String) async {
            StubServer.reset([
                "/loginInit.do": [(200, "")], "/oauth2/authorize": [(200, "")], "/user/signin": [(code, body)]
            ])
            let error = await #expect(throws: APIError.self) { _ = try await client().login() }
            #expect(error?.errorType == .serverError)
        }

        @Test(arguments: [
            "https://example.com/other/page", "http://uars-h.hmgmobility.com.cn/join/ccsp/loginCallback.do"
        ])
        func `A callback that redirects off UARS is not read`(finalURL: String) async throws {
            stubSignIn(redirect: hyundaiCallback)
            StubServer.answeredFrom["/loginCallback.do"] = try #require(URL(string: finalURL))
            let error = await #expect(throws: APIError.self) { _ = try await client().login() }
            #expect(error?.message.contains("unexpected") == true)
        }

        @Test func `A token type other than Bearer is refused`() async {
            let page = Sample.page.replacingOccurrences(of: #""tokenType":"Bearer""#, with: #""tokenType":"MAC""#)
            stubSignIn(redirect: hyundaiCallback, page: page)
            let error = await #expect(throws: APIError.self) { _ = try await client().login() }
            #expect(error?.message.contains("token type") == true)
        }

        /// 502 is one of the statuses whose error text quotes the response.
        @Test(arguments: [200, 502])
        func `Sign-in logs and errors hold no tokens or profile`(callbackStatus: Int) async throws {
            stubSignIn(redirect: hyundaiCallback, callbackStatus: callbackStatus)
            let box = LogBox()
            var failure: (any Error)?
            do {
                _ = try await client(username: "13800000000", logs: box).login()
            } catch {
                failure = error
            }
            #expect((failure == nil) == (callbackStatus == 200))

            #expect(box.logs.count == 4)
            // Encoded, so that every field of an entry is checked.
            let entries = try #require(String(bytes: try JSONEncoder().encode(box.logs), encoding: .utf8))
            let logged = entries + (failure?.localizedDescription ?? "")
            for secret in [
                "ACCESS-SECRET", "REFRESH-SECRET", "UARS-SECRET", "CODE-SECRET", "NAME-SECRET", "QUERY-SECRET",
                "CODE-1", "STATE-1", "13800000000", "hunter2"
            ] {
                #expect(!logged.contains(secret), "\(secret) was logged")
            }
            #expect(box.logs.last?.url == "https://uars-h.hmgmobility.com.cn/join/ccsp/loginCallback.do")
        }

        @Test func `UARS keys are redacted`() {
            let redacted = SensitiveDataRedactor.redact(
                #"{"uarsToken":"a1","tokenCode":"b2","mobileNum":"13800000000"}"#
            )
            #expect(redacted == #"{"uarsToken":"[REDACTED]","tokenCode":"[REDACTED]","mobileNum":"[REDACTED]"}"#)
        }

        // MARK: Device registration

        @Test func `Registers without a stamp or token`() async throws {
            StubServer.reset(["/notifications/register": [(200, Sample.register)]])
            let client = client(brand: .kia)
            _ = try await client.registerDevice()

            let sent = try #require(StubServer.requests.first)
            #expect(sent.host == "prd.cn-ccapi.kia.com")
            #expect(sent.headers["Stamp"] == nil)
            #expect(sent.headers["Authorization"] == nil)
            #expect(sent.headers["ccsp-service-id"] == "9d5df92a-06ae-435f-b459-8304f2efcc67")
            let body = try #require(StubServer.json(0))
            #expect((body["providerDeviceId"] as? String)?.isEmpty == false)
            #expect((body["pushRegId"] as? String)?.count == 32)
            #expect(body["pushType"] as? String == "APNS")
            #expect(body["uuid"] != nil)
            #expect(client.configuration.deviceId == "DEVICE-2")
        }

        // MARK: Vehicles and status

        @Test func `Parses the China vehicle list`() async throws {
            StubServer.reset(["/vehicles": [(200, Sample.vehicles)]])
            let vehicle = try #require(try await client().fetchVehicles(authToken: token).first)
            #expect(vehicle.vin == "TESTVIN0000000001")
            #expect(vehicle.regId == "VEHICLE-1")
            #expect(vehicle.model == "库斯途")
            #expect(vehicle.fuelType == .gas)
            #expect(vehicle.marketOptions?.ccs2Supported == false)
            let sent = try #require(StubServer.requests.first)
            #expect(sent.headers["Authorization"] == "Bearer access-1")
            #expect(sent.headers["ccsp-device-id"] == "DEVICE-1")
            #expect(sent.headers["Stamp"] == nil)
        }

        @Test func `Reads the cached status`() async throws {
            StubServer.reset(["/status/latest": [(200, Sample.status)]])
            let status = try await client().fetchVehicleStatus(for: car(.electric), authToken: token, cached: true)

            #expect(StubServer.paths == ["GET /api/v1/spa/vehicles/VEHICLE-1/status/latest"])
            #expect(status.lockStatus == .locked)
            #expect(status.engineOn == false)
            #expect(status.evStatus?.charging == true)
            #expect(status.evStatus?.evRange.percentage == 55)
            #expect(status.evStatus?.evRange.range == Distance(length: 225, units: .kilometers))
            #expect(status.evStatus?.targetSocDC == 90)
            #expect(status.evStatus?.targetSocAC == 100)
            #expect(status.battery12V == 82)
            #expect(status.odometer == Distance(length: 8500, units: .kilometers))
            #expect(status.location.latitude == 31.2304)
            #expect(status.location.longitude == 121.4737)
            #expect(status.climateStatus.temperature == Temperature(value: 23, units: .celsius))
            // 14:00 in Shanghai
            #expect(status.syncDate == ISO8601DateFormatter().date(from: "2024-08-10T06:00:00Z"))
        }

        @Test func `Missing unit is kilometres and FFH is no reading`() throws {
            let status = try client().parseVehicleStatusResponse(Data(Sample.bareStatus.utf8), for: car())
            #expect(status.odometer == Distance(length: 13552, units: .kilometers))
            #expect(status.gasRange?.range == Distance(length: 500, units: .kilometers))
            let low = Temperature.Units.fahrenheit.convert(Temperature.minimum, to: .celsius)
            #expect(status.climateStatus.temperature == Temperature(value: low, units: .celsius))
        }

        @Test(arguments: [
            ("", nil), (#","evStatus":{"batteryCharge":false,"batteryPlugin":0}"#, nil),
            (#","evStatus":{"batteryStatus":0}"#, 0)
        ] as [(String, Double?)])
        func `A missing battery level is not an empty battery`(evStatus: String, level: Double?) throws {
            let body = #"{"retCode":"S","resMsg":{"status":{"doorLock":true\#(evStatus)}}}"#
            let status = try client().parseVehicleStatusResponse(Data(body.utf8), for: car(.electric))
            #expect(status.evStatus?.evRange.percentage == level)
        }

        @Test(arguments: [#"{}"#, #"{"status":{}}"#, #"{"doorLock":true}"#])
        func `Unrecognized status is an error, not a closed car`(message: String) {
            #expect(throws: APIError.self) {
                try client().parseVehicleStatusResponse(
                    Data(#"{"retCode":"S","resMsg":\#(message)}"#.utf8), for: car()
                )
            }
        }

        @Test func `Refresh wakes the car, then reads the snapshot`() async throws {
            // The wake's answer must not be what gets parsed.
            StubServer.reset(["/status": [(200, Sample.accepted)], "/status/latest": [(200, Sample.status)]])
            let status = try await client().fetchVehicleStatus(for: car(.electric), authToken: token, cached: false)
            #expect(StubServer.paths == [
                "GET /api/v1/spa/vehicles/VEHICLE-1/status", "GET /api/v1/spa/vehicles/VEHICLE-1/status/latest"
            ])
            #expect(status.odometer == Distance(length: 8500, units: .kilometers))
            let wake = StubServer.requests[0]
            #expect(wake.timeout == 90)
            #expect(wake.headers["Authorization"] == "Bearer access-1")
            #expect(wake.headers["ccsp-device-id"] == "DEVICE-1")
        }

        @Test func `A failed wake throws instead of returning the snapshot`() async {
            StubServer.reset(["/status": [(502, "")], "/status/latest": [(200, Sample.status)]])
            await #expect(throws: APIError.self) {
                _ = try await client().fetchVehicleStatus(for: car(), authToken: token, cached: false)
            }
            #expect(StubServer.requests.count == 1)
        }

        @Test func `CCS2 cars are refused before any request`() async {
            StubServer.reset([:])
            let status = await #expect(throws: APIError.self) {
                _ = try await client().fetchVehicleStatus(for: car(ccs2: true), authToken: token, cached: true)
            }
            let command = await #expect(throws: APIError.self) {
                try await client().sendCommand(for: car(ccs2: true), command: .lock, authToken: token)
            }
            #expect(status?.errorType == .featureNotSupported)
            #expect(command?.errorType == .featureNotSupported)
            #expect(StubServer.requests.isEmpty)
        }

        /// A European car served only through CCS2 answers like this when the
        /// vehicle list doesn't mark it (hyundai_kia_connect_api#1546).
        @Test(arguments: [true, false])
        func `An unavailable status says the car may use CCS2`(cached: Bool) async {
            let answer = (503, #"{"retCode":"F","resCode":"5031","resMsg":"Unavailable remote control"}"#)
            StubServer.reset(["/status": [answer], "/status/latest": [answer]])
            let error = await #expect(throws: APIError.self) {
                _ = try await client().fetchVehicleStatus(for: car(), authToken: token, cached: cached)
            }
            #expect(error?.message.contains("CCS2") == true)
            // It can also be a passing fault, which the app retries.
            #expect(error?.errorType == .serverError)
        }

        // MARK: Commands

        @Test(arguments: [(true, "close"), (false, "open")])
        func `Lock and unlock use the access token`(lock: Bool, action: String) async throws {
            StubServer.reset(["/control/door": [(200, Sample.accepted)]])
            try await client().sendCommand(for: car(), command: lock ? .lock : .unlock, authToken: token)
            #expect(StubServer.paths == ["POST /api/v1/spa/vehicles/VEHICLE-1/control/door"])
            #expect(StubServer.json(0) == ["action": action, "deviceId": "DEVICE-1"])
            #expect(StubServer.requests[0].headers["Authorization"] == "Bearer access-1")
            #expect(StubServer.requests[0].headers["ccuCCS2ProtocolSupport"] == "0")
        }

        @Test(arguments: [(true, "start"), (false, "stop")])
        func `Charging uses the access token`(start: Bool, action: String) async throws {
            StubServer.reset(["/control/charge": [(200, Sample.accepted)]])
            try await client().sendCommand(
                for: car(.electric), command: start ? .startCharge : .stopCharge, authToken: token
            )
            #expect(StubServer.paths == ["POST /api/v1/spa/vehicles/VEHICLE-1/control/charge"])
            #expect(StubServer.json(0) == ["action": action, "deviceId": "DEVICE-1"])
            #expect(StubServer.requests[0].headers["Authorization"] == "Bearer access-1")
        }

        @Test func `Charge limits are set for DC and AC`() async throws {
            StubServer.reset(["/charge/target": [(200, Sample.accepted)]])
            try await client().sendCommand(
                for: car(.electric), command: .setTargetSOC(acLevel: 90, dcLevel: 80), authToken: token
            )
            #expect(StubServer.paths == ["POST /api/v1/spa/vehicles/VEHICLE-1/charge/target"])
            #expect(StubServer.json(0) == ["targetSOClist": [
                ["plugType": 0, "targetSOClevel": 80], ["plugType": 1, "targetSOClevel": 90]
            ]])
        }

        @Test func `Climate start sends the China payload`() async throws {
            StubServer.reset(["/control/engine": [(200, Sample.accepted)]])
            var options = ClimateOptions(preferredUnits: .celsius)
            options.temperature = Temperature(value: 21, units: .celsius)
            options.defrost = true
            try await client().sendCommand(for: car(), command: .startClimate(options), authToken: token)
            #expect(StubServer.paths == ["POST /api/v1/spa/vehicles/VEHICLE-1/control/engine"])
            #expect(StubServer.json(0) == [
                "action": "start", "hvacType": 1, "tempCode": "0EH", "unit": "C",
                "options": ["defrost": true, "heating1": 0]
            ])
            #expect(StubServer.requests[0].headers["Authorization"] == "Bearer access-1")
        }

        @Test(arguments: [(true, 0, 2), (false, 1, 3), (true, 1, 4)])
        func `Climate start sends the wheel and rear window heat`(
            rearDefrost: Bool, wheel: Int, heating: Int
        ) async throws {
            StubServer.reset(["/control/engine": [(200, Sample.accepted)]])
            var options = ClimateOptions(preferredUnits: .celsius)
            options.rearDefrostEnabled = rearDefrost
            options.steeringWheel = wheel
            try await client().sendCommand(for: car(), command: .startClimate(options), authToken: token)
            let sent = try #require(StubServer.json(0)?["options"] as? NSDictionary)
            #expect(sent["heating1"] as? Int == heating)
        }

        @Test func `Climate stop goes to v2 with a PIN control token`() async throws {
            StubServer.reset([
                "/user/pin": [(200, Sample.controlToken)], "/control/engine": [(200, Sample.accepted)]
            ])
            try await client().sendCommand(for: car(), command: .stopClimate, authToken: token)

            #expect(StubServer.paths == ["PUT /api/v1/user/pin", "POST /api/v2/spa/vehicles/VEHICLE-1/control/engine"])
            #expect(StubServer.requests[0].query == nil)
            #expect(StubServer.requests[0].headers["Authorization"] == "Bearer access-1")
            #expect(StubServer.json(0) == ["deviceId": "DEVICE-1", "pin": "1234"])
            #expect(StubServer.json(1) == ["action": "stop"])
            #expect(StubServer.requests[1].headers["Authorization"] == "Bearer control-1")
            #expect(StubServer.requests[1].headers["AuthorizationCCSP"] == "Bearer control-1")
            #expect(StubServer.requests[1].headers["ccuCCS2ProtocolSupport"] == "0")
            #expect(StubServer.requests[1].headers["Stamp"] == nil)
        }

        @Test func `Invalid device id re-registers and retries once`() async throws {
            StubServer.reset([
                "/control/door": [(400, Sample.badDevice), (200, Sample.accepted)],
                "/notifications/register": [(200, Sample.register)]
            ])
            try await client().sendCommand(for: car(), command: .lock, authToken: token)
            #expect(StubServer.requests.count == 3)
            #expect(StubServer.json(2) == ["action": "close", "deviceId": "DEVICE-2"])
        }
    }
}
