//
//  CoreEnums.swift
//  BetterBlueKit
//
//  Core enums and utility functions
//

import Foundation

// MARK: - Core Enums

public enum Brand: String, Codable, CaseIterable, Sendable {
    case hyundai, kia, genesis, fake

    public var displayName: String {
        switch self {
        case .hyundai: "Hyundai"
        case .kia: "Kia"
        case .genesis: "Genesis"
        case .fake: "Fake (Testing)"
        }
    }

    public static func availableBrands(for username: String = "", password: String = "") -> [Brand] {
        #if DEBUG
            return Brand.allCases
        #else
            if isTestAccount(username: username, password: password) {
                return Brand.allCases
            }
            return [.hyundai, .kia, .genesis]
        #endif
    }

    public static func hyundaiBaseUrl(region: Region) -> String {
        switch region {
        case .usa: return "https://api.telematics.hyundaiusa.com"
        case .canada: return "https://mybluelink.ca"
        case .europe: return "https://prd.eu-ccapi.hyundai.com:8080"
        case .australia: return "https://au-apigw.ccs.hyundai.com.au:8080"
        case .newZealand: return ""
        case .china: return "https://prd.cn-ccapi.hyundai.com"
        case .india: return "https://prd.in-ccapi.hyundai.connected-car.io:8080"
        case .japan: return "https://ccs-apigw.hyundaijapan.com:8080"
        case .brazil: return "https://br-ccapi.hyundai.com.br"
        }
    }

    public static func kiaBaseUrl(region: Region) -> String {
        switch region {
        case .usa: return "https://api.owners.kia.com"
        case .canada: return "https://kiaconnect.ca"
        case .europe: return "https://prd.eu-ccapi.kia.com:8080"
        case .australia, .newZealand: return "https://au-apigw.ccs.kia.com.au:8082"
        case .china: return "https://prd.cn-ccapi.kia.com"
        case .india: return "https://prd.in-ccapi.kia.connected-car.io:8080"
        case .japan: return "" // Kia has no connected service in Japan
        case .brazil: return "" // No Kia service is known there.
        }
    }
}

public func isTestAccount(username: String, password: String) -> Bool {
    username.lowercased() == "testaccount@betterblue.com" && password == "betterblue"
}

public enum FuelType: String, CaseIterable, Codable, Sendable {
    case gas
    case electric
    case phev

    public init(number: Int) {
        self = switch number {
        case 0: .gas
        case 1: .phev
        case 2: .electric
        default: .gas
        }
    }

    /// Whether this fuel type has electric/EV capability (true for both pure EV and PHEV)
    public var hasElectricCapability: Bool {
        self != .gas
    }
}

public enum Region: String, CaseIterable, Codable, Sendable {
    case usa = "US", canada = "CA", europe = "EU"
    case australia = "AU", china = "CN", india = "IN", newZealand = "NZ", japan = "JP", brazil = "BR"

    /// Genesis is configured for Canada, Europe, and Australia (their own hosts) and the
    /// USA (the Hyundai USA host — the two brands share one US backend).
    public func apiBaseURL(for brand: Brand) -> String {
        switch brand {
        case .hyundai:
            return Brand.hyundaiBaseUrl(region: self)
        case .kia:
            return Brand.kiaBaseUrl(region: self)
        case .genesis:
            switch self {
            case .canada: return "https://genesisconnect.ca"
            case .usa: return Brand.hyundaiBaseUrl(region: .usa)
            case .australia: return "https://au-apigw-genesis.ccs.hyundai.com.au:8081"
            case .europe: return "https://prd-eu-ccapi.genesis.com"
            default: return ""
            }
        case .fake:
            return "https://fake.api.testing.com"
        }
    }

    public var displayName: String {
        switch self {
        case .usa: "USA"
        case .canada: "Canada"
        case .europe: "Europe"
        case .australia: "Australia"
        case .china: "China"
        case .india: "India"
        case .newZealand: "New Zealand"
        case .japan: "Japan"
        case .brazil: "Brazil"
        }
    }
}

public enum VehicleMarketOptions: Codable, Equatable, Sendable {
    case hyundaiEurope(ccs2Supported: Bool)
    case kiaEurope(ccs2Supported: Bool)
    case generic

    var ccs2Supported: Bool {
        switch self {
        case let .hyundaiEurope(ccs2Supported), let .kiaEurope(ccs2Supported):
            return ccs2Supported
        case .generic:
            return false
        }
    }
}
