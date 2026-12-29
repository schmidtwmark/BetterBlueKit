//
//  PlatformAgnosticTests.swift
//  BetterBlueKitTests
//
//  Verifies cross-platform runtime helpers, non-MainActor execution,
//  safe TroubleshootingDocument loading, pure-Swift RSA, and the
//  platform-agnostic C-ABI facade (BetterBlueKitC).
//

import BetterBlueKitC
import Foundation
import Testing
@testable import BetterBlueKit

@Suite("Platform-Agnostic & C-ABI")
struct PlatformAgnosticTests {

    @Test("Clients construct and report capabilities synchronously off MainActor")
    func clientConstructionOffMainActor() async throws {
        let result = try await Task.detached { () throws -> (String, Bool, Bool) in
            let config = APIClientConfiguration(
                region: .usa,
                brand: .kia,
                username: "driver@example.com",
                password: "secret",
                pin: "",
                accountId: UUID()
            )
            let client = try createBetterBlueKitAPIClient(configuration: config)
            let deviceId = try await client.registerDevice()
            return (client.optionalFeaturesSupported().map(\.rawValue).joined(separator: ","), client.supportsMFA(), deviceId != nil)
        }.value

        #expect(result.0.contains("mfa"))
        #expect(result.1 == true)
        #expect(result.2 == true)
    }

    @Test("BetterBlueRuntime reports platform metadata and rejects missing CA path")
    func runtimeInfoAndCAConfig() throws {
        let info = BetterBlueRuntime.platformInfo
        #expect(info.library == "BetterBlueKit")
        #expect(!info.operatingSystem.isEmpty)
        #expect(info.operatingSystem != "unknown")
        #expect(!info.architecture.isEmpty)
        #expect(info.architecture != "unknown")

        #if !canImport(Darwin)
        #expect(BetterBlueRuntime.configureCACertificates(bundlePath: "/nonexistent/path/cacerts.pem") == false)
        #endif
    }

    @Test("TroubleshootingDocument never traps even when invoked without Apple Bundle")
    func troubleshootingDocumentSafeAccess() {
        let markdown = TroubleshootingDocument.markdown
        #expect(!markdown.isEmpty)
    }

    @Test("Pure-Swift RSA PKCS#1 v1.5 produces properly sized ciphertext on all platforms")
    func pureSwiftRSACrossPlatform() throws {
        // 512-bit RSA modulus (64 bytes, high bit set) and e = 65537.
        let modulusHex =
            "d4b7b0e83a1c9f6241d8a3f90b7e12c56a4d89e1f30b2c4789a5d6e3f10428b9" +
            "7c5e3a19b2d4f6081a3c5e7092b4d6f8a0c2e406183a5c7e90b2d4f6a8c0e2f1"
        var modulus = Data()
        var idx = modulusHex.startIndex
        while idx < modulusHex.endIndex {
            let next = modulusHex.index(idx, offsetBy: 2)
            modulus.append(try #require(UInt8(modulusHex[idx..<next], radix: 16)))
            idx = next
        }
        let exponent = Data([0x01, 0x00, 0x01])
        let c1 = try #require(
            APIClientBase.rsaEncryptPKCS1PureSwift(
                plaintext: Data("test-password".utf8),
                modulus: modulus,
                exponent: exponent
            )
        )
        let c2 = try #require(
            APIClientBase.rsaEncryptPKCS1PureSwift(
                plaintext: Data("test-password".utf8),
                modulus: modulus,
                exponent: exponent
            )
        )
        #expect(c1.count == modulus.count)
        // Random PKCS#1 v1.5 padding means two encryptions of the same plaintext differ.
        #expect(c1 != c2)
    }

    @Test("C-ABI metadata queries match Swift API")
    func cAbiMetadataQueries() throws {
        #expect(bbk_init(nil) == true)

        let rawVersion = BetterBlueKitC.bbk_version()
        let versionPtr = try #require(rawVersion)
        defer { BetterBlueKitC.bbk_string_free(versionPtr) }
        let versionData = Data(String(cString: versionPtr).utf8)
        let info = try JSONDecoder().decode(BetterBluePlatformInfo.self, from: versionData)
        #expect(info.library == "BetterBlueKit")

        let rawRegions = BetterBlueKitC.bbk_supported_regions("hyundai")
        let regionsPtr = try #require(rawRegions)
        defer { BetterBlueKitC.bbk_string_free(regionsPtr) }
        let regions = try JSONDecoder().decode([String].self, from: Data(String(cString: regionsPtr).utf8))
        #expect(regions == supportedRegions(for: .hyundai).map(\.rawValue))

        let rawBeta = BetterBlueKitC.bbk_beta_regions("genesis")
        let betaPtr = try #require(rawBeta)
        defer { BetterBlueKitC.bbk_string_free(betaPtr) }
        let beta = try JSONDecoder().decode([String].self, from: Data(String(cString: betaPtr).utf8))
        #expect(beta == betaRegions(for: .genesis).map(\.rawValue))

        #expect(BetterBlueKitC.bbk_requires_pin("hyundai", "US") == true)
        #expect(BetterBlueKitC.bbk_requires_pin("kia", "US") == false)
        #expect(BetterBlueKitC.bbk_requires_pin("unknown", "US") == false)

        let rawTroubleshooting = BetterBlueKitC.bbk_troubleshooting_markdown()
        let troubleshootingPtr = try #require(rawTroubleshooting)
        defer { BetterBlueKitC.bbk_string_free(troubleshootingPtr) }
        #expect(!String(cString: troubleshootingPtr).isEmpty)
    }

    @Test("C-ABI client lifecycle, optional features, async registerDevice, and error handling")
    func cAbiClientLifecycle() async throws {
        var errPtr: UnsafeMutablePointer<CChar>?
        let badHandle = BetterBlueKitC.bbk_client_create("{\"brand\":\"invalid\",\"region\":\"US\",\"username\":\"a\",\"password\":\"b\"}", nil, nil, &errPtr)
        #expect(badHandle == 0)
        let unwrappedErr = try #require(errPtr)
        let errText = String(cString: unwrappedErr)
        BetterBlueKitC.bbk_string_free(unwrappedErr)
        #expect(errText.contains("Unsupported brand"))

        let configJSON = """
        {
          "brand": "kia",
          "region": "US",
          "username": "driver@example.com",
          "password": "secret",
          "pin": "",
          "redactPII": true
        }
        """
        errPtr = nil
        let handle = BetterBlueKitC.bbk_client_create(configJSON, nil, nil, &errPtr)
        #expect(handle != 0)
        #expect(errPtr == nil)
        defer { BetterBlueKitC.bbk_client_destroy(handle) }

        let rawFeatures = BetterBlueKitC.bbk_client_optional_features(handle)
        let featuresPtr = try #require(rawFeatures)
        defer { BetterBlueKitC.bbk_string_free(featuresPtr) }
        let features = try JSONDecoder().decode([String].self, from: Data(String(cString: featuresPtr).utf8))
        #expect(features.contains("mfa"))

        final class CallbackBox: @unchecked Sendable {
            var continuation: CheckedContinuation<(Bool, String), Never>?
        }

        let (ok, payload): (Bool, String) = await withCheckedContinuation { continuation in
            let box = CallbackBox()
            box.continuation = continuation
            let retained = Unmanaged.passRetained(box).toOpaque()
            BetterBlueKitC.bbk_client_register_device(handle, retained) { ctx, ok, payloadPtr in
                guard let ctx else { return }
                let box = Unmanaged<CallbackBox>.fromOpaque(ctx).takeRetainedValue()
                let text = payloadPtr.map { String(cString: $0) } ?? ""
                box.continuation?.resume(returning: (ok, text))
            }
        }
        #expect(ok == true)
        #expect(payload.contains("deviceId"))
    }
}
