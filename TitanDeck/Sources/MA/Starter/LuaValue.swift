// MA/Starter/LuaValue.swift
import Foundation

/// Values written out as Lua source that's safe to run: names typed in the
/// app can't end a string early or slip a command in. Everything but plain
/// printable ASCII is written as a byte code, so quotes, new lines, emoji and
/// ]] can't be read as anything else. Pure, so it's tested.
indirect enum LuaValue: Equatable {
    case text(String)
    case number(Double)
    case bool(Bool)
    case list([LuaValue])
    /// Fields in order; a nil value is left out.
    case table([Field])

    struct Field: Equatable {
        var key: String
        var value: LuaValue?
    }

    static func fields(_ pairs: KeyValuePairs<String, LuaValue?>) -> LuaValue {
        .table(pairs.map { Field(key: $0.key, value: $0.value) })
    }

    static func whole(_ value: Int) -> LuaValue { .number(Double(value)) }

    var lua: String {
        switch self {
        case let .text(text): Self.quoted(text)
        case let .number(value): Self.digits(value)
        case let .bool(value): value ? "true" : "false"
        case let .list(items): "{\(items.map(\.lua).joined(separator: ","))}"
        case let .table(fields):
            "{\(fields.compactMap { field in field.value.map { "\(Self.key(field.key))=\($0.lua)" } }.joined(separator: ","))}"
        }
    }

    static func quoted(_ text: String) -> String {
        var out = "\""
        for byte in text.utf8 {
            switch byte {
            case 0x20 ... 0x7E where byte != UInt8(ascii: "\"") && byte != UInt8(ascii: "\\") && byte != UInt8(ascii: "]"):
                out.unicodeScalars.append(UnicodeScalar(byte))
            default:
                let code = String(byte)
                out += "\\" + String(repeating: "0", count: 3 - code.count) + code
            }
        }
        return out + "\""
    }

    /// Whole numbers without a point, others to a thousandth, always with a
    /// full stop. Anything that isn't a number is 0.
    private static func digits(_ value: Double) -> String {
        guard value.isFinite, abs(value) < 1e15 else { return "0" }
        let rounded = (value * 1000).rounded() / 1000
        return rounded == rounded.rounded() ? String(Int(rounded)) : String(rounded)
    }

    private static let words: Set<String> = [
        "and", "break", "do", "else", "elseif", "end", "false", "for", "function", "global", "goto", "if", "in", "local",
        "nil", "not", "or", "repeat", "return", "then", "true", "until", "while",
    ]

    private static func key(_ key: String) -> String {
        let plain = key.first.map { $0.isASCII && $0.isLetter } == true
            && key.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "_") } && !words.contains(key)
        return plain ? key : "[\(quoted(key))]"
    }
}
