import Foundation
import CryptoKit

@main struct Seal {
    static func main() throws {
        let folder = URL(filePath: CommandLine.arguments[1])
        let home = URL.applicationSupportDirectory.appending(path: "Mac Monitor Companion")
        let handle = home.appending(path: "mac.enclave")
        let identity: MacKey
        if FileManager.default.fileExists(atPath: handle.path) {
            identity = try MacKey(dataRepresentation: Data(contentsOf: handle))
        } else {
            identity = try MacKey(accessControl: Wire.access())
            try identity.dataRepresentation.write(to: handle, options: .withoutOverwriting)
        }
        let phone = try Data(contentsOf: folder.appending(path: "monitor.public"))
        guard phone.count == 97 else { throw LinkError.pairing }
        let signing = try P256.Signing.PublicKey(x963Representation: phone.suffix(65))
        let authorized = home.appending(path: "phone.public")
        if FileManager.default.fileExists(atPath: authorized.path) {
            guard try Data(contentsOf: authorized) == signing.x963Representation else { throw LinkError.pairing }
        } else {
            try signing.x963Representation.write(to: authorized, options: .withoutOverwriting)
        }
        let mac = Curve25519.KeyAgreement.PrivateKey()
        let wrap = try Wire.wrapKey(mac, other: phone.prefix(32), phone: phone)
        let arguments = CommandLine.arguments
        let connection = MacIdentity(host: arguments[2], address: arguments[3].isEmpty ? nil : arguments[3],
            displayName: arguments[4], macPublic: identity.publicKey.x963Representation,
            phonePublic: signing.x963Representation, certificate: try Data(contentsOf: home.appending(path: "server.der")))
        let sealed = try ChaChaPoly.seal(JSONEncoder().encode(connection), using: wrap)
        try (mac.publicKey.rawRepresentation + sealed.combined).write(to: folder.appending(path: "monitor.sealed"), options: .atomic)
    }
}
