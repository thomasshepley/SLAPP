import Foundation

/// Turns what the web remote sends into what the Console tab shows. Pure, so
/// it's tested.
enum MA2Readings {
    /// Page 0 means "the page the console's on": the web remote doesn't say
    /// which number that is. Send it back as it is to press what's shown.
    static let currentPage = 0

    // MARK: Executors

    static func executors(_ slots: [Int: MA2Slot]) -> ConsoleExecutors {
        ConsoleExecutors(page: currentPage, items: slots.values.filter { !$0.isEmpty }.sorted { $0.number < $1.number }.map(item))
    }

    static func item(_ slot: MA2Slot) -> ConsoleExecutors.Item {
        ConsoleExecutors.Item(
            n: slot.number, name: slot.name, class: className(slot.kind), object: Int(slot.object),
            key: slot.button == "Empty" ? nil : slot.button, more: slot.more, fader: slot.fader, colour: slot.colour,
            width: slot.width, on: slot.on, level: slot.level.map { ($0 * 1000).rounded() / 10 })
    }

    /// The console only gives two letters: "LT" is an LTP sequence with
    /// tracking, " N" a negative group master, "Sp" a speed master. Worked out
    /// from recordings, so nil where it isn't clear.
    static func className(_ kind: String) -> String? {
        let letters = Array(kind)
        guard letters.count == 2 else { return nil }
        if ["Sp", "Ra", "Gr", "Pl"].contains(kind) { return "Master" }
        if letters[0] == " ", ["N", "P", "A"].contains(letters[1]) { return "Group" }
        if letters[0] != " ", letters[1] == "T" || letters[1] == " " { return "Sequence" }
        return nil
    }

    // MARK: Pools

    /// Numbers to tap, as the console doesn't share its pools.
    static func pool(_ kind: String) -> ConsolePool {
        ConsolePool(kind: kind, name: kind, items: (1...100).map { ConsolePool.Item(n: $0, name: "") }, numbersOnly: true)
    }

    /// Finishes the command that's waiting, or uses the thing tapped.
    static func tap(_ pool: String, _ number: Int, waiting: String) -> String {
        let object = pool.hasPrefix("Preset ") ? "\(pool).\(number)" : "\(pool) \(number)"
        if !waiting.isEmpty { return "\(waiting) \(object)" }
        if pool.hasPrefix("Preset ") { return "At \(object)" }
        return pool == "Sequence" ? "Select \(object)" : object
    }

    // MARK: Cues

    /// Only the previous, current and next cue: the web remote has no cue list.
    static func cues(_ slot: MA2Slot?) -> ConsoleCues {
        guard let slot else { return ConsoleCues() }
        let now = slot.cues.count > 1 ? 1 : 0
        let items = slot.cues.enumerated().compactMap { index, text in
            cue(text, index: index + 1, now: slot.on && index == now)
        }
        return ConsoleCues(sequence: Int(slot.object), name: slot.name, on: slot.on, items: items)
    }

    /// "    1.5 Static": the number, then the name.
    static func cue(_ text: String, index: Int, now: Bool) -> ConsoleCues.Cue? {
        let parts = text.split(separator: " ", maxSplits: 1, omittingEmptySubsequences: true)
        guard let first = parts.first else { return nil }
        guard let number = Double(first) else {
            return ConsoleCues.Cue(n: nil, name: text.trimmingCharacters(in: .whitespaces), index: index, now: now)
        }
        let name = parts.count > 1 ? parts[1].trimmingCharacters(in: .whitespaces) : ""
        return ConsoleCues.Cue(n: number, name: name, index: index, now: now)
    }

    // MARK: Masters

    /// The grand and speed masters, if they're on an executor. There's no other way to read them.
    static func masters(_ slots: [Int: MA2Slot]) -> ConsoleMasters {
        func master(_ object: String) -> ConsoleMasters.Master? {
            guard let slot = slots.values.first(where: { $0.object == object && className($0.kind) == "Master" }) else { return nil }
            return ConsoleMasters.Master(level: slot.level.map { ($0 * 1000).rounded() / 10 }, text: slot.levelText)
        }
        return ConsoleMasters(grand: master("2.1"), speed1: master("3.1"))
    }

    // MARK: Encoders

    /// The console has four encoders.
    static let perPage = 4

    /// A bank is a preset type. Its pages are its features, four attributes at a time.
    static func pages(_ type: MA2PresetType) -> [[MA2PresetType.Attribute]] {
        type.features.flatMap { feature in
            stride(from: 0, to: feature.attributes.count, by: perPage).map {
                Array(feature.attributes[$0..<min($0 + perPage, feature.attributes.count)])
            }
        }
    }

    static func encoders(_ types: [MA2PresetType]) -> ConsoleEncoders {
        let shown = types.indices.filter { !pages(types[$0]).isEmpty }
        guard !shown.isEmpty else {
            return ConsoleEncoders(why: "Nothing on the encoders. Select some fixtures.")
        }
        let banks = shown.map {
            ConsoleEncoders.Bank(n: $0 + 1, name: types[$0].name ?? "Bank \($0 + 1)", pages: pages(types[$0]).count)
        }
        let bank = shown.first { types[$0].selected } ?? shown[0]
        let all = pages(types[bank])
        let page = all.firstIndex { $0.contains(where: \.selected) }
            ?? all.firstIndex { $0.contains { $0.readout != nil } } ?? 0
        let slots = all[page].enumerated().map { index, attribute in
            ConsoleEncoders.Slot(n: index + 1, attribute: attribute.library ?? attribute.name, label: attribute.name,
                                 // Grey is just its usual writing.
                                 colour: attribute.colour == "C0C0C0" ? nil : attribute.colour, readout: attribute.readout,
                                 there: attribute.readout == nil ? nil : true)
        }
        return ConsoleEncoders(banks: banks, bank: bank + 1, page: page + 1, slots: slots)
    }

    /// Going to a page of a bank is calling its first attribute.
    static func bankCommand(_ types: [MA2PresetType], bank: Int, page: Int) -> String? {
        guard types.indices.contains(bank - 1) else { return nil }
        let all = pages(types[bank - 1])
        guard all.indices.contains(page - 1), let first = all[page - 1].first else { return nil }
        return "Attribute \"\(first.library ?? first.name)\""
    }
}
