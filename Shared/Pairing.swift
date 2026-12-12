import CryptoKit
import Foundation
import Security

struct LinkKey: Hashable {
    let bytes: Data

    init?(_ bytes: Data) {
        guard bytes.count == 32 else { return nil }
        self.bytes = bytes
    }

    // This key can authenticate a deletion, never an audio connection.
    var removalKey: LinkKey {
        let result = HKDF<SHA256>.deriveKey(inputKeyMaterial: SymmetricKey(data: bytes),
            info: Data("NearMic forget v1".utf8), outputByteCount: 32)
        return result.withUnsafeBytes { LinkKey(Data($0))! }
    }

    static func random() -> LinkKey {
        SymmetricKey(size: .bits256).withUnsafeBytes { LinkKey(Data($0))! }
    }

    // Only the truncated hash is advertised over Bonjour.
    var service: String {
        "NearMic-" + SHA256.hash(data: bytes).prefix(12).map { String(format: "%02x", $0) }.joined()
    }
}

struct Invitation {
    let key: LinkKey
    let publicKey: Data
    private static let prefix = "nearmic:1:"

    init(key: LinkKey, publicKey: Data) {
        self.key = key
        self.publicKey = publicKey
    }

    init?(code: String) {
        guard code.hasPrefix(Self.prefix),
              let data = Data(base64Encoded: String(code.dropFirst(Self.prefix.count))),
              data.count == 64, let key = LinkKey(data.prefix(32)) else { return nil }
        self.init(key: key, publicKey: data.suffix(32))
    }

    var code: String { Self.prefix + (key.bytes + publicKey).base64EncodedString() }
}

// The QR secret authenticates only the initial connection. The independently
// derived streaming key never appears in the QR or crosses the network.
struct Exchange {
    private let secret = Curve25519.KeyAgreement.PrivateKey()
    var publicKey: Data { secret.publicKey.rawRepresentation }

    func derive(peer: Data, invitation: LinkKey) throws -> LinkKey {
        let other = try Curve25519.KeyAgreement.PublicKey(rawRepresentation: peer)
        let shared = try secret.sharedSecretFromKeyAgreement(with: other)
        let result = shared.hkdfDerivedSymmetricKey(using: SHA256.self, salt: invitation.bytes,
            sharedInfo: Data("NearMic audio v1".utf8), outputByteCount: 32)
        return result.withUnsafeBytes { LinkKey(Data($0))! }
    }
}
