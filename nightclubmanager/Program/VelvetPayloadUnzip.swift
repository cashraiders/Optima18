import Foundation
import zlib

nonisolated enum VelvetPayloadUnzip {
    static func velvetDecode(_ body: Data, encoding: String?, maximumLength: Int = 16 * 1024 * 1024) throws -> Data {
        guard body.count <= maximumLength else { throw URLError(.dataLengthExceedsMaximum) }
        guard let encoding = encoding?.trimmingCharacters(in: .whitespaces), !encoding.isEmpty else {
            return body
        }

        var decoded = body
        let codings = encoding.split(separator: ",", omittingEmptySubsequences: false)
        for token in codings.reversed() {
            switch token.trimmingCharacters(in: .whitespaces).lowercased() {
            case "identity":
                continue
            case "gzip", "x-gzip":
                decoded = try decompress(decoded, gzip: true, maximumLength: maximumLength)
            case "deflate":
                decoded = try decompress(decoded, gzip: false, maximumLength: maximumLength)
            default:
                throw URLError(.cannotDecodeContentData)
            }
        }
        return decoded
    }

    private static func decompress(_ body: Data, gzip: Bool, maximumLength: Int) throws -> Data {
        var stream = z_stream()
        let windowBits = gzip ? MAX_WBITS + 16 : MAX_WBITS
        guard inflateInit2_(&stream, windowBits, ZLIB_VERSION, Int32(MemoryLayout<z_stream>.size)) == Z_OK else {
            throw URLError(.cannotDecodeContentData)
        }
        defer { inflateEnd(&stream) }

        return try body.withUnsafeBytes { input in
            stream.next_in = UnsafeMutablePointer(mutating: input.bindMemory(to: UInt8.self).baseAddress)
            stream.avail_in = uInt(input.count)
            var output = Data()
            var buffer = [UInt8](repeating: 0, count: 32 * 1024)
            return try buffer.withUnsafeMutableBufferPointer { chunk in
                while true {
                    stream.next_out = chunk.baseAddress
                    stream.avail_out = uInt(chunk.count)
                    let status = inflate(&stream, Z_NO_FLUSH)
                    guard status == Z_OK || status == Z_STREAM_END else {
                        throw URLError(.cannotDecodeContentData)
                    }
                    let count = chunk.count - Int(stream.avail_out)
                    guard count <= maximumLength - output.count else { throw URLError(.dataLengthExceedsMaximum) }
                    output.append(contentsOf: chunk.prefix(count))

                    if status == Z_STREAM_END {
                        if stream.avail_in == 0 { return output }
                        guard gzip, inflateReset(&stream) == Z_OK else { throw URLError(.cannotDecodeContentData) }
                    }
                }
            }
        }
    }
}
