import Foundation

/// Why there's no link to a grandMA2, in words for the screen.
enum MA2Failure: Error, Equatable {
    case unreachable
    case noAnswer
    case remotesOff
    case full
    case badLogin
    case administrator
    case notMA2(String)
    case lost
    case expired

    var text: String {
        switch self {
        case .unreachable:
            "Can't reach the console. Check its address, and that it's on and on this network."
        case .noAnswer:
            "Something's at that address, but it doesn't answer like a grandMA2."
        case .remotesOff:
            "Remotes aren't on. On the console, go to Setup > Console > Global Settings and set Remotes to Login Enabled."
        case .full:
            "All three of the console's web remotes are in use. Close one, then this connects by itself."
        case .badLogin:
            "The console didn't take that name and password. They're for a user in its User Setup, and capitals count."
        case .administrator:
            "grandMA2 doesn't let its Administrator user in from a remote. Make another user in the console's User Setup."
        case .notMA2(let app):
            "That's a \(app), not a grandMA2."
        case .lost:
            "Lost the console. Trying again."
        case .expired:
            "The console ended the session. Trying again."
        }
    }

    /// Telnet can still take commands when it's only the web remote that's missing.
    var telnetMayWork: Bool {
        switch self {
        case .remotesOff, .full, .unreachable, .noAnswer: true
        default: false
        }
    }

    static func login(_ user: String) -> MA2Failure {
        user.lowercased() == "administrator" ? .administrator : .badLogin
    }
}

/// How long to wait before the next try: longer each time, and always long
/// after a refused login, so a wrong password isn't hammered.
struct MA2Retry: Equatable {
    static let waits: [TimeInterval] = [1, 2, 4, 8, 15, 30]
    private var tries = 0

    mutating func worked() { tries = 0 }

    mutating func wait(after failure: MA2Failure) -> TimeInterval {
        defer { tries += 1 }
        switch failure {
        case .badLogin, .administrator, .notMA2: return Self.waits.last!
        case .remotesOff, .full: return max(8, Self.waits[min(tries, Self.waits.count - 1)])
        default: return Self.waits[min(tries, Self.waits.count - 1)]
        }
    }
}

/// Where the web remote is, from what's typed as the console's address.
/// The port's 80 unless the address has its own.
enum MA2Address {
    static func split(_ text: String) -> (host: String, port: Int?)? {
        var text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        for start in ["http://", "ws://"] where text.lowercased().hasPrefix(start) { text = String(text.dropFirst(start.count)) }
        text = text.split(separator: "/", omittingEmptySubsequences: false).first.map(String.init) ?? ""
        let parts = text.split(separator: ":", omittingEmptySubsequences: false)
        let host = parts.count == 2 ? String(parts[0]) : text
        guard !host.isEmpty, !host.contains(" ") else { return nil }
        guard parts.count == 2 else { return (host, nil) }
        guard let port = Int(parts[1]), (1...65535).contains(port) else { return nil }
        return (host, port)
    }

    static func web(_ text: String) -> URL? {
        guard let (host, port) = split(text) else { return nil }
        var parts = URLComponents()
        parts.scheme = "ws"
        parts.host = host
        parts.port = port
        parts.path = "/"
        parts.query = "ma=1"
        return parts.url
    }
}
