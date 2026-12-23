import Foundation

enum VelvetGlyphKnit {
    static func velvetKnit(_ bytes: [UInt8], _ bits: [[UInt8]]) -> String {
        var data = Data(bytes)
        data.reserveCapacity(bytes.count + bits.count)
        for row in bits {
            data.append(velvetByte(from: row))
        }
        return String(data: data, encoding: .utf8) ?? ""
    }

    private static func velvetByte(from bits: [UInt8]) -> UInt8 {
        var value: UInt8 = 0
        for (index, bit) in bits.prefix(8).enumerated() {
            value |= (bit & 1) << (7 - index)
        }
        return value
    }
}
