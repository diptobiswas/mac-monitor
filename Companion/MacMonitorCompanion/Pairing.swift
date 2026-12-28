import Foundation
import CryptoKit
import Security

enum Pairing {
    static func path(_ suffix: String) -> URL { URL.cachesDirectory.appending(path: "monitor." + suffix) }
    static func receipt(_ message: String) {
        try? Data(message.utf8).write(to: path("status"), options: .atomic)
    }

    static func receive() async throws -> Connection {
        let signing: PhoneKey
        if let handle = try Vault.load("signing", as: Data.self) {
            signing = try PhoneKey(dataRepresentation: handle)
        } else {
            signing = try PhoneKey(accessControl: Wire.access())
            try Vault.save("signing", signing.dataRepresentation)
        }
        let key = Curve25519.KeyAgreement.PrivateKey()
        let id = key.publicKey.rawRepresentation + signing.publicKey.x963Representation
        try? FileManager.default.removeItem(at: path("sealed"))
        try id.write(to: path("public"), options: .atomic)
        defer { for name in ["public", "sealed"] { try? FileManager.default.removeItem(at: path(name)) } }
        for _ in 0..<600 {
            try await Task.sleep(for: .milliseconds(500))
            guard let bytes = try? Data(contentsOf: path("sealed")), bytes.count > 60,
                  let wrap = try? Wire.wrapKey(key, other: bytes.prefix(32), phone: id),
                  let box = try? ChaChaPoly.SealedBox(combined: bytes.dropFirst(32)),
                  let plain = try? ChaChaPoly.open(box, using: wrap) else { continue }
            let mac = try JSONDecoder().decode(MacIdentity.self, from: plain)
            if let existing = try Vault.load("pair-v2", as: Connection.self) {
                guard existing.mac.macPublic == mac.macPublic else { throw LinkError.invalid }
            }
            guard let cert = mac.certificate, SecCertificateCreateWithData(nil, cert as CFData) != nil else { throw LinkError.invalid }
            let connection = Connection(mac: mac, signingHandle: signing.dataRepresentation)
            _ = try connection.validatedKey()
            try Vault.save("pair-v2", connection)
            guard try Vault.load("pair-v2", as: Connection.self) == connection else { throw LinkError.storage }
            return connection
        }
        throw LinkError.pairing
    }
}
