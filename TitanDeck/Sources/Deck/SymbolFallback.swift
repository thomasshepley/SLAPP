// Deck/SymbolFallback.swift
import Foundation

/// SF Symbols only exist on Apple's devices. This says what to show in place
/// of one anywhere else (the cart's Raspberry Pi), or for a symbol this
/// version of iPadOS doesn't have: an emoji, or failing that a short word.
/// It's written into every saved layout as `symbolFallback`, so whatever reads
/// the layout needs no list of its own.
enum SymbolFallback {
    /// By the start of the symbol's name, in whole dotted parts: "play"
    /// covers "play.fill" and "play.circle". The longest match wins.
    private static let emojis = [
        "play": "▶️", "stop": "⏹️", "pause": "⏸️", "playpause": "⏯️", "record": "⏺️",
        "forward": "⏩", "forward.end": "⏭️", "backward": "⏪", "backward.end": "⏮️",
        "arrow.right": "➡️", "arrow.left": "⬅️", "arrow.up": "⬆️", "arrow.down": "⬇️",
        "chevron.right": "➡️", "chevron.left": "⬅️", "chevron.up": "⬆️", "chevron.down": "⬇️",
        "arrow.uturn": "↩️", "arrow.uturn.right": "↪️", "arrow.uturn.forward": "↪️",
        "arrow.turn": "↩️", "arrow.clockwise": "🔄", "arrow.counterclockwise": "🔄", "arrow.triangle.2.circlepath": "🔄",
        "lightbulb": "💡", "lightbulb.slash": "🌑", "light.max": "🔆", "light.min": "🔅", "light.beacon": "🚨",
        "flashlight": "🔦", "lamp": "💡", "sun": "☀️", "moon": "🌙", "bolt": "⚡️", "sparkles": "✨", "flame": "🔥",
        "snowflake": "❄️", "cloud": "☁️", "cloud.rain": "🌧️", "cloud.bolt": "🌩️", "drop": "💧", "wind": "💨", "rainbow": "🌈",
        "thermometer": "🌡️", "film": "🎬", "movieclapper": "🎬", "video": "🎥", "camera": "📷", "tv": "📺", "display": "🖥️",
        "music": "🎵", "mic": "🎤", "speaker": "🔊", "speaker.slash": "🔇", "guitars": "🎸", "theatermasks": "🎭",
        "paintpalette": "🎨", "wand": "🪄", "slider": "🎚️", "link": "🔗", "gear": "⚙️", "gearshape": "⚙️",
        "star": "⭐️", "heart": "❤️", "flag": "🚩", "bell": "🔔", "lock": "🔒", "lock.open": "🔓", "eye": "👁️",
        "checkmark": "✅", "xmark": "❌", "exclamationmark": "⚠️", "plus": "➕", "minus": "➖",
        "person": "👤", "house": "🏠", "clock": "🕒", "timer": "⏱️", "trash": "🗑️",
    ]

    /// Where a character says it better than an emoji.
    private static let signs = ["square.grid": "☰", "square.stack": "☰", "line.3.horizontal": "☰"]

    static func emoji(for symbol: String) -> String? {
        var parts = parts(of: symbol)
        while !parts.isEmpty {
            let name = parts.joined(separator: ".")
            if let found = emojis[name] ?? signs[name] { return found }
            parts.removeLast()
        }
        return nil
    }

    /// What to show for a symbol: the emoji for it, or, when the key has no
    /// label to go by, the first part of its name ("tortoise.fill" is TORTOISE).
    static func automatic(for symbol: String?, label: String) -> String? {
        guard let symbol, let first = parts(of: symbol).first else { return nil }
        if let emoji = emoji(for: symbol) { return emoji }
        return label.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? String(first.prefix(longest)).uppercased() : nil
    }

    private static let longest = 8

    /// One typed in the editor: a couple of emoji or a short word.
    static func clean(_ text: String) -> String? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines).prefix(longest)
        return trimmed.isEmpty ? nil : String(trimmed)
    }

    private static func parts(of symbol: String) -> [String] {
        symbol.trimmingCharacters(in: .whitespacesAndNewlines).lowercased().split(separator: ".").map(String.init)
    }
}
