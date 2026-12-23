import Foundation

struct VelvetLaunchPins {
    let token: String
    let encryptedEndpoint: String
    let userTrust: String

    static func velvetDecode(_ data: Data) throws -> VelvetLaunchPins {
        guard let object = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let token = object[VelvetLaunchGlyphs.tokenKey] as? String, !token.isEmpty,
              let encryptedEndpoint = object[VelvetLaunchGlyphs.encryptedEndpointKey] as? String, !encryptedEndpoint.isEmpty,
              let userTrust = object[VelvetLaunchGlyphs.userTrustKey] as? String, !userTrust.isEmpty
        else { throw URLError(.cannotParseResponse) }
        return VelvetLaunchPins(token: token, encryptedEndpoint: encryptedEndpoint, userTrust: userTrust)
    }

    var configEndpoint: URL? {
        guard let plaintext = try? VelvetCipherBox.velvetOpenPlaintextStringFromBase64(encryptedEndpoint, token: token),
              let url = URL(string: plaintext),
              VelvetWireClient.velvetIsHTTPURL(url) else { return nil }
        return url
    }

    var privacyPolicyURL: URL? {
        URL(string: userTrust)
    }
}

enum VelvetRemoteAddress {
    static func velvetDecode(_ data: Data) throws -> URL {
        guard let object = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let raw = object[VelvetLaunchGlyphs.urlKey] as? String,
              let url = URL(string: raw),
              VelvetWireClient.velvetIsHTTPURL(url) else {
            throw URLError(.cannotParseResponse)
        }
        return url
    }
}
