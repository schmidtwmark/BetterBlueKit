//
//  APIClientBase+EuropeCrypto.swift
//  BetterBlueKit
//
//  RSA + encoding plumbing for the European IDPConnect signin, shared by
//  the Kia and Hyundai EU clients (moved up from the Kia-only extension
//  when the OneApp/CCI flow made it brand-independent).
//

import Foundation
#if canImport(Security)
import Security
#endif

extension APIClientBase {

    /// The `_CCS_APP_AOS` suffix is what gets past Cloudflare on
    /// `idpconnect-eu.{kia,hyundai}.com` — without it, the authorize
    /// endpoint returns 400. Discovered in hyundai_kia_connect_api PR #1123.
    ///
    /// The browser string matters too. Since 2026-10-22 signin answers the
    /// old Chrome 18 / Galaxy Nexus string with a 302 back to the login page,
    /// even for valid credentials, which looks exactly like a wrong password
    /// (hyundai_kia_connect_api #1397 / PR #1416, BetterBlue#131).
    static var euMobileUserAgent: String {
        "Mozilla/5.0 (Linux; Android 10; K) AppleWebKit/537.36 (KHTML, like Gecko) " +
        "Chrome/120.0.0.0 Mobile Safari/537.36_CCS_APP_AOS"
    }

    // MARK: - RSA / encoding helpers (used by signin)

    /// PKCS#1 v1.5 encrypt `password` with the RSA public key described by
    /// the JWK `(n, e)` pair, returning a lowercase hex string.
    func rsaEncryptPKCS1(password: String, jwkN: String, jwkE: String) throws -> String {
        guard let nData = Self.base64urlDecode(jwkN),
              let eData = Self.base64urlDecode(jwkE) else {
            throw APIError(message: "Invalid base64url in JWK", apiName: apiName)
        }
        let plaintext = Data(password.utf8)
        #if canImport(Security)
        let derKey = Self.rsaPublicKeyDER(modulus: nData, exponent: eData)
        let attributes: [String: Any] = [
            kSecAttrKeyType as String: kSecAttrKeyTypeRSA,
            kSecAttrKeyClass as String: kSecAttrKeyClassPublic,
            kSecAttrKeySizeInBits as String: nData.count * 8
        ]
        var error: Unmanaged<CFError>?
        guard let secKey = SecKeyCreateWithData(derKey as CFData, attributes as CFDictionary, &error) else {
            throw APIError(
                message: "Failed to construct RSA key: " +
                    "\(error?.takeRetainedValue().localizedDescription ?? "unknown")",
                apiName: apiName
            )
        }
        guard let encrypted = SecKeyCreateEncryptedData(
            secKey, .rsaEncryptionPKCS1, plaintext as CFData, &error
        ) else {
            throw APIError(
                message: "RSA encryption failed: " +
                    "\(error?.takeRetainedValue().localizedDescription ?? "unknown")",
                apiName: apiName
            )
        }
        return (encrypted as Data).map { String(format: "%02x", $0) }.joined()
        #else
        guard let encrypted = Self.rsaEncryptPKCS1PureSwift(
            plaintext: plaintext, modulus: nData, exponent: eData
        ) else {
            throw APIError(message: "RSA encryption failed", apiName: apiName)
        }
        return encrypted.map { String(format: "%02x", $0) }.joined()
        #endif
    }

    /// Pure-Swift RFC 8017 §7.2.1 RSAES-PKCS1-v1_5 encryption (`c = EM^e mod n`).
    /// Used on Linux where Apple's `Security` framework is unavailable, and
    /// cross-tested against `SecKeyCreateDecryptedData` on Apple platforms.
    nonisolated static func rsaEncryptPKCS1PureSwift(
        plaintext: Data,
        modulus: Data,
        exponent: Data
    ) -> Data? {
        let trimmedModulus = modulus.drop(while: { $0 == 0 })
        let k = trimmedModulus.count
        guard k >= 12, plaintext.count <= k - 11 else { return nil }

        let n = BigUInt.fromBigEndian(Data(trimmedModulus))
        let e = BigUInt.fromBigEndian(exponent)
        guard !n.isEmpty, !e.isEmpty else { return nil }

        let psLength = k - plaintext.count - 3
        var ps = Data()
        ps.reserveCapacity(psLength)
        var rng = SystemRandomNumberGenerator()
        while ps.count < psLength {
            let byte = UInt8.random(in: 1...255, using: &rng)
            ps.append(byte)
        }

        var em = Data()
        em.reserveCapacity(k)
        em.append(0x00)
        em.append(0x02)
        em.append(ps)
        em.append(0x00)
        em.append(plaintext)

        let m = BigUInt.fromBigEndian(em)
        guard BigUInt.compare(m, n) < 0 else { return nil }
        let c = BigUInt.modPow(m, exponent: e, modulus: n)
        return BigUInt.toBigEndian(c, length: k)
    }

    static func base64urlDecode(_ input: String) -> Data? {
        var padded = input.replacingOccurrences(of: "-", with: "+")
                          .replacingOccurrences(of: "_", with: "/")
        let pad = (4 - padded.count % 4) % 4
        if pad > 0 { padded.append(String(repeating: "=", count: pad)) }
        return Data(base64Encoded: padded)
    }

    /// Build a PKCS#1 RSAPublicKey DER blob (`SEQUENCE { INTEGER n, INTEGER e }`),
    /// which is what `SecKeyCreateWithData` expects for a raw RSA public key.
    static func rsaPublicKeyDER(modulus: Data, exponent: Data) -> Data {
        let nDER = derInteger(modulus)
        let eDER = derInteger(exponent)
        return derTLV(tag: 0x30, value: nDER + eDER)
    }

    private static func derInteger(_ bytes: Data) -> Data {
        // Prepend 0x00 if the high bit is set so the value is interpreted
        // as a positive (unsigned) integer per X.690 DER.
        let value: Data = (bytes.first ?? 0) >= 0x80 ? Data([0x00]) + bytes : bytes
        return derTLV(tag: 0x02, value: value)
    }

    private static func derTLV(tag: UInt8, value: Data) -> Data {
        var out = Data([tag])
        let len = value.count
        if len < 0x80 {
            out.append(UInt8(len))
        } else if len < 0x100 {
            out.append(0x81)
            out.append(UInt8(len))
        } else {
            out.append(0x82)
            out.append(UInt8((len >> 8) & 0xff))
            out.append(UInt8(len & 0xff))
        }
        return out + value
    }

    /// RFC 3986 form-encode a list of key/value pairs (order preserved).
    static func formEncode(_ fields: [(String, String)]) -> String {
        var allowed = CharacterSet.urlQueryAllowed
        allowed.remove(charactersIn: "+&=")
        return fields.map { key, value in
            let encodedKey = key.addingPercentEncoding(withAllowedCharacters: allowed) ?? key
            let encodedValue = value.addingPercentEncoding(withAllowedCharacters: allowed) ?? value
            return "\(encodedKey)=\(encodedValue)"
        }.joined(separator: "&")
    }
}

// MARK: - Minimal unsigned big-integer arithmetic for Linux RSA encryption

private enum BigUInt {
    static func fromBigEndian(_ data: Data) -> [UInt32] {
        var limbs: [UInt32] = []
        limbs.reserveCapacity((data.count + 3) / 4)
        var index = data.endIndex
        while index > data.startIndex {
            var limb: UInt32 = 0
            for shift in 0..<4 {
                guard index > data.startIndex else { break }
                index = data.index(before: index)
                limb |= UInt32(data[index]) << (shift * 8)
            }
            limbs.append(limb)
        }
        trim(&limbs)
        return limbs
    }

    static func toBigEndian(_ limbs: [UInt32], length: Int) -> Data {
        var bytes = [UInt8](repeating: 0, count: length)
        for byteIndex in 0..<length {
            let limbIndex = byteIndex / 4
            let shift = (byteIndex % 4) * 8
            if limbIndex < limbs.count {
                bytes[length - 1 - byteIndex] = UInt8((limbs[limbIndex] >> shift) & 0xFF)
            }
        }
        return Data(bytes)
    }

    static func compare(_ lhs: [UInt32], _ rhs: [UInt32]) -> Int {
        if lhs.count != rhs.count {
            return lhs.count < rhs.count ? -1 : 1
        }
        for i in stride(from: lhs.count - 1, through: 0, by: -1) {
            if lhs[i] != rhs[i] {
                return lhs[i] < rhs[i] ? -1 : 1
            }
        }
        return 0
    }

    static func modPow(_ base: [UInt32], exponent: [UInt32], modulus: [UInt32]) -> [UInt32] {
        guard !modulus.isEmpty else { return [] }
        var result = modulo([1], modulus)
        var b = modulo(base, modulus)
        var e = exponent
        while !e.isEmpty {
            if (e[0] & 1) == 1 {
                result = modulo(multiply(result, b), modulus)
            }
            shiftRightBy1(&e)
            if !e.isEmpty {
                b = modulo(multiply(b, b), modulus)
            }
        }
        return result
    }

    private static func trim(_ limbs: inout [UInt32]) {
        while limbs.last == 0 {
            limbs.removeLast()
        }
    }

    private static func bitLength(_ limbs: [UInt32]) -> Int {
        guard let top = limbs.last else { return 0 }
        return (limbs.count - 1) * 32 + (32 - top.leadingZeroBitCount)
    }

    private static func shiftLeft(_ limbs: [UInt32], by bits: Int) -> [UInt32] {
        guard !limbs.isEmpty, bits > 0 else { return limbs }
        let wordShift = bits / 32
        let bitShift = bits % 32
        var out = [UInt32](repeating: 0, count: wordShift + limbs.count + (bitShift > 0 ? 1 : 0))
        var carry: UInt32 = 0
        for i in 0..<limbs.count {
            if bitShift == 0 {
                out[i + wordShift] = limbs[i]
            } else {
                out[i + wordShift] = (limbs[i] << bitShift) | carry
                carry = limbs[i] >> (32 - bitShift)
            }
        }
        if bitShift > 0 && carry != 0 {
            out[limbs.count + wordShift] = carry
        }
        trim(&out)
        return out
    }

    private static func shiftRightBy1(_ limbs: inout [UInt32]) {
        var carry: UInt32 = 0
        for i in stride(from: limbs.count - 1, through: 0, by: -1) {
            let nextCarry = (limbs[i] & 1) << 31
            limbs[i] = (limbs[i] >> 1) | carry
            carry = nextCarry
        }
        trim(&limbs)
    }

    private static func subtract(_ lhs: [UInt32], _ rhs: [UInt32]) -> [UInt32] {
        var out = lhs
        var borrow: Int64 = 0
        for i in 0..<out.count {
            let a = Int64(out[i])
            let b = i < rhs.count ? Int64(rhs[i]) : 0
            var diff = a - b - borrow
            if diff < 0 {
                diff += 1 << 32
                borrow = 1
            } else {
                borrow = 0
            }
            out[i] = UInt32(diff)
        }
        trim(&out)
        return out
    }

    private static func multiply(_ lhs: [UInt32], _ rhs: [UInt32]) -> [UInt32] {
        guard !lhs.isEmpty, !rhs.isEmpty else { return [] }
        var out = [UInt32](repeating: 0, count: lhs.count + rhs.count)
        for i in 0..<lhs.count {
            var carry: UInt64 = 0
            let ai = UInt64(lhs[i])
            for j in 0..<rhs.count {
                let prod = ai * UInt64(rhs[j]) + UInt64(out[i + j]) + carry
                out[i + j] = UInt32(truncatingIfNeeded: prod)
                carry = prod >> 32
            }
            out[i + rhs.count] = UInt32(truncatingIfNeeded: UInt64(out[i + rhs.count]) + carry)
        }
        trim(&out)
        return out
    }

    private static func modulo(_ dividend: [UInt32], _ divisor: [UInt32]) -> [UInt32] {
        guard !divisor.isEmpty else { return [] }
        if compare(dividend, divisor) < 0 {
            return dividend
        }
        let shift = bitLength(dividend) - bitLength(divisor)
        var remainder = dividend
        var shiftedDivisor = shiftLeft(divisor, by: shift)
        for _ in 0...shift {
            if compare(remainder, shiftedDivisor) >= 0 {
                remainder = subtract(remainder, shiftedDivisor)
            }
            shiftRightBy1(&shiftedDivisor)
        }
        return remainder
    }
}
