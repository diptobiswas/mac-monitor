import CryptoKit
import Foundation
import Security

typealias MacKey = SecureEnclave.P256.KeyAgreement.PrivateKey
typealias PhoneKey = SecureEnclave.P256.Signing.PrivateKey

struct MacIdentity: Codable, Equatable {
    let host: String
    let address: String?
    let displayName: String
    let macPublic: Data
    let phonePublic: Data
    let certificate: Data?
}

struct Connection: Codable, Equatable {
    let mac: MacIdentity
    // Secure Enclave's opaque representation. Only this device can use it.
    let signingHandle: Data

    func validatedKey() throws -> PhoneKey {
        let key = try PhoneKey(dataRepresentation: signingHandle)
        guard key.publicKey.x963Representation == mac.phonePublic,
              mac.host.hasSuffix(".local"), mac.macPublic.count == 65 else { throw LinkError.pairing }
        _ = try P256.KeyAgreement.PublicKey(x963Representation: mac.macPublic)
        return key
    }
}

enum LinkError: String, Error {
    case unavailable, handshake, denied, wifi, invalid, storage, pairing, empty, stale
}

enum Wire {
    static let port: UInt16 = 49786
    static let size = 8 + 65 + 64
    static let purpose = Data("io.github.diptobiswas.macmonitor.companion.v3".utf8)
    static let suite = HPKE.Ciphersuite.P256_SHA256_AES_GCM_256

    static func access() throws -> SecAccessControl {
        guard SecureEnclave.isAvailable, let result = SecAccessControlCreateWithFlags(nil,
            kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly, .privateKeyUsage, nil) else { throw LinkError.storage }
        return result
    }

    struct Request {
        let data: Data
        private let replyKey: P256.KeyAgreement.PrivateKey

        init(phone: PhoneKey, now: Date = .now) throws {
            replyKey = P256.KeyAgreement.PrivateKey()
            let time = withUnsafeBytes(of: Int64(now.timeIntervalSince1970).bigEndian) { Data($0) }
            let body = time + replyKey.publicKey.x963Representation
            data = body + (try phone.signature(for: purpose + body)).rawRepresentation
        }

        func open(_ response: Data, macPublic: Data) throws -> Reading {
            guard !response.isEmpty else { throw LinkError.empty }
            guard response.count > 81 else { throw LinkError.invalid }
            let mac = try P256.KeyAgreement.PublicKey(x963Representation: macPublic)
            var receiver = try HPKE.Recipient(privateKey: replyKey, ciphersuite: suite, info: purpose + data,
                encapsulatedKey: response.prefix(65), authenticatedBy: mac)
            let plain = try receiver.open(response.dropFirst(65))
            let reading = try JSONDecoder().decode(Reading.self, from: plain)
            guard abs(reading.date.timeIntervalSinceNow) < 60 else { throw LinkError.stale }
            return reading
        }
    }

    static func verify(_ data: Data, phone: P256.Signing.PublicKey, now: Date = .now) throws -> P256.KeyAgreement.PublicKey {
        guard data.count == size else { throw LinkError.invalid }
        let signature = try P256.Signing.ECDSASignature(rawRepresentation: data.suffix(64))
        guard phone.isValidSignature(signature, for: purpose + data.prefix(73)) else { throw LinkError.invalid }
        let timestamp = data.withUnsafeBytes { Int64(bigEndian: $0.loadUnaligned(as: Int64.self)) }
        guard abs(now.timeIntervalSince1970 - Double(timestamp)) < 60 else { throw LinkError.stale }
        return try P256.KeyAgreement.PublicKey(x963Representation: data.dropFirst(8).prefix(65))
    }

    static func reply(_ value: Reading, query: Data, to ephemeral: P256.KeyAgreement.PublicKey, mac: MacKey) throws -> Data {
        var sender = try HPKE.Sender(recipientKey: ephemeral, ciphersuite: suite, info: purpose + query, authenticatedBy: mac)
        return sender.encapsulatedKey + (try sender.seal(JSONEncoder().encode(value)))
    }

    static func wrapKey(_ own: Curve25519.KeyAgreement.PrivateKey, other: Data, phone: Data) throws -> SymmetricKey {
        let shared = try own.sharedSecretFromKeyAgreement(with: .init(rawRepresentation: other))
        return shared.hkdfDerivedSymmetricKey(using: SHA256.self, salt: phone, sharedInfo: purpose, outputByteCount: 32)
    }
}
