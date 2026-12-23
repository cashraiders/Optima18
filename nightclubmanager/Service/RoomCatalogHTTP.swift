import CryptoKit
import Foundation

private nonisolated final class RoomCatalogRedirectPolicy: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask,
                    willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest,
                    completionHandler: @escaping @Sendable (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}

/// A catalog source can return only direct JSON responses. Never forward a request to another host.
nonisolated struct RoomCatalogHTTP: Sendable {
    struct Reply: Sendable {
        let status: Int
        let mime: String?
        let data: Data
        var etag: String?

        func requireJSON() throws -> Data {
            guard status == 200, mime?.lowercased() == "application/json" else { throw RoomCueIssue.response }
            return data
        }
    }

    private static let limit = 256 * 1024
    private static let session: URLSession = {
        let settings = URLSessionConfiguration.ephemeral
        settings.httpShouldSetCookies = false
        settings.httpCookieStorage = nil
        settings.urlCredentialStorage = nil
        settings.urlCache = nil
        settings.requestCachePolicy = .reloadIgnoringLocalCacheData
        settings.timeoutIntervalForRequest = 8
        settings.timeoutIntervalForResource = 15
        return URLSession(configuration: settings, delegate: RoomCatalogRedirectPolicy(), delegateQueue: nil)
    }()

    typealias Send = @Sendable (URLRequest) async throws -> Reply
    private let send: Send

    init(send: @escaping Send = RoomCatalogHTTP.exchange) {
        self.send = send
    }

    @Sendable private static func exchange(_ request: URLRequest) async throws -> Reply {
        let (bytes, response) = try await session.bytes(for: request)
        guard let http = response as? HTTPURLResponse, http.url == request.url else {
            bytes.task.cancel()
            throw RoomCueIssue.response
        }
        guard http.expectedContentLength <= limit else {
            bytes.task.cancel()
            throw RoomCueIssue.size
        }
        var data = Data()
        for try await byte in bytes {
            guard data.count < limit else {
                bytes.task.cancel()
                throw RoomCueIssue.size
            }
            data.append(byte)
        }
        return Reply(status: http.statusCode, mime: http.mimeType, data: data,
                     etag: http.value(forHTTPHeaderField: "ETag"))
    }

    @concurrent func request(_ url: URL, etag: String? = nil, payload: Data? = nil) async throws -> Reply {
        var request = URLRequest(url: url, timeoutInterval: 8)
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        if let payload {
            request.httpMethod = "POST"
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = payload
        } else if let etag, Self.isPublicTag(etag) {
            request.setValue(etag, forHTTPHeaderField: "If-None-Match")
        }
        var mayRetry = payload == nil
        while true {
            try Task.checkCancellation()
            do {
                let reply = try await send(request)
                try Task.checkCancellation()
                guard reply.data.count <= Self.limit else { throw RoomCueIssue.size }
                if !mayRetry || ![502, 503, 504].contains(reply.status) { return reply }
            } catch let error as URLError where mayRetry &&
                    [.networkConnectionLost, .timedOut, .cannotConnectToHost].contains(error.code) {
                try Task.checkCancellation()
            }
            mayRetry = false
            try await Task.sleep(for: .milliseconds(300))
        }
    }

    // Only the content-derived catalog validator is retained. Ignore unrelated hosting tags.
    static func isPublicTag(_ tag: String) -> Bool {
        tag.range(of: #"^W/"roomtone-[a-f0-9]{64}"$"#, options: .regularExpression) != nil
            && tag.utf8.count == 77
    }

    static func tag(for data: Data) -> String {
        let digest = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
        return "W/\"roomtone-" + digest + "\""
    }
}

nonisolated struct RoomCatalogHealth: Decodable, Sendable {
    let service: String
    let version: Int
    let mode: String
    let templates: Int
}

extension RoomCueWire {
    @concurrent func checkHealth(at origin: URL) async throws -> RoomCatalogHealth {
        let reply = try await api.request(origin.appending(path: "api/v2/status.json"))
        let data = try reply.requireJSON()
        guard let result = try? JSONDecoder().decode(RoomCatalogHealth.self, from: data),
              result.service == "roomtone", result.version == 2,
              ["function", "snapshot"].contains(result.mode), (1...32).contains(result.templates)
        else { throw RoomCueIssue.format }
        return result
    }

    /// Check the currently published setup before sending anonymous sizing inputs.
    @concurrent func checkRoster(_ original: RoomShiftTemplate, guests: Int, hours: Int,
                                 at origin: URL) async throws -> RoomRosterReview {
        let local = try original.reviewRoster(guests: guests, hours: hours)
        let current = try await api.request(origin.appending(path: "api/v2/templates/" + original.id))
        let data = try current.requireJSON()
        guard try JSONDecoder().decode(RoomShiftTemplate.self, from: data) == original else {
            throw RoomCueIssue.format
        }
        try Task.checkCancellation()
        struct Proposal: Encodable {
            let version = 2
            let template: String
            let guests: Int
            let hours: Int
        }
        let input = Proposal(template: original.id, guests: guests, hours: hours)
        let reply = try await api.request(origin.appending(path: "api/v2/roster-check"),
                                          payload: JSONEncoder().encode(input))
        let result = try JSONDecoder().decode(RoomRosterReview.self, from: reply.requireJSON())
        guard result == local else { throw RoomCueIssue.format }
        return result
    }
}
