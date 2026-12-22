import Foundation

/// A command being typed in the app, one key at a time, for the keywords the
/// console gives us no key for. Pure, so it's tested.
struct MA2CommandLine: Equatable {
    private(set) var text = ""

    init(_ text: String = "") { self.text = Self.clean(text) }

    var isEmpty: Bool { text.isEmpty }

    mutating func type(_ word: String) {
        let sticks = { (c: Character) in c.isNumber || c == "." }
        // Digits run together, and an option hangs on to its slash.
        let joined = text.last.map { (sticks($0) && word.allSatisfy(sticks)) || $0 == "/" } ?? true
        text += joined ? word : " " + word
    }

    /// Oops: the last word, or the last digit of a number.
    mutating func removeLast() {
        if let last = text.last, last.isNumber || last == "." {
            text.removeLast()
        } else {
            text = text.split(separator: " ").dropLast().joined(separator: " ")
        }
        text = text.trimmingCharacters(in: .whitespaces)
    }

    /// Without the prompt, "[Channel]>", if the console sent it along.
    static func clean(_ text: String) -> String {
        var text = text.trimmingCharacters(in: .whitespaces)
        if text.hasPrefix("["), let end = text.range(of: "]>") { text = String(text[end.upperBound...]) }
        return text.trimmingCharacters(in: .whitespaces)
    }
}
