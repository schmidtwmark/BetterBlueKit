//
//  APIClientFactory.swift
//  BetterBlueKit
//
//  Factory for creating region and brand-specific API clients
//

import Foundation

// MARK: - API Client Factory

/// Creates the appropriate API client for a given brand and region.
/// This factory handles the core Hyundai/Kia/Genesis clients but NOT:
/// - Fake/testing clients (app-specific)
/// - Caching wrappers (app-specific)
/// Those should be handled by the consuming application.
@MainActor
public func createBetterBlueKitAPIClient(
    configuration: APIClientConfiguration
) throws -> any APIClientProtocol {
    switch configuration.brand {
    case .hyundai:
        return try createHyundaiClient(configuration: configuration)
    case .kia:
        return try createKiaClient(configuration: configuration)
    case .genesis:
        return try createGenesisClient(configuration: configuration)
    case .fake:
        throw APIError.regionNotSupported(
            "Fake brand is not supported by BetterBlueKit API client factory"
        )
    }
}

// MARK: - Hyundai Client Creation

@MainActor
private func createHyundaiClient(configuration: APIClientConfiguration) throws -> any APIClientProtocol {
    switch configuration.region {
    case .usa:
        return HyundaiUSAAPIClient(configuration: configuration)
    case .canada:
        return HyundaiCanadaAPIClient(configuration: configuration)
    case .europe:
        return HyundaiEuropeAPIClient(configuration: configuration)
    case .india:
        return HyundaiIndiaAPIClient(configuration: configuration)
    case .australia:
        return HyundaiAustraliaAPIClient(configuration: configuration)
    case .japan:
        return HyundaiJapanAPIClient(configuration: configuration)
    case .brazil:
        return HyundaiBrazilAPIClient(configuration: configuration)
    case .china:
        return HyundaiChinaAPIClient(configuration: configuration)
    case .newZealand:
        throw APIError.regionNotSupported(
            "\(Brand.hyundai.displayName) is not yet supported in \(configuration.region.rawValue)"
        )
    }
}

// MARK: - Genesis Client Creation

@MainActor
private func createGenesisClient(configuration: APIClientConfiguration) throws -> any APIClientProtocol {
    switch configuration.region {
    case .usa:
        // Genesis USA shares Hyundai USA's backend; the client switches
        // its brandIndicator and quirks on `configuration.brand`.
        return HyundaiUSAAPIClient(configuration: configuration)
    case .canada:
        return GenesisCanadaAPIClient(configuration: configuration)
    case .europe:
        return GenesisEuropeAPIClient(configuration: configuration)
    case .australia:
        return HyundaiAustraliaAPIClient(configuration: configuration)
    case .china, .india, .newZealand, .japan, .brazil:
        throw APIError.regionNotSupported(
            "\(Brand.genesis.displayName) is not yet supported in \(configuration.region.rawValue)"
        )
    }
}

// MARK: - Kia Client Creation

@MainActor
private func createKiaClient(configuration: APIClientConfiguration) throws -> any APIClientProtocol {
    switch configuration.region {
    case .usa:
        return KiaUSAAPIClient(configuration: configuration)
    case .canada:
        // Kia Canada shares Hyundai Canada's API; the client switches its
        // host and headers on `configuration.brand`.
        return HyundaiCanadaAPIClient(configuration: configuration)
    case .europe:
        return KiaEuropeAPIClient(configuration: configuration)
    case .india:
        // Kia India shares Hyundai India's backend; the client switches its
        // host and app credentials on `configuration.brand`.
        return HyundaiIndiaAPIClient(configuration: configuration)
    case .australia, .newZealand:
        // As with India, one client serves every brand and region on this API.
        return HyundaiAustraliaAPIClient(configuration: configuration)
    case .china:
        // One client serves both brands here too.
        return HyundaiChinaAPIClient(configuration: configuration)
    case .japan, .brazil:
        throw APIError.regionNotSupported(
            "\(Brand.kia.displayName) is not yet supported in \(configuration.region.rawValue)"
        )
    }
}

// MARK: - Region Support Queries

/// Returns the list of supported regions for a given brand.
public func supportedRegions(for brand: Brand) -> [Region] {
    switch brand {
    case .hyundai:
        return [.usa, .canada, .europe, .india, .australia, .japan, .china, .brazil]
    case .kia:
        return [.usa, .canada, .europe, .india, .australia, .newZealand, .china]
    case .genesis:
        return [.usa, .canada, .europe, .australia]
    case .fake:
        return Region.allCases
    }
}

public func betaRegions(for brand: Brand) -> [Region] {
    switch brand {
    case .hyundai:
        return [.canada, .europe, .india, .australia, .japan, .china, .brazil]
    case .kia:
        return [.canada, .europe, .india, .australia, .newZealand, .china]
    case .genesis:
        return [.usa, .canada, .europe, .australia]
    default: return []
    }
}

/// Whether a given brand/region pair requires the user to supply a
/// Bluelink / Kia Connect service PIN at account-setup time. UIs
/// can call this to show/hide the PIN field on the add-account form.
///
/// Today the gating is hardcoded:
///   - Hyundai USA / Canada / EU / India / Australia / Japan / China
///   - Kia Canada / EU / India / Australia / New Zealand / China
///   - Genesis USA / Canada / EU / Australia
///
/// Kia USA and Fake authenticate without a PIN. Hyundai Brazil needs none
/// either: it has no remote commands yet, so nothing there uses one.
public func requiresPin(brand: Brand, region: Region) -> Bool {
    switch (brand, region) {
    case (.hyundai, .usa),
         (.hyundai, .canada),
         (.hyundai, .europe),
         (.hyundai, .india),
         (.hyundai, .australia),
         (.hyundai, .japan),
         (.hyundai, .china),
         (.kia, .canada),
         (.kia, .europe),
         (.kia, .india),
         (.kia, .australia),
         (.kia, .newZealand),
         (.kia, .china),
         (.genesis, .usa),
         (.genesis, .canada),
         (.genesis, .europe),
         (.genesis, .australia):
        return true
    default:
        return false
    }
}
