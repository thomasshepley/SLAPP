import Foundation

/// MD5 (RFC 1321), only because grandMA2's web remote takes its password that
/// way. It's no protection, so nothing else should use it. Pure, so it's tested.
enum MA2MD5 {
    private static let shifts: [UInt32] = [7, 12, 17, 22, 5, 9, 14, 20, 4, 11, 16, 23, 6, 10, 15, 21]
    private static let table: [UInt32] = (0..<64).map { UInt32(abs(sin(Double($0 + 1))) * 4_294_967_296) }

    static func hex(_ text: String) -> String {
        var bytes = Array(text.utf8)
        let bits = UInt64(bytes.count) * 8
        bytes.append(0x80)
        while bytes.count % 64 != 56 { bytes.append(0) }
        for i in 0..<8 { bytes.append(UInt8(truncatingIfNeeded: bits >> (8 * UInt64(i)))) }

        var state: [UInt32] = [0x6745_2301, 0xefcd_ab89, 0x98ba_dcfe, 0x1032_5476]
        for start in stride(from: 0, to: bytes.count, by: 64) {
            var words = [UInt32](repeating: 0, count: 16)
            for i in 0..<64 { words[i / 4] |= UInt32(bytes[start + i]) << UInt32(8 * (i % 4)) }
            var (a, b, c, d) = (state[0], state[1], state[2], state[3])
            for i in 0..<64 {
                let mix: UInt32
                let word: Int
                switch i / 16 {
                case 0: (mix, word) = ((b & c) | (~b & d), i)
                case 1: (mix, word) = ((d & b) | (~d & c), (5 * i + 1) % 16)
                case 2: (mix, word) = (b ^ c ^ d, (3 * i + 5) % 16)
                default: (mix, word) = (c ^ (b | ~d), (7 * i) % 16)
                }
                let sum: UInt32 = a &+ mix &+ table[i] &+ words[word]
                let shift: UInt32 = shifts[i / 16 * 4 + i % 4]
                let turned: UInt32 = (sum << shift) | (sum >> (32 - shift))
                (a, d, c, b) = (d, c, b, b &+ turned)
            }
            state = [state[0] &+ a, state[1] &+ b, state[2] &+ c, state[3] &+ d]
        }
        // Lowest byte first.
        return state.map { String(format: "%08x", $0.byteSwapped) }.joined()
    }
}
