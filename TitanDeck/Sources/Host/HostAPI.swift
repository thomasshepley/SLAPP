// Host/HostAPI.swift
import Foundation

/// The TitanDeck Host's API (TitanDeckHost/src/Core/Api/Messages.cs) - change
/// both together. Plain HTTP on the show network; everything except hello
/// and pair needs the token from pairing.
enum HostProtocol {
    static let apiVersion = 1
    static let port = 4431
    /// Bonjour type the Host advertises. Also listed in NSBonjourServices.
    static let serviceType = "_titandeck-host._tcp"

    /// Fixes the Host accepts from the iPad (Fixer.AllowedFromIPad). The rest,
    /// like the Defender exclusion, have to be pressed on the PC itself.
    static let fixesAllowedFromIPad: Set<String> = [
        "AllowRemoteDesktop", "StartRemoteDesktop", "RestartRemoteDesktop",
        "UpdateRdpWrapIni", "AddFirewallRules",
    ]

    /// Community-maintained rdpwrap.ini. The iPad fetches it when the PC has
    /// no internet, then hands it to the Host.
    static let rdpWrapIniURL = URL(string: "https://raw.githubusercontent.com/sebaxakerhtc/rdpwrap.ini/master/rdpwrap.ini")!

    /// The official RDP Wrapper release the Host accepts (same pin as the
    /// Host's RdpWrapperRelease): fetched here for a PC without internet.
    static let rdpWrapperURL = URL(string: "https://github.com/stascorp/rdpwrap/releases/download/v1.6.2/RDPWrap-v1.6.2.zip")!
    static let rdpWrapperSHA256 = "35a9481ddbed5177431a9ea4bd09468fe987797d7b1231d64942d17eb54ec269"
}

struct HostHello: Codable, Equatable {
    var name: String
    var machineName: String
    var hostVersion: String
    var apiVersion: Int
    var paired: Bool
}

struct HostPairRequest: Codable, Equatable {
    var code: String
    var deviceName: String
}

struct HostPairResponse: Codable, Equatable {
    var token: String
    var hostName: String
    var deviceId: String
}

struct HostCheck: Codable, Equatable, Identifiable {
    enum State: String, Codable {
        case ok, warning, problem

        init(from decoder: Decoder) throws {
            let raw = try decoder.singleValueContainer().decode(String.self)
            self = State(rawValue: raw) ?? .problem
        }
    }

    var id: String
    var title: String
    var state: State
    var detail: String
    var fix: String?
    var fixTitle: String?

    /// A fix the iPad can trigger, rather than one for the PC's own window.
    var canFixFromIPad: Bool { fix.map(HostProtocol.fixesAllowedFromIPad.contains) ?? false }
}

struct HostStatus: Codable, Equatable {
    var overall: HostCheck.State
    var checks: [HostCheck]
    var edition: String
    var windowsVersion: String
    var termsrvVersion: String
    var titanRunning: Bool
    var filesWaitingForIPad: Int
    var hostVersion: String
    /// "test" or "show" (Host 0.7+; nil from older Hosts).
    var mode: String?
}

/// `POST /api/v1/desk/keys` (Host 0.10+): keypad keys to type on the PC for Titan.
struct HostDeskKeysRequest: Codable, Equatable {
    let keys: [String]
    /// The fixtures a level on its own is for (Host 0.21.1): another device
    /// may have selected something else meanwhile. An older Host ignores it.
    var selected: [Int]?
}

/// The Host's answer to desk keys. `confirmed` (Host 0.19+): its window
/// reported it typed them all; an older Host answers as soon as they're queued.
struct HostDeskKeysResponse: Codable, Equatable {
    let typed: Int?
    let confirmed: Bool?
}

struct HostFixRequest: Codable, Equatable {
    var action: String
}

struct HostFixResult: Codable, Equatable {
    var success: Bool
    var message: String
}

struct HostFileEntry: Codable, Equatable, Identifiable, Hashable {
    var name: String
    var size: Int64
    var modified: Date
    var id: String { name }
}

struct HostUploadResult: Codable, Equatable {
    var savedAs: String
    var size: Int64
}

struct HostIniResult: Codable, Equatable {
    var supportsThisPc: Bool
    var build: String
    var updated: String?
}

/// Remote desktop picture settings on the PC (Host 0.2+).
struct HostRdpQuality: Codable, Equatable {
    var imageQuality: String
    var profile: String
    var frameRate: Int
    /// "best", "balanced", "weakSignal", or nil when customised.
    var preset: String?
}

struct HostRdpQualityRequest: Codable, Equatable {
    var preset: String?
    var imageQuality: String?
    var profile: String?
    var frameRate: Int
}

/// `{ "error": "..." }`, which the Host sends with a 4xx.
/// `GET /api/v1/dmx` (Host 0.3+): universes heard over sACN, the ones it's
/// listening to, and why it can't listen, if it can't.
struct HostDmxSummary: Codable, Equatable {
    let universes: [Int]
    let listening: [Int]
    let problem: String?
}

/// `GET /api/v1/dmx/{universe}?start=&count=`: live levels, 0-255, from `start`.
struct HostDmxLevels: Codable, Equatable {
    let universe: Int
    let start: Int
    let levels: [Int]
    let priority: Int
    let sources: [String]
    let ageMs: Int
}

/// One fixture's level now (0...1), or why the Host hasn't got one.
/// `source` is how its dimmer channel is known: "learnt", "personality" or "dimmer".
struct HostFixtureLevel: Codable, Equatable {
    let user: Int
    let level: Double?
    let why: String?
    let source: String?
    let universe: Int?
}

/// `GET /api/v1/levels?users=404,405` (Host 0.20+): fixtures' levels, worked
/// out on the PC from the sACN it hears and Titan's patch.
struct HostLevels: Codable, Equatable {
    let fixtures: [HostFixtureLevel]
    let hearing: [Int]?
    let problem: String?
}

/// `POST /api/v1/levels/expect`: the deck is about to set these fixtures to a level (0...1).
struct HostLevelsExpect: Codable, Equatable {
    let fixtures: [Int]
    let level: Double
}

/// `GET /api/v1/patch` (Host 0.6+): the show's patch from Titan's patch
/// report (Disk > Reports), with each fixture's intensity channels when the
/// Host found its personality.
struct HostPatch: Codable, Equatable {
    /// A report's file name, or "Titan over CITP (address)" when Titan sent
    /// the patch itself.
    let source: String?
    /// When Titan wrote the report, or when its patch last changed over CITP.
    /// A report picked by hand in the Host's window is dated when it was
    /// picked. The PC's clock. Nil from a Host that doesn't say.
    let written: Date?
    let fixtures: [HostPatchFixture]
    let problem: String?

    init(source: String?, written: Date? = nil, fixtures: [HostPatchFixture], problem: String?) {
        self.source = source
        self.written = written
        self.fixtures = fixtures
        self.problem = problem
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        source = try c.decodeIfPresent(String.self, forKey: .source)
        // A time that can't be read mustn't lose the patch: live levels use it too.
        written = (try? c.decodeIfPresent(Date.self, forKey: .written)) ?? nil
        fixtures = try c.decode([HostPatchFixture].self, forKey: .fixtures)
        problem = try c.decodeIfPresent(String.self, forKey: .problem)
    }
}

/// One patched fixture. `universe` is Titan's DMX line (taken as the sACN
/// universe); `intensity` counts from the fixture's first channel (0).
struct HostPatchFixture: Codable, Equatable {
    let user: Int
    let model: String?
    let mode: String?
    let universe: Int
    let address: Int
    let channels: Int?
    let intensity: [Int]?
}

/// `GET /api/v1/citp/selection` (Host 0.9+): the desk's selection as Titan
/// shares it with visualisers over CITP, when the Host's CITP link is on
/// (Test or Show mode) and Titan has connected. `fixtures` are user numbers.
struct HostCitpSelection: Codable, Equatable {
    let enabled: Bool
    let linked: Bool
    let peer: String?
    let fixtures: [Int]
    let problem: String?
}

// MARK: - Titan actions (Host 0.14+)

/// `POST /api/v1/actions/cue-fade`: a cue's fade time, set by the Host on the
/// Titan PC (so a better way of doing it only needs a Host update).
struct HostCueFadeRequest: Codable, Equatable {
    let titanId: Int
    let fadeOut: Bool
    let seconds: Double
}

/// What the Host did for a Titan action: whether it worked (checked on the
/// cue, or the desk's selection over CITP), in a line, and every step.
struct HostTitanAction: Codable, Equatable {
    let ok: Bool
    let message: String
    let steps: [String]
}

// MARK: - Groups (Host 0.17+)

/// `GET /api/v1/groups/{titanId}/fixtures`: a Titan group's fixture numbers.
struct HostGroupFixtures: Codable, Equatable {
    let ok: Bool
    let fixtures: [Int]
    let message: String
    let steps: [String]
}

// MARK: - FX (Host 0.16+, Test mode)

/// One control of a Prism layer fixture and its value, as Titan's attribute editor shows it.
struct HostFxControlValue: Codable, Equatable {
    let control: String
    let value: Double
}

/// `POST /api/v1/fx/layer`: a Prism layer fixture's controls set on the
/// WebAPI user's programmer, and/or released.
struct HostFxLayerRequest: Codable, Equatable {
    let fixture: Int
    let values: [HostFxControlValue]
    let release: Bool
}

/// `POST /api/v1/fx/group`: a pixel map's group changed: "replace", "add" or
/// "remove" the fixtures (user numbers), or "zone" (an FXZone group by its
/// handle's Titan id).
struct HostFxGroupRequest: Codable, Equatable {
    let group: Int
    let mode: String
    let fixtures: [Int]
    let zoneTitanId: Int?
}

/// A control name and its id on the probed fixture (nil: it hasn't got one).
struct HostFxControl: Codable, Equatable {
    let name: String
    let id: Int?
}

/// `GET /api/v1/fx/probe`: which controls a Prism layer fixture has.
struct HostFxProbe: Codable, Equatable {
    let fixture: Int
    let controls: [HostFxControl]
    let steps: [String]
}

/// `GET /api/v1/fx/media` (Host 0.18+): the clips Prism has, bank by bank.
struct HostPrismMedia: Codable, Equatable {
    let ok: Bool
    /// Prism's project file (or the media folder) the Host read.
    let source: String
    let modified: String?
    let banks: [HostPrismBank]
    let message: String
    let steps: [String]
}

/// A Prism bank (Titan's Folder): its place from 0, and a number if its folder name starts with one.
struct HostPrismBank: Codable, Equatable {
    let index: Int
    let number: Int?
    let name: String
    let clips: [HostPrismClip]
}

/// A clip in a bank (Titan's File) and its file on the PC.
struct HostPrismClip: Codable, Equatable {
    let index: Int
    let number: Int?
    let name: String
    let path: String?
    let bytes: Int?
    let exists: Bool
}

// MARK: - Slate Book (Host 0.13+)

/// The slate showing: slate on the clapper, take, day or night, FX.
struct HostSlateState: Codable, Equatable {
    var slate: String
    var take: Int
    var night: Bool
    var fx: Bool
}

/// One thing that changed: fixture user number (nil for a bare address like
/// "U1.37"), attribute, percent before and after.
struct HostLookChange: Codable, Equatable, Hashable {
    var fixture: Int?
    var what: String
    var before: Double
    var after: Double
}

/// A line of the Slate Book. Kind is "slate", "take" or "change".
struct HostSlateEntry: Codable, Equatable, Identifiable {
    var id: Int
    var time: Date
    var kind: String
    var slate: String
    var take: Int
    var night: Bool
    var fx: Bool
    var changes: [HostLookChange]
    var note: String?
}

/// `GET /api/v1/slate`: the slate showing and a day's book, oldest first.
struct HostSlateBook: Codable, Equatable {
    var day: String
    var state: HostSlateState
    var entries: [HostSlateEntry]
    var days: [String]
    var listening: Bool
    var patched: Int
    var problem: String?
}

/// `GET /api/v1/slate/match/{day}/{id}`: what's different now (before = then, after = now).
struct HostSlateMatch: Codable, Equatable {
    var entry: HostSlateEntry
    var differences: [HostLookChange]
    var listening: Bool
}

struct HostSlateNewRequest: Codable { var slate: String? }
struct HostSlateSetRequest: Codable {
    var night: Bool?
    var fx: Bool?
    var slate: String?
    var take: Int?
}
struct HostSlateNoteRequest: Codable {
    var day: String
    var id: Int
    var note: String?
}

// MARK: - Slates as Titan cues (Host 0.23+, Test mode)

/// A line of the Slate Book saved as a cue on Titan, found again by Titan's
/// id and its legend together. State: "ready", "live", "missing", "changed"
/// (recorded over or renamed) or "unknown" (Titan isn't answering).
struct HostSlateCue: Codable, Equatable, Identifiable {
    var id: String
    var day: String
    var entryId: Int
    var slate: String
    var take: Int
    var night: Bool
    var fx: Bool
    var saved: Date
    var legend: String
    var place: String
    var state: String

    var isLive: Bool { state == "live" }
    /// Titan still has the very cue that was saved, so it can be recalled.
    var isThere: Bool { state == "live" || state == "ready" }
}

/// `GET /api/v1/slate/cues`: newest first.
struct HostSlateCues: Codable, Equatable {
    var cues: [HostSlateCue]
    /// False in the Host's Show mode: no saving or recalling.
    var allowed: Bool
    var problem: String?
}

struct HostSlateCueSaveRequest: Codable { var day: String?; var id: Int? }
struct HostSlateCueRequest: Codable { var id: String }

/// What the Host did about a slate cue, in a line, and every step.
struct HostSlateCueAction: Codable, Equatable {
    var ok: Bool
    var message: String
    var steps: [String]
    var cue: HostSlateCue?
}

struct HostErrorBody: Codable {
    var error: String?
    var message: String?
    /// Desk keys refused before the first one was typed (Host 0.21.1).
    var nothingTyped: Bool?
}

enum HostAPI {
    /// The Host speaks camelCase JSON with ISO 8601 dates (with or without
    /// fractional seconds, depending on the value).
    static let decoder: JSONDecoder = {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .custom { decoder in
            let text = try decoder.singleValueContainer().decode(String.self)
            if let date = parseDate(text) { return date }
            throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath,
                                                    debugDescription: "Not a date: \(text)"))
        }
        return decoder
    }()

    static let encoder = JSONEncoder()

    static func parseDate(_ text: String) -> Date? {
        let withFraction = ISO8601DateFormatter()
        withFraction.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = withFraction.date(from: text) { return date }
        let plain = ISO8601DateFormatter()
        plain.formatOptions = [.withInternetDateTime]
        if let date = plain.date(from: text) { return date }
        // .NET writes 7 fractional digits, which ISO8601DateFormatter can refuse.
        if let dot = text.firstIndex(of: "."),
           let end = text[dot...].firstIndex(where: { $0 == "Z" || $0 == "+" || $0 == "-" }) {
            let digits = text[text.index(after: dot) ..< end]
            let trimmed = text[..<dot] + "." + digits.prefix(3) + text[end...]
            return withFraction.date(from: String(trimmed))
        }
        return nil
    }

    /// `http://<host>:4431/api/v1/<path>`, or nil for an empty address. The
    /// address may carry its own port ("10.0.0.5:5000") for testing.
    static func url(host: String, path: String, query: [URLQueryItem] = []) -> URL? {
        guard let (name, port) = splitAddress(host) else { return nil }
        var components = URLComponents()
        components.scheme = "http"
        components.host = name
        components.port = port
        components.path = "/api/v1/" + path
        components.queryItems = query.isEmpty ? nil : query
        return components.url
    }

    /// Just the host of an address: "10.0.0.5:4431" -> "10.0.0.5",
    /// "[fe80::1]:4431" -> "fe80::1". For Titan and the remote desktop, which
    /// have their own ports.
    static func hostOnly(_ address: String) -> String {
        let text = cleanAddress(address)
        if text.hasPrefix("["), let end = text.firstIndex(of: "]") {
            return String(text[text.index(after: text.startIndex) ..< end])
        }
        let colons = text.filter { $0 == ":" }.count
        return colons == 1 ? String(text.prefix { $0 != ":" }) : text
    }

    /// When the Host moves address (Change Address), Titan and the remote
    /// desktop can move with it (they're on the same PC). The remote desktop
    /// keeps following Titan (an empty address) wherever it can.
    static func follow(titanHost: String, rdpHost: String, to newAddress: String,
                       titan: Bool, remote: Bool) -> (titanHost: String, rdpHost: String) {
        let new = hostOnly(newAddress)
        let titanNow = titanHost.trimmingCharacters(in: .whitespacesAndNewlines)
        let rdpOwn = rdpHost.trimmingCharacters(in: .whitespacesAndNewlines)
        let rdpNow = rdpOwn.isEmpty ? titanNow : rdpOwn
        let titanAfter = titan ? new : titanNow
        let rdpWanted = remote ? new : rdpNow
        return (titanAfter, rdpWanted == titanAfter ? "" : rdpWanted)
    }

    /// Trims an address and drops an interface ending: "192.168.1.20%en0" ->
    /// "192.168.1.20" (also "[fe80::1%en0]:4431" -> "[fe80::1]:4431"), so one
    /// that came from discovery, or was pasted from it, still works.
    static func cleanAddress(_ address: String) -> String {
        var text = address.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let percent = text.firstIndex(of: "%") else { return text }
        let stop: Character = text.hasPrefix("[") ? "]" : ":"
        text.removeSubrange(percent ..< (text[percent...].firstIndex(of: stop) ?? text.endIndex))
        return text
    }

    /// "pc.local" -> ("pc.local", 4431); "10.0.0.5:5000" -> ("10.0.0.5", 5000);
    /// "[fe80::1]:4431" -> ("fe80::1", 4431).
    static func splitAddress(_ address: String) -> (String, Int)? {
        let trimmed = address.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        if trimmed.hasPrefix("["), let close = trimmed.firstIndex(of: "]") {
            let name = String(trimmed[trimmed.index(after: trimmed.startIndex) ..< close])
            let rest = trimmed[trimmed.index(after: close)...]
            let port = rest.hasPrefix(":") ? Int(rest.dropFirst()) : nil
            return name.isEmpty ? nil : (name, port ?? HostProtocol.port)
        }
        let colons = trimmed.filter { $0 == ":" }.count
        if colons == 1, let colon = trimmed.firstIndex(of: ":"),
           let port = Int(trimmed[trimmed.index(after: colon)...]), (1 ... 65535).contains(port) {
            return (String(trimmed[..<colon]), port)
        }
        return (trimmed, HostProtocol.port)   // a name, an IPv4 address or a bare IPv6 address
    }

    /// Keeps the six digits from whatever was typed or pasted ("482 913").
    static func normaliseCode(_ text: String) -> String {
        String(text.filter(\.isASCII).filter(\.isNumber).prefix(6))
    }

    /// "482 913" for display.
    static func displayCode(_ code: String) -> String {
        code.count > 3 ? "\(code.prefix(3)) \(code.dropFirst(3))" : code
    }
}

/// Things that go wrong talking to the Host, in words for the screen.
enum HostError: LocalizedError, Equatable {
    case noAddress
    /// The PC no longer knows this iPad (removed in the Host window).
    case notPaired
    case refused(String)
    /// Desk keys the Host refused before typing any, so the line can be sent again.
    case notTyped(String)
    case server(Int, String?)
    case unreachable(String)
    case incompatible(Int)

    var errorDescription: String? {
        switch self {
        case .noAddress: "No PC address set."
        case .notPaired: "The PC doesn't recognise this device any more. Pair again."
        case .refused(let message), .notTyped(let message): message
        case .server(let code, let message): message ?? "The Host answered with error \(code)."
        case .unreachable(let detail): "Can't reach TitanDeck Host on the PC. \(detail)"
        case .incompatible(let version):
            "The Host on the PC speaks a newer version (\(version)). Update TitanDeck."
        }
    }

    /// Turns a non-2xx answer into an error.
    static func from(status: Int, body: Data) -> HostError {
        let answer = try? HostAPI.decoder.decode(HostErrorBody.self, from: body)
        let message = answer.flatMap { $0.error ?? $0.message }
        switch status {
        case 401: return .notPaired
        case 403: return .refused(message ?? "The PC said no.")
        case 409 where answer?.nothingTyped == true: return .notTyped(message ?? "The keys weren't typed.")
        default: return .server(status, message)
        }
    }
}
