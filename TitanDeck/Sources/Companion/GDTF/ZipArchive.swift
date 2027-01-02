// Companion/GDTF/ZipArchive.swift
import Compression
import Foundation

/// Just enough of a zip reader to get one file out of a .gdtf: iOS has
/// nothing built in for it. Reads the list at the end of the archive, then
/// the file, stored or deflated. Every offset is checked, as the archive came
/// from somewhere else.
struct ZipArchive {
    enum Problem: LocalizedError, Equatable {
        case notAZip, damaged, tooBig

        var errorDescription: String? {
            switch self {
            case .notAZip: "It isn't a GDTF file."
            case .damaged: "The file is damaged."
            case .tooBig: "What's inside is too big to read."
            }
        }
    }

    struct Entry: Equatable {
        var name: String
        fileprivate var method: Int
        fileprivate var packed: Int
        fileprivate var size: Int
        fileprivate var offset: Int
    }

    let entries: [Entry]
    private let data: Data
    /// Nothing worth reading here is anywhere near this big.
    static let biggest = 64 << 20

    init(_ data: Data) throws {
        // Indexes from 0, whatever slice this is.
        self.data = data.startIndex == 0 ? data : Data(data)
        let bytes = self.data
        func number(_ at: Int, _ count: Int) throws -> Int { try Self.number(bytes, at, count) }

        // The end record is last, before a comment of up to 64 KB.
        guard bytes.count >= 22 else { throw Problem.notAZip }
        var end = bytes.count - 22
        let stop = max(0, end - 65535)
        while try number(end, 4) != 0x0605_4B50 {
            guard end > stop else { throw Problem.notAZip }
            end -= 1
        }
        var at = try number(end + 16, 4)
        var found: [Entry] = []
        for _ in 0 ..< (try number(end + 10, 2)) {
            guard try number(at, 4) == 0x0201_4B50 else { throw Problem.damaged }
            let nameLength = try number(at + 28, 2)
            let nameStart = at + 46
            guard nameStart + nameLength <= bytes.count else { throw Problem.damaged }
            found.append(Entry(name: String(decoding: bytes[nameStart ..< nameStart + nameLength], as: UTF8.self),
                               method: try number(at + 10, 2), packed: try number(at + 20, 4),
                               size: try number(at + 24, 4), offset: try number(at + 42, 4)))
            at = nameStart + nameLength + (try number(at + 30, 2)) + (try number(at + 32, 2))
        }
        entries = found
    }

    func contents(of entry: Entry) throws -> Data {
        guard entry.size <= Self.biggest else { throw Problem.tooBig }
        guard try Self.number(data, entry.offset, 4) == 0x0403_4B50 else { throw Problem.damaged }
        let start = entry.offset + 30 + (try Self.number(data, entry.offset + 26, 2)) + (try Self.number(data, entry.offset + 28, 2))
        guard start + entry.packed <= data.count else { throw Problem.damaged }
        let packed = data[start ..< start + entry.packed]
        switch entry.method {
        case 0: return Data(packed)
        case 8: return try Self.inflate(Data(packed), size: entry.size)
        default: throw Problem.damaged
        }
    }

    /// Never writes more than the archive says there is.
    private static func inflate(_ packed: Data, size: Int) throws -> Data {
        guard size > 0, !packed.isEmpty else { return Data() }
        var out = Data(count: size)
        let written = out.withUnsafeMutableBytes { to in
            packed.withUnsafeBytes { from in
                compression_decode_buffer(to.bindMemory(to: UInt8.self).baseAddress!, size,
                                          from.bindMemory(to: UInt8.self).baseAddress!, packed.count, nil, COMPRESSION_ZLIB)
            }
        }
        guard written == size else { throw Problem.damaged }
        return out
    }

    /// Little-endian, as zips are.
    private static func number(_ data: Data, _ at: Int, _ count: Int) throws -> Int {
        guard at >= 0, at + count <= data.count else { throw Problem.damaged }
        return (0 ..< count).reduce(0) { $0 | Int(data[at + $1]) << (8 * $1) }
    }
}
