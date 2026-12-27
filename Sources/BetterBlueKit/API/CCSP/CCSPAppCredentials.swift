//
//  CCSPAppCredentials.swift
//  BetterBlueKit
//
//  App credentials for the CCSP backends that still use the plain
//  email/password signin (India, Australia and New Zealand). These identify the official
//  app, not a user: they are the same for everyone and are published in
//  hyundai_kia_connect_api (KiaUvoApiIN / KiaUvoApiAU).
//

struct CCSPAppCredentials {
    /// `ccsp-service-id` header, also the OAuth client id.
    let serviceId: String
    let serviceSecret: String
    /// `ccsp-application-id` header and stamp message prefix.
    let appId: String
    /// Base64 XOR pad for the `Stamp` header.
    let stampKey: String
    /// `pushType` sent during device registration.
    let pushType: String

    static func app(for brand: Brand, in region: Region) -> CCSPAppCredentials {
        switch (region, brand) {
        case (.australia, .kia): kiaAustralia
        case (.australia, .genesis): genesisAustralia
        case (.australia, _): hyundaiAustralia
        case (.newZealand, _): kiaNewZealand
        case (_, .kia): kiaIndia
        default: hyundaiIndia
        }
    }

    private static let hyundaiIndia = CCSPAppCredentials(
        serviceId: "e5b3f6d0-7f83-43c9-aff3-a254db7af368",
        serviceSecret: "5JFOCr6C24OfOzlDqZp7EwqrkL0Ww04UaxcDiE6Ud3qI5SE4",
        appId: "5a27df80-4ca1-4154-8c09-6f4029d91cf7",
        stampKey: "RFtoRq/vDXJmRndoZaZQyfOot7OrIqGVFj96iY2WL3yyH5Z/pUvlUhqmCxD2t+D65SQ=",
        pushType: "GCM"
    )

    private static let kiaIndia = CCSPAppCredentials(
        serviceId: "d0fe4855-7527-4be0-ab6e-a481216c705d",
        serviceSecret: "SHoTtXpyfbYmP3XjNA6BrtlDglypPWj920PtKBJPfleHEYpU",
        appId: "00000000-69cd-4660-b75d-277ae15379dd",
        stampKey: "pdfn/jCrrEcxH6Jnak/1O/DaD+HjVh0P6z/BHWNoUKQtT0aLcYwer8BxQOoiHXSyMtBV",
        pushType: "APNS"
    )

    private static let hyundaiAustralia = CCSPAppCredentials(
        serviceId: "855c72df-dfd7-4230-ab03-67cbf902bb1c",
        serviceSecret: "e6fbwHM32YNbhQl0pviaPp3rf4t3S6k91eceA3MJLdbdThCO",
        appId: "f9ccfdac-a48d-4c57-bd32-9116963c24ed",
        stampKey: "nGDHng3k4Cg9gWV+C+A6Yk/ecDopUNTkGmDpr2qVKAQXx9bvY2/YLoHPfObliK32mZQ=",
        pushType: "GCM"
    )

    private static let kiaAustralia = CCSPAppCredentials(
        serviceId: "8acb778a-b918-4a8d-8624-73a0beb64289",
        serviceSecret: "7ScMMm6fEYXdiEPCxaPaQmgeYdlUrfwoh4AfXGOzYIS2Cu9T",
        appId: "4ad4dcde-be23-48a8-bc1c-91b94f5c06f8",
        stampKey: "SGGCDRvrzmRa2WTNFQPUaNfSFdtPklZ48xUuVckigYasxmeOQqVgCAC++YNrI1vVabI=",
        pushType: "GCM"
    )

    private static let genesisAustralia = CCSPAppCredentials(
        serviceId: "c56c78de-b2c2-4831-b776-7bb6830eea97",
        serviceSecret: "xs5j2V7FbQyS2w0hTFADamDTHCpMy1QJHX0VD6HIORn8KPR4",
        appId: "e4bfae6c-ba94-4226-b545-72a08d85944f",
        stampKey: "Z31R4ngT9T1snjynGKRcSFMadGU7uBn4U7oJ4r0DyDLPvsSzf+g/m3zTq2chbyI=",
        pushType: "GCM"
    )

    private static let kiaNewZealand = CCSPAppCredentials(
        serviceId: "4ab606a7-cea4-48a0-a216-ed9c14a4a38c",
        serviceSecret: "0haFqXTkKktNKfzkxhZ0aku31i74g0yQFm5od2mz4LdI5mLY",
        appId: "97745337-cac6-4a5b-afc3-e65ace81c994",
        stampKey: "SGGCDRvrzmRa2WTNFQPUaC1OsnAhQgPgcQETEfbY8abEjR/ICXK0p+Rayw5tHCGyiUA=",
        pushType: "GCM"
    )
}
