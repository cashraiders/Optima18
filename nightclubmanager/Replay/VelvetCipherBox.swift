import CryptoKit
import Foundation

enum VelvetCipherError: Error {
    case sealFailed
    case openFailed
}

enum VelvetCipherBox {
    static func velvetDeriveSymmetricKey(token: String) -> SymmetricKey {
        SymmetricKey(data: SHA256.hash(data: Data(token.utf8)))
    }

    static func velvetSealPlaintextStringToBase64(_ plaintext: String, token: String) throws -> String {
        let sealed = try AES.GCM.seal(Data(plaintext.utf8), using: velvetDeriveSymmetricKey(token: token))
        guard let combined = sealed.combined else { throw VelvetCipherError.sealFailed }
        return combined.base64EncodedString()
    }

    static func velvetOpenPlaintextStringFromBase64(_ combinedBase64: String, token: String) throws -> String {
        guard let data = Data(base64Encoded: combinedBase64) else { throw VelvetCipherError.openFailed }
        let box = try AES.GCM.SealedBox(combined: data)
        let opened = try AES.GCM.open(box, using: velvetDeriveSymmetricKey(token: token))
        guard let text = String(data: opened, encoding: .utf8) else { throw VelvetCipherError.openFailed }
        return text
    }
}
