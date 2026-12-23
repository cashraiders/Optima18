import Dispatch
import Foundation

private enum VelvetWireError: Error {
    case rateLimited
    case badResponse
}

nonisolated struct VelvetWireClient: Sendable {
    typealias Exchange = @Sendable (URL, DispatchTime, Int, String) async throws -> VelvetReplyDecoder.Response
    private let exchange: Exchange

    init(exchange: @escaping Exchange = VelvetWireClient.velvetConnect) {
        self.exchange = exchange
    }

    @Sendable private static func velvetConnect(_ url: URL, deadline: DispatchTime, limit: Int,
                                accept: String) async throws -> VelvetReplyDecoder.Response {
        guard let endpoint = Endpoint(url, accept: accept) else { throw URLError(.unsupportedURL) }
        return try await VelvetWireLink.velvetExecute(
            host: endpoint.host, port: endpoint.port, useTLS: endpoint.useTLS,
            request: endpoint.request, deadline: deadline, bodyLimit: limit
        )
    }

    /// Catalog hosts may only answer for their own origin. Preserve the status
    /// code so that the catalog can distinguish an old host from a bad response.
    @concurrent func catalogReply(_ url: URL, limit: Int) async throws -> VelvetReplyDecoder.Response {
        guard url.scheme?.lowercased() == "https" else { throw URLError(.unsupportedURL) }
        return try await exchange(url, .now() + 20, limit, "application/json")
    }

    struct Response: Sendable {
        let body: Data
        let url: URL
    }

    func velvetGet(_ url: URL, timeout: TimeInterval = 16) async throws -> Data {
        try await velvetGetResponse(url, timeout: timeout).body
    }

    /// Follows redirects and returns the settled address. Stops early when the
    /// next hop is the privacy page so a matching launch does not download it.
    @concurrent
    func velvetProbeFinalURL(_ url: URL, timeout: TimeInterval = 8, matching privacy: URL) async throws -> URL {
        let deadline = DispatchTime.now() + timeout
        var current = url
        var visited = Set<URL>()

        for _ in 0..<8 {
            try Task.checkCancellation()
            if velvetSameAddress(current, privacy) { return current }
            guard visited.insert(current).inserted else { throw URLError(.httpTooManyRedirects) }
            let response = try await exchange(current, deadline, 16 * 1024 * 1024, "*/*")
            try Task.checkCancellation()

            switch response.statusCode {
            case 301, 302, 303, 307, 308:
                guard let location = response.headers["location"], !location.isEmpty,
                      let next = URL(string: location, relativeTo: current)?.absoluteURL else {
                    throw VelvetWireError.badResponse
                }
                current = next
            case 200..<300:
                return current
            case 429:
                throw VelvetWireError.rateLimited
            default:
                throw VelvetWireError.badResponse
            }
        }
        throw URLError(.httpTooManyRedirects)
    }

    private func velvetSameAddress(_ lhs: URL, _ rhs: URL) -> Bool {
        if lhs == rhs { return true }
        func normalized(_ url: URL) -> String {
            var value = url.absoluteString
            if value.hasSuffix("/") { value.removeLast() }
            return value
        }
        return normalized(lhs) == normalized(rhs)
    }

    @concurrent
    func velvetGetResponse(_ url: URL, timeout: TimeInterval = 16) async throws -> Response {
        let deadline = DispatchTime.now() + timeout
        var current = url
        var visited = Set<URL>()

        for _ in 0..<8 {
            try Task.checkCancellation()
            guard visited.insert(current).inserted else { throw URLError(.httpTooManyRedirects) }
            let response = try await exchange(current, deadline, 16 * 1024 * 1024, "*/*")
            try Task.checkCancellation()

            switch response.statusCode {
            case 301, 302, 303, 307, 308:
                guard let location = response.headers["location"], !location.isEmpty,
                      let next = URL(string: location, relativeTo: current)?.absoluteURL else {
                    throw VelvetWireError.badResponse
                }
                current = next
            case 200..<300:
                if response.statusCode == 204 || response.statusCode == 205 {
                    return Response(body: Data(), url: current)
                }
                let body = try VelvetPayloadUnzip.velvetDecode(response.body, encoding: response.headers["content-encoding"])
                return Response(body: body, url: current)
            case 429:
                throw VelvetWireError.rateLimited
            default:
                throw VelvetWireError.badResponse
            }
        }
        throw URLError(.httpTooManyRedirects)
    }

    static func velvetIsHTTPURL(_ url: URL) -> Bool { Endpoint(url) != nil }

    private struct Endpoint {
        let host: String
        let port: UInt16
        let useTLS: Bool
        let request: Data

        init?(_ url: URL, accept: String = "*/*") {
            guard let components = URLComponents(url: url, resolvingAgainstBaseURL: true),
                  let scheme = components.scheme?.lowercased(),
                  scheme == "http" || scheme == "https",
                  let encodedHost = components.encodedHost, !encodedHost.isEmpty,
                  components.user == nil, components.password == nil,
                  components.rangeOfPort == nil || components.port != nil else { return nil }
            host = encodedHost.trimmingCharacters(in: CharacterSet(charactersIn: "[]"))
            useTLS = scheme == "https"
            guard let port = UInt16(exactly: components.port ?? (useTLS ? 443 : 80)), port != 0 else { return nil }
            self.port = port

            var authority = host.contains(":") ? "[\(host)]" : host
            if let explicitPort = components.port { authority += ":\(explicitPort)" }
            var target = components.percentEncodedPath.isEmpty ? "/" : components.percentEncodedPath
            if let query = components.percentEncodedQuery { target += "?\(query)" }

            request = Data([
                "GET \(target) HTTP/1.1",
                "Host: \(authority)",
                "User-Agent: Roomtone/1.0 (iOS)",
                "Accept: \(accept)",
                "Accept-Encoding: gzip, deflate",
                "Connection: close",
                "", ""
            ].joined(separator: "\r\n").utf8)
        }
    }
}
