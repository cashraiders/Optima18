import Foundation

/// Parses the single HTTP/1.x response to a GET on this connection.
nonisolated struct VelvetReplyDecoder {
    nonisolated struct Response: Sendable {
        let statusCode: Int
        let headers: [String: String]
        let body: Data
    }

    private enum Phase {
        case status, headers, fixed(Int), untilClose, chunkSize, chunk(Int), chunkEnd, trailers, finished
    }

    private static let headerLimit = 64 * 1024
    private let bodyLimit: Int

    init(bodyLimit: Int = 16 * 1024 * 1024) {
        self.bodyLimit = max(0, bodyLimit)
    }

    private static let tokenPunctuation = Set("!#$%&'*+-.^_`|~".utf8)
    private var phase = Phase.status
    private var partialLine = Data()
    private var headerBytes = 0
    private var statusCode = 0
    private var headers: [String: String] = [:]
    private var body = Data()

    mutating func receive(_ data: Data?, isComplete: Bool) throws -> Response? {
        var input = data ?? Data()
        while !input.isEmpty {
            switch phase {
            case .status, .headers, .chunkSize, .chunkEnd, .trailers:
                if let line = try readLine(from: &input) { try process(line) }
            case let .fixed(remaining), let .chunk(remaining):
                let count = min(input.count, remaining)
                body.append(input.prefix(count))
                input = input.dropFirst(count)
                let left = remaining - count
                if case .fixed = phase {
                    phase = left == 0 ? .finished : .fixed(left)
                } else {
                    phase = left == 0 ? .chunkEnd : .chunk(left)
                }
            case .untilClose:
                guard input.count <= bodyLimit - body.count else { throw URLError(.dataLengthExceedsMaximum) }
                body.append(input)
                input = Data()
            case .finished:
                return response
            }
        }
        if case .finished = phase { return response }
        if isComplete {
            guard case .untilClose = phase else { throw URLError(.cannotParseResponse) }
            phase = .finished
            return response
        }
        return nil
    }

    private var response: Response { Response(statusCode: statusCode, headers: headers, body: body) }

    private mutating func readLine(from input: inout Data) throws -> Data? {
        let newline = input.firstIndex(of: 10)
        let count = newline.map { $0 - input.startIndex + 1 } ?? input.count
        guard count <= Self.headerLimit - partialLine.count else { throw URLError(.dataLengthExceedsMaximum) }
        switch phase {
        case .status, .headers, .trailers:
            guard count <= Self.headerLimit - headerBytes else { throw URLError(.dataLengthExceedsMaximum) }
            headerBytes += count
        default: break
        }
        partialLine.append(input.prefix(count))
        input = input.dropFirst(count)
        guard newline != nil else { return nil }
        guard partialLine.count >= 2, partialLine[partialLine.endIndex - 2] == 13 else {
            throw URLError(.cannotParseResponse)
        }
        let line = partialLine.dropLast(2)
        partialLine = Data()
        return line
    }

    private mutating func process(_ line: Data) throws {
        guard line.allSatisfy({ $0 == 9 || ($0 >= 32 && $0 != 127) }) else { throw URLError(.cannotParseResponse) }
        switch phase {
        case .status:
            let parts = line.split(separator: 32, maxSplits: 2)
            guard parts.count >= 2, ["HTTP/1.0", "HTTP/1.1"].contains(String(decoding: parts[0], as: UTF8.self)),
                  parts[1].count == 3, parts[1].allSatisfy({ (48...57).contains($0) }),
                  let code = Int(String(decoding: parts[1], as: UTF8.self)), (100...599).contains(code), code != 101
            else { throw URLError(.cannotParseResponse) }
            statusCode = code
            phase = .headers
        case .headers, .trailers:
            if line.isEmpty {
                if case .trailers = phase { phase = .finished }
                else { try finishHeaders() }
                return
            }
            guard let colon = line.firstIndex(of: 58) else { throw URLError(.cannotParseResponse) }
            let nameBytes = line[..<colon]
            guard !nameBytes.isEmpty, nameBytes.allSatisfy(Self.isTokenByte) else { throw URLError(.cannotParseResponse) }
            guard case .headers = phase else { return }
            let name = String(decoding: nameBytes, as: UTF8.self).lowercased()
            let rawValue = line.suffix(from: colon + 1)
            guard let value = String(data: rawValue, encoding: .isoLatin1) else { throw URLError(.cannotParseResponse) }
            let trimmed = value.trimmingCharacters(in: CharacterSet(charactersIn: " \t"))
            if headers[name] != nil { headers[name]?.append(", ") }
            headers[name, default: ""].append(trimmed)
        case .chunkSize:
            var number = line.prefix(while: { $0 != 59 })
            if number.count < line.count {
                while number.last == 32 || number.last == 9 { number = number.dropLast() }
            }
            guard !number.isEmpty, number.allSatisfy({ (48...57).contains($0) || (65...70).contains($0) || (97...102).contains($0) }),
                  let count = Int(String(decoding: number, as: UTF8.self), radix: 16) else { throw URLError(.cannotParseResponse) }
            guard count <= bodyLimit - body.count else { throw URLError(.dataLengthExceedsMaximum) }
            phase = count == 0 ? .trailers : .chunk(count)
        case .chunkEnd:
            guard line.isEmpty else { throw URLError(.cannotParseResponse) }
            phase = .chunkSize
        default:
            throw URLError(.cannotParseResponse)
        }
    }

    private mutating func finishHeaders() throws {
        if statusCode < 200 {
            headers.removeAll(keepingCapacity: true)
            phase = .status
            return
        }
        if statusCode == 204 || statusCode == 304 {
            phase = .finished
            return
        }
        if let encoding = headers["transfer-encoding"] {
            guard encoding.lowercased() == "chunked", headers["content-length"] == nil else {
                throw URLError(.cannotParseResponse)
            }
            phase = .chunkSize
        } else if let length = headers["content-length"] {
            let fields = length.components(separatedBy: ",").map {
                $0.trimmingCharacters(in: CharacterSet(charactersIn: " \t"))
            }
            guard let first = fields.first, fields.allSatisfy({ $0 == first }), !first.isEmpty,
                  first.utf8.allSatisfy({ (48...57).contains($0) }), let count = Int(first) else {
                throw URLError(.cannotParseResponse)
            }
            guard count <= bodyLimit else { throw URLError(.dataLengthExceedsMaximum) }
            phase = count == 0 ? .finished : .fixed(count)
        } else {
            phase = .untilClose
        }
    }

    private static func isTokenByte(_ byte: UInt8) -> Bool {
        (65...90).contains(byte) || (97...122).contains(byte) || (48...57).contains(byte) || tokenPunctuation.contains(byte)
    }
}
