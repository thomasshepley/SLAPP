import Foundation

/// The language of grandMA2's web remote: JSON over a WebSocket. MA doesn't
/// document it, so this follows what other people's open source remotes send
/// and what they recorded coming back - mostly gMA2PiControl and
/// GrandMA2_Websocket_Test (both MIT), checked against MIDIMonster's maweb.
/// Pure, so it's tested.
enum MA2Request {
    /// Asks for a session, once the console says it's ready.
    static func hello() -> String { json(["session": 0]) }

    /// The password goes as its MD5, which is how the console wants it.
    static func login(user: String, password: String, session: Int) -> String {
        json(["requestType": "login", "username": user, "password": MA2MD5.hex(password),
              "session": session, "maxRequests": 10])
    }

    /// Needed every 10 seconds, or the console ends the session.
    static func keepAlive(session: Int) -> String { json(["session": session]) }

    /// Frees the session: the console only has three.
    static func close(session: Int) -> String {
        json(["requestType": "close", "session": session, "maxRequests": 1])
    }

    static func command(_ line: String, session: Int) -> String {
        json(["requestType": "command", "command": line, "session": session, "maxRequests": 0])
    }

    /// A web remote key, going down or up. It types on this session's own command line.
    static func key(_ name: String, down: Bool, submits: Bool = false, session: Int) -> String {
        var fields: [String: Any] = ["requestType": "keyname", "keyname": name, "value": down ? 1 : 0,
                                     "session": session, "maxRequests": 0]
        if submits { fields["autoSubmit"] = true }
        return json(fields)
    }

    /// Which lights are on (Highlight, Solo...), and the prompt.
    static func lights(session: Int) -> String {
        json(["requestType": "getdata", "data": "set,clear,solo,high", "session": session, "maxRequests": 1])
    }

    /// Executors from `first` (1 or 101 up). Page nil is the one the console's on.
    static func executors(first: Int, count: Int, page: Int?, session: Int) -> String {
        let kind = first > 100 ? 3 : 2
        return json(["requestType": "playbacks", "startIndex": [first - 1], "itemsCount": [count],
                     "pageIndex": pageIndex(page), "itemsType": [kind], "view": kind,
                     "execButtonViewMode": kind == 3 ? 2 : 1, "buttonsViewMode": 0,
                     "session": session, "maxRequests": 1])
    }

    /// `line` is what's on this session's command line, so Store then an
    /// executor stores on it.
    static func press(_ press: MA2Press, down: Bool, line: String, session: Int) -> String {
        json(["requestType": "playbacks_userInput", "cmdline": line, "execIndex": press.number - 1,
              "pageIndex": pageIndex(press.page), "buttonId": press.button, "pressed": down, "released": !down,
              "type": 0, "session": session, "maxRequests": 0])
    }

    /// `level` is 0-1.
    static func fader(number: Int, page: Int?, level: Double, session: Int) -> String {
        json(["requestType": "playbacks_userInput", "execIndex": number - 1, "pageIndex": pageIndex(page),
              "faderValue": rounded(level), "type": 1, "session": session, "maxRequests": 0])
    }

    /// The encoder bar. "update" leaves out the attributes' library names.
    static func presetTypes(full: Bool, session: Int) -> String {
        json(["requestType": "presetTypes", "type": full ? "full" : "update", "session": session, "maxRequests": 1])
    }

    static func turn(attribute: String, by amount: Double, session: Int) -> String {
        json(["requestType": "encoder", "name": attribute, "value": rounded(amount), "session": session, "maxRequests": 0])
    }

    /// A key on the console itself, through its Lua. The user needs admin rights.
    static func hardKey(_ code: Int, down: Bool, held: Bool = false) -> String {
        "LUA 'gma.canbus.hardkey(\(code), \(down), \(held))'"
    }

    private static func pageIndex(_ page: Int?) -> Int { page.map { $0 - 1 } ?? -1 }

    private static func rounded(_ value: Double) -> Double { (value * 10_000).rounded() / 10_000 }

    private static func json(_ fields: [String: Any]) -> String {
        let data = try? JSONSerialization.data(withJSONObject: fields, options: [.sortedKeys, .withoutEscapingSlashes])
        return data.map { String(decoding: $0, as: UTF8.self) } ?? "{}"
    }
}

/// One executor button. Page nil is the page the console's on.
struct MA2Press: Hashable {
    var page: Int?
    var number: Int
    /// 0 is the button under the fader, 1 and 2 the ones above it.
    var button = 0
}

/// Something the web remote said.
struct MA2Reply: Equatable {
    enum Kind: Equatable {
        /// First thing it says; "gma2", or "dot2" from a dot2.
        case ready(app: String?)
        case session(Int)
        case login(Bool)
        case lights([String: String])
        case executors(kind: Int, page: Int, slots: [MA2Slot])
        case presetTypes([MA2PresetType])
        case other
    }

    var kind: Kind = .other
    /// This session's command line, sent back after a key.
    var line: String?
    /// The user isn't allowed to do what was asked.
    var denied = false

    init?(_ text: String) {
        guard let json = (try? JSONSerialization.jsonObject(with: Data(text.utf8))) as? [String: Any] else { return nil }
        denied = json["accessDenied"] as? Bool ?? false
        line = json["text"] as? String
        switch json["responseType"] as? String {
        case "login":
            kind = .login(json["result"] as? Bool ?? false)
        case "getdata":
            var lights: [String: String] = [:]
            for entry in json["data"] as? [[String: Any]] ?? [] {
                for (key, value) in entry { lights[key] = "\(value)" }
            }
            kind = .lights(lights)
        case "playbacks":
            let groups = json["itemGroups"] as? [[String: Any]] ?? []
            let slots = groups.flatMap { group in
                (group["items"] as? [[[String: Any]]] ?? []).flatMap { $0 }.flatMap(MA2Slot.read)
            }
            kind = .executors(kind: json.int("responseSubType") ?? 0, page: json.int("iPage") ?? 0, slots: slots)
        case "presetTypes":
            kind = .presetTypes((json["pre"] as? [[String: Any]] ?? []).map(MA2PresetType.init))
        case nil:
            if json["status"] as? String == "server ready" {
                kind = .ready(app: json["appType"] as? String)
            } else if json["connections_limit_reached"] != nil {
                kind = .session(-2)
            } else if let session = json.int("session") {
                kind = .session(session)
            } else if let result = json["result"] as? Bool {
                kind = .login(result)
            }
        default:
            break
        }
    }
}

/// An executor as the web remote shows it. A wide fader executor comes as one
/// of these for each fader, a wide button as one with its width.
struct MA2Slot: Equatable {
    /// 1-90 faders, 101-190 buttons.
    var number: Int
    var name: String
    /// "LT", "HT", "Sp", " N"... or empty.
    var kind: String
    /// "14", or "3.1" for a special master.
    var object: String
    var colour: String?
    var selected: Bool
    var on: Bool
    var width: Int
    var button: String?
    /// The two over a fader, the lower first.
    var more: [String]?
    var fader: String?
    /// 0-1.
    var level: Double?
    var levelText: String?
    /// Previous, current and next, or just the current one. Empty where there's none.
    var cues: [String]

    var isEmpty: Bool { kind.trimmingCharacters(in: .whitespaces).isEmpty && object.isEmpty && name.isEmpty }

    static func read(_ item: [String: Any]) -> [MA2Slot] {
        guard let index = item.int("iExec") else { return [] }
        var slot = MA2Slot(
            number: index + 1, name: item.text("tt"), kind: item.text("oType"), object: item.text("oI"),
            colour: (item["bdC"] as? String).flatMap(colour), selected: item["bC"] as? String == "#00FF00",
            on: (item.int("isRun") ?? 0) != 0, width: max(item.int("combinedItems") ?? 1, 1),
            cues: ((item["cues"] as? [String: Any])?["items"] as? [[String: Any]] ?? []).map { $0["t"] as? String ?? "" })

        guard let blocks = item["executorBlocks"] as? [[String: Any]], !blocks.isEmpty else {
            let bottom = (item["bottomButtons"] as? [String: Any])?["items"] as? [[String: Any]]
            slot.button = bottom?.first?.text("n").nonEmpty
            return [slot]
        }
        return blocks.enumerated().map { offset, block in
            var one = slot
            one.number += offset
            one.width = 1
            one.button = block.text("button1").nonEmpty
            let more = [block.text("button2"), block.text("button3")]
            one.more = more.contains { !$0.isEmpty && $0 != "Empty" } ? more.map { $0 == "Empty" ? "" : $0 } : nil
            if let fader = block["fader"] as? [String: Any], let top = fader.double("max"), top > 0 {
                let bottom = fader.double("min") ?? 0
                one.fader = (fader["tt"] as? String)?.nonEmpty
                one.level = fader.double("v").map { min(max(($0 - bottom) / (top - bottom), 0), 1) }
                one.levelText = (fader["vT"] as? String)?.nonEmpty
            }
            return one
        }
    }

    static func colour(_ text: String) -> String? {
        let hex = text.hasPrefix("#") ? String(text.dropFirst()) : text
        return hex.count == 6 && hex.allSatisfy(\.isHexDigit) ? hex.uppercased() : nil
    }
}

/// A preset type on the encoder bar (Dimmer, Position...) with its features and their attributes.
struct MA2PresetType: Equatable {
    struct Feature: Equatable {
        var name: String
        var selected: Bool
        var attributes: [Attribute]
    }

    struct Attribute: Equatable {
        /// Its library name, "PAN". Only in a full answer.
        var library: String?
        var name: String
        var selected: Bool
        /// What the encoder reads. Only for the ones on the encoders now.
        var readout: String?
        var colour: String?
    }

    var name: String?
    var selected: Bool
    var features: [Feature]

    init(name: String?, selected: Bool, features: [Feature]) {
        self.name = name
        self.selected = selected
        self.features = features
    }

    init(_ json: [String: Any]) {
        name = (json["np"] as? String)?.nonEmpty ?? (json["n"] as? String)?.nonEmpty
        selected = json["s"] as? Bool ?? false
        features = (json["fea"] as? [[String: Any]] ?? []).map { feature in
            Feature(name: feature["np"] as? String ?? "", selected: feature["s"] as? Bool ?? false,
                    attributes: (feature["att"] as? [[String: Any]] ?? []).map { attribute in
                        Attribute(library: (attribute["n"] as? String)?.nonEmpty, name: attribute["np"] as? String ?? "",
                                  selected: attribute["s"] as? Bool ?? false, readout: attribute["t"] as? String,
                                  colour: (attribute["c"] as? String).flatMap(MA2Slot.colour))
                    })
        }
    }

    /// The names from the last full answer put onto a newer short one. Nil if
    /// they don't line up any more, so a full one's needed.
    static func merge(_ update: [MA2PresetType], names full: [MA2PresetType]) -> [MA2PresetType]? {
        guard update.count == full.count else { return nil }
        var merged = update
        for t in update.indices {
            guard update[t].features.count == full[t].features.count else { return nil }
            merged[t].name = update[t].name ?? full[t].name
            for f in update[t].features.indices {
                let new = update[t].features[f].attributes, old = full[t].features[f].attributes
                guard new.map(\.name) == old.map(\.name) else { return nil }
                for a in new.indices where new[a].library == nil {
                    merged[t].features[f].attributes[a].library = old[a].library
                }
            }
        }
        return merged
    }
}

extension String {
    fileprivate var nonEmpty: String? { isEmpty ? nil : self }
}

extension [String: Any] {
    fileprivate func int(_ key: String) -> Int? { (self[key] as? NSNumber)?.intValue }
    fileprivate func double(_ key: String) -> Double? { (self[key] as? NSNumber)?.doubleValue }
    /// Most of its words come as {"t": "Flash", "c": "#FFFFFF"}.
    fileprivate func text(_ key: String) -> String { (self[key] as? [String: Any])?["t"] as? String ?? "" }
}
