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
    case .australia, .china:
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
    case .europe, .australia, .china, .india:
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
    case .europe:
        return KiaEuropeAPIClient(configuration: configuration)
    case .india:
        // Kia India shares Hyundai India's backend; the client switches its
        // host and app credentials on `configuration.brand`.
        return HyundaiIndiaAPIClient(configuration: configuration)
    case .canada, .australia, .china:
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
        return [.usa, .canada, .europe, .india]
    case .kia:
        return [.usa, .europe, .india]
    case .genesis:
        return [.usa, .canada]
    case .fake:
        return Region.allCases
    }
}

public func betaRegions(for brand: Brand) -> [Region] {
    switch brand {
    case .hyundai:
        return [.canada, .europe, .india]
    case .kia:
        return [.europe, .india]
    case .genesis:
        return [.usa, .canada]
    default: return []
    }
}

/// Whether a given brand/region pair requires the user to supply a
/// Bluelink / Kia Connect service PIN at account-setup time. UIs
/// can call this to show/hide the PIN field on the add-account form.
///
/// Today the gating is hardcoded:
///   - Hyundai USA / Canada / EU / India
///   - Kia EU / India
///   - Genesis USA / Canada
///
/// Kia USA and Fake authenticate without a PIN.
public func requiresPin(brand: Brand, region: Region) -> Bool {
    switch (brand, region) {
    case (.hyundai, .usa),
         (.hyundai, .canada),
         (.hyundai, .europe),
         (.hyundai, .india),
         (.kia, .europe),
         (.kia, .india),
         (.genesis, .usa),
         (.genesis, .canada):
        return true
    default:
        return false
    }
}
