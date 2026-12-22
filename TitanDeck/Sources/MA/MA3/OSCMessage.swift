import Foundation

/// One OSC message with text arguments, the only sort TitanDeck sends.
enum OSCMessage {
    static func encode(_ address: String, _ text: String) -> Data {
        var data = padded(address)
        data.append(padded(",s"))
        data.append(padded(text))
        return data
    }

    /// OSC text ends in a zero and is filled up to a multiple of four.
    private static func padded(_ text: String) -> Data {
        var data = Data(text.utf8)
        data.append(contentsOf: [UInt8](repeating: 0, count: 4 - data.count % 4))
        return data
    }
}
