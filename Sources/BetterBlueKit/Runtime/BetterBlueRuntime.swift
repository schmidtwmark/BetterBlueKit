//
//  BetterBlueRuntime.swift
//  BetterBlueKit
//
//  Platform-agnostic runtime diagnostics and TLS CA bundle configuration
//  for environments where FoundationNetworking (libcurl) cannot discover
//  the host OS trust store automatically (e.g., Android).
//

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

/// Snapshot of the host platform and BetterBlueKit runtime environment.
public struct BetterBluePlatformInfo: Codable, Equatable, Sendable {
    public let library: String
    public let operatingSystem: String
    public let architecture: String
    public let caBundlePath: String?

    public init(
        library: String,
        operatingSystem: String,
        architecture: String,
        caBundlePath: String?
    ) {
        self.library = library
        self.operatingSystem = operatingSystem
        self.architecture = architecture
        self.caBundlePath = caBundlePath
    }
}

/// Platform-agnostic runtime configuration helpers.
public enum BetterBlueRuntime {
    private final class State: @unchecked Sendable {
        private let lock = NSLock()
        private var caBundlePath: String?

        func getCABundlePath() -> String? {
            lock.lock()
            defer { lock.unlock() }
            return caBundlePath
        }

        func setCABundlePath(_ path: String?) {
            lock.lock()
            defer { lock.unlock() }
            caBundlePath = path
        }
    }

    private static let state = State()

    /// Operating system identifier for the compiled binary.
    public static var operatingSystem: String {
        #if os(Android)
        "android"
        #elseif os(iOS)
        "ios"
        #elseif os(macOS)
        "macos"
        #elseif os(watchOS)
        "watchos"
        #elseif os(tvOS)
        "tvos"
        #elseif os(visionOS)
        "visionos"
        #elseif os(Linux)
        "linux"
        #elseif os(Windows)
        "windows"
        #elseif os(WASI)
        "wasi"
        #elseif os(FreeBSD)
        "freebsd"
        #elseif os(OpenBSD)
        "openbsd"
        #else
        "unknown"
        #endif
    }

    /// CPU architecture identifier for the compiled binary.
    public static var architecture: String {
        #if arch(arm64)
        "arm64"
        #elseif arch(x86_64)
        "x86_64"
        #elseif arch(arm)
        "arm"
        #elseif arch(i386)
        "x86"
        #elseif arch(wasm32)
        "wasm32"
        #else
        "unknown"
        #endif
    }

    /// Current runtime platform snapshot.
    public static var platformInfo: BetterBluePlatformInfo {
        BetterBluePlatformInfo(
            library: "BetterBlueKit",
            operatingSystem: operatingSystem,
            architecture: architecture,
            caBundlePath: state.getCABundlePath()
        )
    }

    /// Configures a PEM CA certificate bundle path for non-Apple networking
    /// stacks (`FoundationNetworking` / `libcurl` / OpenSSL).
    ///
    /// On Apple platforms, `URLSession` uses the OS trust store automatically,
    /// so this is a safe no-op returning `true`.
    /// On Android, Linux, Windows, and BSD, call this before creating any
    /// `URLSession` or executing requests when the OS CA store is not in
    /// libcurl's compiled default location (e.g., pass a PEM bundle exported
    /// from Android's `TrustManagerFactory`).
    @discardableResult
    public static func configureCACertificates(bundlePath: String) -> Bool {
        guard !bundlePath.isEmpty else { return false }

        #if canImport(Darwin)
        state.setCABundlePath(bundlePath)
        return true
        #else
        guard FileManager.default.fileExists(atPath: bundlePath) else {
            return false
        }
        #if canImport(WinSDK)
        let r1 = _putenv_s("CURL_CA_BUNDLE", bundlePath)
        let r2 = _putenv_s("SSL_CERT_FILE", bundlePath)
        guard r1 == 0 && r2 == 0 else { return false }
        #elseif canImport(Android) || canImport(Glibc) || canImport(Musl)
        let r1 = setenv("CURL_CA_BUNDLE", bundlePath, 1)
        let r2 = setenv("SSL_CERT_FILE", bundlePath, 1)
        guard r1 == 0 && r2 == 0 else { return false }
        #endif
        state.setCABundlePath(bundlePath)
        return true
        #endif
    }
}
