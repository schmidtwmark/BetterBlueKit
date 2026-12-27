//
//  CCSPAppCredentials.swift
//  BetterBlueKit
//
//  App credentials for the CCSP backends that still use the plain
//  email/password signin (India, Australia, New Zealand, Japan, China and
//  Brazil). These identify the official app, not a user: they are the same
//  for everyone and are published in hyundai_kia_connect_api (KiaUvoApiIN /
//  KiaUvoApiAU / KiaUvoApiCN / HyundaiBlueLinkApiBR). Japan's are from the
//  MIT-licensed `hyundai_jp` Home Assistant integration.
//

struct CCSPAppCredentials {
    /// `ccsp-service-id` header, also the OAuth client id.
    let serviceId: String
    let serviceSecret: String
    /// `ccsp-application-id` header and stamp message prefix.
    let appId: String
    /// Base64 XOR pad for the `Stamp` header; empty where none is sent.
    let stampKey: String
    /// `pushType` sent during device registration.
    let pushType: String

    static func app(for brand: Brand, in region: Region) -> CCSPAppCredentials {
        switch (region, brand) {
        // Hyundai only: Kia runs no connected service in Japan or Brazil.
        case (.japan, _): hyundaiJapan
        case (.brazil, _): hyundaiBrazil
        case (.australia, .kia): kiaAustralia
        case (.australia, .genesis): genesisAustralia
        case (.australia, _): hyundaiAustralia
        case (.newZealand, _): kiaNewZealand
        case (.china, .kia): kiaChina
        case (.china, _): hyundaiChina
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

    private static let hyundaiJapan = CCSPAppCredentials(
        serviceId: "e084c0e4-fcfe-47e3-99c9-36eb93593737",
        serviceSecret: "1Yqexvx7MlbKw6aAobMEl2jAQoA0mQXrWQ5IjHOO7O4YDtdG",
        appId: "8be122e0-b0d9-40b5-a46e-67b25194ba88",
        stampKey: "yGeH2vkxepxXpBulEUnI04QXO3CM9oT4E20p+AB8lqHuRZmVEfdQlJmzBX5z5pk=",
        pushType: "GCM"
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

    // China has no client secret and sends no `Stamp`, so both fields are
    // empty and `HyundaiChinaAPIClient` never reads them.
    private static let hyundaiChina = CCSPAppCredentials(
        serviceId: "72b3d019-5bc7-443d-a437-08f307cf06e2",
        serviceSecret: "",
        appId: "b09e4d17-c30c-40f1-a1ec-8ac11d6665cf",
        stampKey: "",
        pushType: "APNS"
    )

    private static let kiaChina = CCSPAppCredentials(
        serviceId: "9d5df92a-06ae-435f-b459-8304f2efcc67",
        serviceSecret: "",
        appId: "5519a969-295f-4c5a-a27e-9d9fab2bd50c",
        stampKey: "",
        pushType: "APNS"
    )

    private static let hyundaiBrazil = CCSPAppCredentials(
        serviceId: "03f7df9b-7626-4853-b7bd-ad1e8d722bd5",
        serviceSecret: "yQz2bc6Cn8OovVOR7RDWwxTqVwWG3yKBYFDg0HsOXsyxyPlH",
        appId: "513a491a-0d7c-4d6a-ac03-a2df127d73b0",
        stampKey: "",
        pushType: "APNS"
    )
}
