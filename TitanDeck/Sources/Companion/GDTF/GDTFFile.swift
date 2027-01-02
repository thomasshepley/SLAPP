// Companion/GDTF/GDTFFile.swift
import Foundation

/// A .gdtf file read into a fixture for the library: maker, model, every DMX
/// mode with its channels, zoom or beam angle, weight and power where the
/// file has them. GDTF doesn't say how bright a light is, so that's left to
/// be typed in. Pure, so it's tested.
struct GDTFFile: Equatable {
    enum Problem: LocalizedError, Equatable {
        case noDescription, unreadable, noModes

        var errorDescription: String? {
            switch self {
            case .noDescription: "It isn't a GDTF file: there's no description in it."
            case .unreadable: "The description in it couldn't be read."
            case .noModes: "It has no DMX modes with channels."
            }
        }
    }

    var fixture: Fixture
    /// What to know about it, in words.
    var notes: [String]

    init(data: Data) throws {
        let archive = try ZipArchive(data)
        guard let entry = archive.entries.first(where: { $0.name.lowercased() == "description.xml" })
                ?? archive.entries.first(where: { $0.name.lowercased().hasSuffix("/description.xml") }) else { throw Problem.noDescription }
        try self.init(xml: archive.contents(of: entry))
    }

    init(xml: Data) throws {
        guard let root = XMLNode.parse(xml) else { throw Problem.unreadable }
        guard let type = root.name == "FixtureType" ? root : root.child("FixtureType") else { throw Problem.unreadable }
        let maker = type.text("Manufacturer") ?? "Unknown maker"
        let model = type.text("Name") ?? type.text("LongName") ?? type.text("ShortName") ?? "Unknown light"
        let geometries = type.child("Geometries")?.children ?? []
        var notes: [String] = []

        var modes: [FixtureMode] = []
        var names = Set<String>()
        for node in type.child("DMXModes")?.all("DMXMode") ?? [] {
            let layout = Layout(mode: node, geometries: geometries)
            guard !layout.channels.isEmpty else { continue }
            let given = node.text("Name") ?? "Mode \(modes.count + 1)"
            // The app finds a mode by its name, so two can't share one.
            let name = names.contains(given) ? (2...).lazy.map { "\(given) (\($0))" }.first { !names.contains($0) } ?? given : given
            names.insert(name)
            modes.append(FixtureMode(name: name, channelCount: layout.footprint, channels: layout.channels))
            if layout.blocks > 1 {
                notes.append("\(name) takes \(layout.blocks) separate start addresses. TitanDeck counts them as one block of \(layout.footprint) channels, one after the other.")
            }
            if layout.footprint > 512 { notes.append("\(name) has \(layout.footprint) channels, more than one universe, so it can't be patched here.") }
        }
        guard !modes.isEmpty else { throw Problem.noModes }

        let channels = modes.flatMap(\.channels)
        let moves = channels.contains { $0.attribute == .pan } && channels.contains { $0.attribute == .tilt }
        let mixes: Set<ChannelAttribute> = [.red, .green, .blue, .cyan, .magenta, .yellow]

        var fixture = Fixture(id: Self.id(maker: maker, model: model), manufacturer: maker, model: model,
                              category: moves ? "Moving Head" : nil, modes: modes,
                              photometry: [Fixture.defaultPhotometryKey: FixturePhotometry(dimmingCurve: .linear)])
        fixture.origin = Fixture.gdtfOrigin
        fixture.colour = FixtureColour(hasColourMixing: channels.contains { mixes.contains($0.attribute) })
        fixture.weightKg = Self.weight(type)
        let power = Self.power(type, geometries)
        for index in fixture.modes.indices { fixture.modes[index].powerW = power }
        if let zoom = Self.zoom(type) {
            fixture.beam = FixtureBeam(zoomRangeDeg: zoom)
        } else if let angle = Self.beamAngle(geometries) {
            fixture.beam = FixtureBeam(angleDeg: (angle * 10).rounded() / 10)
        }
        if power == nil { notes.append("The file doesn't say how much power it draws, so it counts as 0 W until you type it in.") }
        self.fixture = fixture
        self.notes = notes
    }

    /// The same light always gets the same id, so importing a newer file replaces the old one.
    static func id(maker: String, model: String) -> String {
        let words = "\(maker) \(model)".folding(options: .diacriticInsensitive, locale: Locale(identifier: "en_US_POSIX")).lowercased()
            .split { !($0.isLetter || $0.isNumber) }
        return (["gdtf"] + words.map(String.init)).joined(separator: "-")
    }

    // MARK: Specs

    private static func weight(_ type: XMLNode) -> Double? {
        type.child("PhysicalDescriptions")?.child("Properties")?.child("Weight")?.number("Value").flatMap { $0 > 0 ? $0 : nil }
    }

    /// What the whole light draws. Not the Beam's PowerConsumption, which is
    /// only the light source and is 1000 W when nobody filled it in.
    private static func power(_ type: XMLNode, _ geometries: [XMLNode]) -> Double? {
        func sum(_ figures: [Double?]) -> Double { figures.compactMap { $0 }.reduce(0, +) }
        let properties = type.child("PhysicalDescriptions")?.child("Properties")
        let stated = sum((properties?.all("PowerConsumption") ?? []).map { $0.number("Value") })
        if stated > 0 { return stated.rounded() }
        let consumers = geometries.flatMap(\.everything).filter { $0.name == "WiringObject" && $0.text("ComponentType") == "Consumer" }
        let loads = sum(consumers.map { $0.number("ElectricalPayLoad") })
        return loads > 0 ? loads.rounded() : nil
    }

    private static func beamAngle(_ geometries: [XMLNode]) -> Double? {
        let beams = geometries.flatMap(\.everything).filter { $0.name == "Beam" }
        return beams.compactMap { $0.number("BeamAngle") }.first { $0 > 0 }
    }

    /// The ends of the zoom, which the Zoom channel gives in degrees.
    private static func zoom(_ type: XMLNode) -> ZoomRange? {
        let functions = (type.child("DMXModes")?.everything ?? []).filter { $0.name == "ChannelFunction" && $0.text("Attribute") == "Zoom" }
        let ends = functions.flatMap { [$0.number("PhysicalFrom"), $0.number("PhysicalTo")] }
            .compactMap { $0 }.filter { $0 > 0 && $0 <= 180 }
        // 0 to 1 is what it says when nobody filled it in.
        guard let low = ends.min(), let high = ends.max(), high > low, high > 1 else { return nil }
        return ZoomRange(minDeg: (low * 10).rounded() / 10, maxDeg: (high * 10).rounded() / 10)
    }

    // MARK: Channels

    /// One mode's channels where they really land. Pixels are written once in
    /// a GDTF and then referred to, each time with the address that copy
    /// starts from, so the light's own tree is walked and each is written out.
    private struct Layout {
        var channels: [DmxChannel] = []
        var footprint = 0
        /// Separately addressed blocks (GDTF's breaks).
        var blocks = 0

        private struct Placed {
            var block: Int
            var offsets: [Int]
            var attribute: String
            var cell: Int?
            var group: String?
        }

        init(mode: XMLNode, geometries: [XMLNode]) {
            let raw = mode.child("DMXChannels")?.all("DMXChannel") ?? []
            let byGeometry = Dictionary(grouping: raw) { $0.text("Geometry") ?? "" }
            let top = geometries.first { $0.text("Name") == mode.text("Geometry") } ?? (geometries.count == 1 ? geometries[0] : nil)
            var placed: [Placed] = []
            var copies: [String: Int] = [:]
            var reached = Set<String>()

            func walk(_ node: XMLNode, through reference: XMLNode?, cell: Int?, group: String?, depth: Int) {
                guard depth < 32, placed.count < 20000 else { return }
                if node.name == "GeometryReference" {
                    guard let name = node.text("Geometry"), let target = geometries.first(where: { $0.text("Name") == name }) else { return }
                    copies[name, default: 0] += 1
                    walk(target, through: node, cell: copies[name], group: name, depth: depth + 1)
                    return
                }
                let name = node.text("Name") ?? ""
                reached.insert(name)
                for channel in byGeometry[name] ?? [] {
                    if let one = Self.place(channel, through: reference, cell: cell, group: group) { placed.append(one) }
                }
                for child in node.children where child.text("Name") != nil || child.name == "GeometryReference" {
                    walk(child, through: reference, cell: cell, group: group, depth: depth + 1)
                }
            }
            if let top { walk(top, through: nil, cell: nil, group: nil, depth: 0) }
            // Channels on a part that isn't in the tree are still channels.
            for channel in raw where !reached.contains(channel.text("Geometry") ?? "") {
                if let one = Self.place(channel, through: nil, cell: nil, group: nil) { placed.append(one) }
            }

            // Blocks go one after another, unless the file already carries on counting.
            var base: [Int: Int] = [:]
            let inBlocks = Dictionary(grouping: placed, by: \.block)
            for block in inBlocks.keys.sorted() {
                let offsets = inBlocks[block]!.flatMap(\.offsets)
                let low = offsets.min() ?? 1, high = offsets.max() ?? 1
                base[block] = low > footprint ? 0 : footprint
                footprint = max(footprint, high + base[block]!)
            }
            blocks = inBlocks.count

            let groups = Set(copies.filter { $0.value > 1 }.map(\.key))
            for one in placed {
                let attribute = GDTFAttribute(one.attribute)
                // A part used once isn't a pixel.
                let cell = one.group.map(groups.contains) == true ? one.cell : nil
                let label = cell.map { "Cell \($0) \(attribute.label)" } ?? attribute.label
                let group = groups.count > 1 && cell != nil ? one.group : nil
                let first = one.offsets[0] + base[one.block]! - 1
                let together = one.offsets.enumerated().allSatisfy { $0.element == one.offsets[0] + $0.offset }
                if together {
                    channels.append(DmxChannel(offset: first, resolution: 8 * one.offsets.count, attribute: attribute.role,
                                               label: label, cell: cell, cellGroup: group))
                } else {
                    // The fine part is somewhere else in the mode.
                    for (index, offset) in one.offsets.enumerated() {
                        let part = ["", " fine", " ultra", " uber"][min(index, 3)]
                        channels.append(DmxChannel(offset: offset + base[one.block]! - 1, resolution: 8, attribute: attribute.role,
                                                   label: label + part, cell: cell, cellGroup: group))
                    }
                }
            }
            channels.sort { $0.offset < $1.offset }
        }

        private static func place(_ channel: XMLNode, through reference: XMLNode?, cell: Int?, group: String?) -> Placed? {
            // "1,2" is coarse and fine. "None" or nothing is a virtual channel.
            var offsets = (channel.text("Offset") ?? "").split(separator: ",")
                .compactMap { Int($0.trimmingCharacters(in: .whitespaces)) }.filter { (1 ... 65536).contains($0) }
            guard !offsets.isEmpty else { return nil }
            let breaks = reference?.all("Break") ?? []
            let said = channel.text("DMXBreak") ?? "1"
            // "Overwrite" takes its break from the reference: the last one listed.
            let used = said == "Overwrite" ? breaks.last : breaks.first { ($0.text("DMXBreak") ?? "1") == said }
            let block = Int((said == "Overwrite" ? used?.text("DMXBreak") : said) ?? "1") ?? 1
            let start = used.flatMap { address($0.text("DMXOffset") ?? "1") } ?? 1
            offsets = offsets.map { $0 + start - 1 }
            let logical = channel.child("LogicalChannel")
            let attribute = logical?.text("Attribute") ?? logical?.child("ChannelFunction")?.text("Attribute") ?? ""
            return Placed(block: max(1, block), offsets: offsets, attribute: attribute, cell: cell, group: group)
        }

        /// "25", or "2.25" as universe and address.
        private static func address(_ text: String) -> Int? {
            let parts = text.split(separator: ".").compactMap { Int($0) }.filter { (1 ... 65536).contains($0) }
            switch parts.count {
            case 1: return parts[0]
            case 2: return (parts[0] - 1) * 512 + parts[1]
            default: return nil
            }
        }
    }
}

/// A GDTF attribute ("ColorAdd_R", "Gobo1WheelSpin") as the app knows it: what
/// it controls, and a name to read.
struct GDTFAttribute: Equatable {
    var role: ChannelAttribute
    var label: String

    private static let exact: [String: (ChannelAttribute, String)] = [
        "dimmer": (.intensity, "Dimmer"),
        "coloradd_r": (.red, "Red"), "coloradd_g": (.green, "Green"), "coloradd_b": (.blue, "Blue"),
        "coloradd_w": (.white, "White"), "coloradd_ww": (.white, "Warm white"), "coloradd_cw": (.white, "Cool white"),
        "coloradd_ry": (.amber, "Amber"), "coloradd_gy": (.lime, "Lime"), "coloradd_a": (.amber, "Amber"), "coloradd_l": (.lime, "Lime"),
        "coloradd_c": (.cyan, "Cyan"), "coloradd_m": (.magenta, "Magenta"), "coloradd_y": (.yellow, "Yellow"), "coloradd_uv": (.other, "UV"),
        "colorrgb_red": (.red, "Red"), "colorrgb_green": (.green, "Green"), "colorrgb_blue": (.blue, "Blue"),
        "colorrgb_white": (.white, "White"), "colorrgb_amber": (.amber, "Amber"), "colorrgb_cyan": (.cyan, "Cyan"),
        "colorrgb_magenta": (.magenta, "Magenta"), "colorrgb_yellow": (.yellow, "Yellow"),
        "colorsub_c": (.cyan, "Cyan"), "colorsub_m": (.magenta, "Magenta"), "colorsub_y": (.yellow, "Yellow"),
        "colortemperature": (.cct, "CCT"), "cto": (.cct, "CTO"), "ctb": (.cct, "CTB"), "ctc": (.cct, "CCT"), "whitepoint": (.cct, "White point"),
        "tint": (.tint, "Tint"), "greenmagenta": (.tint, "Green/magenta"), "plusgreen": (.tint, "Plus green"),
        "nofeature": (.other, "Not used"), "": (.other, "Unnamed"),
    ]

    /// Tried in order, after the ones above.
    private static let starts: [(String, ChannelAttribute)] = [
        ("dimmer", .intensity), ("gobo", .gobo), ("colormacro", .colourWheel), ("coloreffects", .other), ("coloradd", .other), ("colorsub", .other),
        ("colorrgb", .other), ("color", .colourWheel), ("cto", .cct), ("ctb", .cct), ("ctc", .cct), ("shutter", .shutter), ("strobe", .shutter),
        ("pan", .pan), ("tilt", .tilt), ("zoom", .zoom), ("focus", .focus), ("function", .control), ("control", .control),
        ("fixtureglobal", .control), ("lampcontrol", .control), ("fan", .control), ("reset", .control),
    ]

    init(_ name: String) {
        let key = name.lowercased()
        if let (role, label) = Self.exact[key] {
            self.role = role
            self.label = label
        } else {
            role = Self.starts.first { key.hasPrefix($0.0) }?.1 ?? .other
            label = Self.words(name)
        }
    }

    /// "Gobo1WheelSpin" becomes "Gobo 1 wheel spin".
    static func words(_ name: String) -> String {
        var out = ""
        var last: Character = " "
        for letter in name {
            if letter == "_" || letter == " " {
                if last != " " { out.append(" ") }
                last = " "
                continue
            }
            let starts = (letter.isUppercase && !last.isUppercase) || (letter.isNumber != last.isNumber)
            if starts, last != " " { out.append(" ") }
            out.append(letter)
            last = letter
        }
        let words = out.split(separator: " ").map { $0.allSatisfy { $0.isUppercase || $0.isNumber } ? String($0) : $0.lowercased() }
        let text = words.joined(separator: " ")
        return text.prefix(1).uppercased() + text.dropFirst()
    }
}

/// An XML file as a tree of elements, which is all a GDTF needs.
final class XMLNode {
    let name: String
    let attributes: [String: String]
    fileprivate(set) var children: [XMLNode] = []

    init(name: String, attributes: [String: String]) {
        self.name = name
        self.attributes = attributes
    }

    func child(_ name: String) -> XMLNode? { children.first { $0.name == name } }
    func all(_ name: String) -> [XMLNode] { children.filter { $0.name == name } }

    /// An attribute, nil when it's missing or blank.
    func text(_ name: String) -> String? {
        guard let text = attributes[name]?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty else { return nil }
        return text
    }

    func number(_ name: String) -> Double? { text(name).flatMap(Double.init).flatMap { $0.isFinite ? $0 : nil } }

    /// This and everything inside it.
    var everything: [XMLNode] { [self] + children.flatMap(\.everything) }

    /// The top element, or nil if it isn't XML.
    static func parse(_ data: Data) -> XMLNode? {
        let builder = Builder()
        let parser = XMLParser(data: data)
        parser.delegate = builder
        return parser.parse() ? builder.top : nil
    }

    private final class Builder: NSObject, XMLParserDelegate {
        var top: XMLNode?
        private var open: [XMLNode] = []

        func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?, qualifiedName: String?,
                    attributes: [String: String] = [:]) {
            let node = XMLNode(name: name, attributes: attributes)
            if let parent = open.last { parent.children.append(node) } else { top = node }
            open.append(node)
            if open.count > 256 { parser.abortParsing() }
        }

        func parser(_ parser: XMLParser, didEndElement name: String, namespaceURI: String?, qualifiedName: String?) {
            open.removeLast()
        }
    }
}
