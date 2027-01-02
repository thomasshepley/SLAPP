// Companion/Views/FixtureLibraryView.swift
import SwiftUI
import UIKit

/// Every fixture, by manufacturer: a list of makers (A-Z, with a letter
/// index down the side) that each expand to their fixtures. Searching or
/// filtering opens every matching maker.
struct FixtureLibraryView: View {
    let library: FixtureLibrary
    @State private var search = ""
    @State private var category: String?
    @State private var manufacturer: String?
    @State private var expanded: Set<String> = []
    @State private var importing = false

    private var results: [Fixture] {
        library.search(search, category: category, manufacturer: manufacturer)
    }

    /// Searching or filtering: show the fixtures, not a list of closed makers.
    private var isNarrowed: Bool { !search.isEmpty || category != nil || manufacturer != nil }

    private var byManufacturer: [String: [Fixture]] { Dictionary(grouping: results, by: \.manufacturer) }

    var body: some View {
        let groups = byManufacturer
        let sections = LetterIndex.sections(Array(groups.keys))
        ScrollViewReader { proxy in
            List {
                if category != nil || manufacturer != nil {
                    Section {
                        filterChips
                    }
                }
                ForEach(sections, id: \.letter) { section in
                    Section {
                        ForEach(section.names, id: \.self) { maker in
                            DisclosureGroup(isExpanded: expansion(for: maker)) {
                                ForEach(groups[maker] ?? []) { fixture in
                                    NavigationLink(value: fixture) {
                                        FixtureRow(fixture: fixture, showsManufacturer: false)
                                    }
                                }
                            } label: {
                                ManufacturerRow(name: maker, count: groups[maker]?.count ?? 0)
                            }
                            .id(maker == section.names.first ? Self.anchor(section.letter) : maker)
                        }
                    } header: {
                        Text(section.letter)
                    } footer: {
                        if section.letter == sections.last?.letter {
                            Text("\(results.count) of \(library.fixtures.count) fixtures from \(groups.count) manufacturers")
                        }
                    }
                }
            }
            .listStyle(.insetGrouped)
            .overlay(alignment: .trailing) {
                if !isNarrowed && sections.count > 3 {
                    LetterIndexStrip(available: sections.map(\.letter)) { letter in
                        proxy.scrollTo(Self.anchor(letter), anchor: .top)
                    }
                    .padding(.trailing, 2)
                }
            }
            .overlay {
                if results.isEmpty {
                    ContentUnavailableView.search(text: search)
                }
            }
        }
        .searchable(text: $search, prompt: "Model, manufacturer or type")
        .navigationTitle("Fixtures")
        .navigationDestination(for: Fixture.self) { fixture in
            // Looked up again, as one of your own may have been edited.
            FixtureDetailView(fixture: library.fixture(id: fixture.id) ?? fixture, library: library)
        }
        .gdtfImporter(isPresented: $importing)
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button("Add from GDTF", systemImage: "plus") { importing = true }
            }
            ToolbarItem(placement: .primaryAction) {
                Menu {
                    Picker("Type", selection: $category) {
                        Text("All types").tag(String?.none)
                        ForEach(library.categories, id: \.self) { Text($0).tag(Optional($0)) }
                    }
                    Picker("Manufacturer", selection: $manufacturer) {
                        Text("All manufacturers").tag(String?.none)
                        ForEach(library.manufacturers, id: \.self) { Text($0).tag(Optional($0)) }
                    }
                    if !expanded.isEmpty {
                        Divider()
                        Button("Collapse All", systemImage: "rectangle.compress.vertical") {
                            withAnimation { expanded.removeAll() }
                        }
                    }
                } label: {
                    Label("Filter", systemImage: category == nil && manufacturer == nil
                          ? "line.3.horizontal.decrease.circle" : "line.3.horizontal.decrease.circle.fill")
                }
            }
        }
    }

    private static func anchor(_ letter: String) -> String { "letter-\(letter)" }

    /// Open while searching or filtering; otherwise whatever you tapped open.
    private func expansion(for maker: String) -> Binding<Bool> {
        Binding {
            isNarrowed || expanded.contains(maker)
        } set: { open in
            if open { expanded.insert(maker) } else { expanded.remove(maker) }
        }
    }

    private var filterChips: some View {
        HStack {
            if let category {
                chip(category) { self.category = nil }
            }
            if let manufacturer {
                chip(manufacturer) { self.manufacturer = nil }
            }
            Spacer()
        }
    }

    private func chip(_ text: String, clear: @escaping () -> Void) -> some View {
        Button(action: { withAnimation { clear() } }) {
            Label(text, systemImage: "xmark.circle.fill")
                .labelStyle(.titleAndIcon)
                .font(.callout.weight(.medium))
        }
        .buttonStyle(.bordered)
        .buttonBorderShape(.capsule)
    }
}

/// One fixture: headline specs, DMX modes as a channel chart, and a live
/// photometry readout.
struct FixtureDetailView: View {
    let fixture: Fixture
    let library: FixtureLibrary
    @AppStorage(CompanionSettings.unitsKey) private var unitSystem: UnitSystem = .metric
    @State private var modeName: String = ""
    @State private var showingAllModes = false
    @State private var selectedCell: PixelLayout.Cell.ID?
    @State private var layoutOption = 0
    @State private var distance: Double = 3
    @State private var comparing = false
    @State private var editing = false
    @State private var confirmDelete = false
    @Environment(\.dismiss) private var dismiss

    private var units: CompanionUnits { CompanionUnits(system: unitSystem) }
    private var mode: FixtureMode? { fixture.modes.first { $0.name == modeName } ?? fixture.modes.first }
    private var photometry: FixturePhotometry? { fixture.photometry(for: mode?.name) }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                header
                specGrid
                modeCard
                if let lux = photometry?.luxAt1m {
                    PhotometryCard(luxAt1m: lux, beamAngle: fixture.beamAngle, distance: $distance, units: units)
                }
                toolLinks
            }
            .padding()
            .frame(maxWidth: 900, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
        .background(Color(.systemGroupedBackground))
        .navigationTitle(fixture.model)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button("Compare", systemImage: "rectangle.split.2x1") { comparing = true }
            }
            if fixture.origin != nil {
                ToolbarItem(placement: .primaryAction) {
                    Menu("Your Fixture", systemImage: "ellipsis.circle") {
                        Button("Edit Details", systemImage: "pencil") { editing = true }
                        Button("Delete...", systemImage: "trash", role: .destructive) { confirmDelete = true }
                    }
                }
            }
        }
        .sheet(isPresented: $editing) { OwnFixtureEditor(fixture: fixture) }
        .confirmationDialog("Delete \(fixture.name)?", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("Delete", role: .destructive) {
                OwnFixtures.shared.remove(id: fixture.id)
                dismiss()
            }
        } message: {
            Text("Shows that use it keep its name, mode and channel count.")
        }
        .sheet(isPresented: $comparing) {
            NavigationStack {
                FixtureCompareView(library: library, left: fixture)
            }
        }
        .onAppear { if modeName.isEmpty { modeName = fixture.modes.first?.name ?? "" } }
        .onChange(of: modeName) { _, _ in
            selectedCell = nil
            layoutOption = 0
        }
    }

    private var header: some View {
        HStack(alignment: .center, spacing: 16) {
            ToolIcon(symbol: fixture.symbol, tint: .yellow, size: 64)
            VStack(alignment: .leading, spacing: 4) {
                Text(fixture.manufacturer)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.secondary)
                Text(fixture.model)
                    .font(.largeTitle.weight(.bold))
                    .lineLimit(2)
                    .minimumScaleFactor(0.7)
                if let category = fixture.category {
                    Text(category)
                        .font(.caption.weight(.semibold))
                        .padding(.horizontal, 10)
                        .padding(.vertical, 4)
                        .background(.yellow.opacity(0.2), in: .capsule)
                }
                if fixture.origin != nil {
                    Label(fixture.origin == Fixture.gdtfOrigin ? "Added from a GDTF file" : "Added with a show", systemImage: "square.and.arrow.down")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
    }

    private var specGrid: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 150), spacing: 12)], spacing: 12) {
            if let lux = photometry?.luxAt1m {
                StatTile(title: "Output at 1 m", value: units.illuminance.text(lux), symbol: "sun.max.fill", tint: .yellow)
            }
            if let angle = fixture.beamAngle {
                let zoom = fixture.beam?.zoomRangeDeg.map { " (\(Int($0.minDeg))-\(Int($0.maxDeg))°)" } ?? ""
                StatTile(title: "Beam angle", value: "\(angle.formatted())°\(zoom)", symbol: "light.beacon.max", tint: .orange)
            }
            if let watts = mode?.powerW ?? fixture.powerW {
                StatTile(title: "Power", value: "\(Int(watts)) W", symbol: "bolt.fill", tint: .red)
            }
            if let kg = fixture.weightKg {
                StatTile(title: "Weight", value: units.mass.text(kg), symbol: "scalemass.fill", tint: .gray)
            }
            if let range = fixture.colour?.cctRange {
                StatTile(title: "CCT", value: "\(Int(range.minK))-\(Int(range.maxK)) K", symbol: "thermometer.medium", tint: .blue)
            } else if let native = fixture.colour?.nativeCct {
                StatTile(title: "CCT", value: "\(Int(native)) K", symbol: "thermometer.medium", tint: .blue)
            }
            if let cri = fixture.colour?.cri {
                let tlci = fixture.colour?.tlci.map { " · TLCI \(Int($0))" } ?? ""
                StatTile(title: "Colour quality", value: "CRI \(Int(cri))\(tlci)", symbol: "eye.fill", tint: .pink)
            }
            if let curve = photometry?.dimmingCurve {
                StatTile(title: "Dimming", value: curve.type.title, symbol: "slider.horizontal.below.sun.max", tint: .indigo)
            }
        }
    }

    private var modeCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(fixture.modes.count == 1 ? "DMX mode" : "DMX modes (\(fixture.modes.count))")
                    .font(.title3.weight(.semibold))
                Spacer()
                Picker("Mode", selection: $modeName) {
                    ForEach(fixture.modes) { mode in
                        Text("\(mode.title) (\(mode.channelCount) ch)").tag(mode.name)
                    }
                }
                .pickerStyle(.menu)
            }
            if let mode {
                ModeHeader(mode: mode)
                let layout = library.pixelLayouts[fixture.id]
                let cells = layout?.cells(for: mode, option: layoutOption) ?? []
                if let layout, !cells.isEmpty {
                    PixelMapView(layout: layout, cells: cells, options: layout.options(for: mode),
                                 option: $layoutOption, selected: $selectedCell)
                        .padding(.vertical, 4)
                }
                DmxChart(mode: mode, highlight: cells.first { $0.id == selectedCell })
            }
            if fixture.modes.count > 1 {
                DisclosureGroup("Every mode", isExpanded: $showingAllModes) {
                    VStack(spacing: 0) {
                        ForEach(fixture.modes) { item in
                            Button {
                                withAnimation(.snappy) { modeName = item.name }
                            } label: {
                                ModeListRow(mode: item, isSelected: item.name == mode?.name)
                            }
                            .buttonStyle(.plain)
                            if item.id != fixture.modes.last?.id { Divider() }
                        }
                    }
                    .padding(.top, 6)
                }
                .font(.callout.weight(.semibold))
            }
        }
        .padding()
        .background(.background, in: .rect(cornerRadius: 20))
    }

    private var toolLinks: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Open in")
                .font(.title3.weight(.semibold))
            HStack(spacing: 12) {
                NavigationLink {
                    BeamToolView(library: library, initialFixtureID: fixture.id)
                } label: {
                    Label("Beam & Photometry", systemImage: CompanionSection.beam.symbol)
                }
                NavigationLink {
                    StopsToolView(library: library, initialFixtureID: fixture.id)
                } label: {
                    Label("Stops", systemImage: CompanionSection.stops.symbol)
                }
                NavigationLink {
                    PowerToolView(library: library, initialFixtureID: fixture.id)
                } label: {
                    Label("Power", systemImage: CompanionSection.power.symbol)
                }
            }
            .buttonStyle(.bordered)
        }
    }
}

/// The chosen mode's number and brief, big enough to read off at a glance.
private struct ModeHeader: View {
    let mode: FixtureMode

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            if let number = mode.number {
                ModeNumberBadge(number: number, size: 52)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(mode.shortName)
                    .font(.headline)
                    .fixedSize(horizontal: false, vertical: true)
                if let detail = mode.detail {
                    Text(detail)
                        .font(.callout)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Text(footprint)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private var footprint: String {
        var parts = ["\(mode.channelCount) channels"]
        if let cells = mode.repeatCells, let size = mode.cellSize, cells > 1 {
            parts.append("\(cells) cells of \(size)")
        }
        return parts.joined(separator: " · ")
    }
}

private struct ModeNumberBadge: View {
    let number: String
    var size: CGFloat = 36

    var body: some View {
        Text(number)
            .font(.system(size: size * 0.42, weight: .bold, design: .rounded).monospacedDigit())
            .minimumScaleFactor(0.5)
            .lineLimit(1)
            .foregroundStyle(.black)
            .frame(width: size, height: size)
            .background(Color.yellow.gradient, in: .rect(cornerRadius: size * 0.26))
            .accessibilityLabel("Mode \(number)")
    }
}

/// One line of the full mode list: number, name and brief, footprint.
private struct ModeListRow: View {
    let mode: FixtureMode
    let isSelected: Bool

    var body: some View {
        HStack(spacing: 12) {
            if let number = mode.number {
                ModeNumberBadge(number: number)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(mode.shortName)
                    .font(.callout.weight(isSelected ? .semibold : .regular))
                if let detail = mode.detail {
                    Text(detail)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Text("\(mode.channelCount) ch")
                .font(.callout.monospacedDigit())
                .foregroundStyle(.secondary)
            Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                .foregroundStyle(isSelected ? Color.accentColor : Color.secondary.opacity(0.4))
        }
        .padding(.vertical, 8)
        .contentShape(.rect)
    }
}

/// A mode's channels as tiles, colour-coded by what they control. 16-bit
/// channels span two slots.
struct DmxChart: View {
    let mode: FixtureMode
    /// A pixel cell to pick out: its channels stay bright, the rest fade.
    var highlight: PixelLayout.Cell? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 104), spacing: 8)], spacing: 8) {
                ForEach(slots, id: \.number) { slot in
                    VStack(alignment: .leading, spacing: 3) {
                        Text("\(slot.number)")
                            .font(.caption2.weight(.bold).monospacedDigit())
                            .foregroundStyle(slot.colour)
                        Text(slot.label)
                            .font(.caption.weight(.medium))
                            .lineLimit(2, reservesSpace: true)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(8)
                    .background(slot.colour.opacity(slot.isFine ? 0.08 : 0.16), in: .rect(cornerRadius: 10))
                    .overlay {
                        RoundedRectangle(cornerRadius: 10)
                            .strokeBorder(slot.isPicked ? Color.primary : slot.colour.opacity(0.35),
                                          lineWidth: slot.isPicked ? 2 : 1)
                    }
                    .opacity(highlight == nil || slot.isPicked ? 1 : 0.3)
                }
            }
            HStack(spacing: 14) {
                ForEach(families, id: \.rawValue) { family in
                    Label(family.rawValue.capitalized, systemImage: "circle.fill")
                        .foregroundStyle(family.colour)
                }
            }
            .font(.caption2)
            .labelStyle(.titleAndIcon)
        }
    }

    private struct Slot {
        let number: Int
        let label: String
        let colour: Color
        let isFine: Bool
        var isPicked = false
    }

    private var slots: [Slot] {
        var result: [Slot] = []
        for channel in mode.allChannels.sorted(by: { $0.offset < $1.offset }) {
            let picked = highlight.map { channel.cell == $0.number && (channel.cellGroup ?? "") == $0.group } ?? false
            for part in 0 ..< channel.slotCount {
                let label = part == 0 ? channel.label : "\(channel.label) \(part == 1 ? "fine" : "ultra")"
                result.append(Slot(number: channel.offset + part + 1, label: label,
                                   colour: channel.attribute.family.colour, isFine: part > 0, isPicked: picked))
            }
        }
        // Slots the mode reserves but doesn't describe.
        let used = Set(result.map(\.number))
        for number in 1 ... max(1, mode.channelCount) where !used.contains(number) {
            result.append(Slot(number: number, label: "-", colour: .gray, isFine: true))
        }
        return result.sorted { $0.number < $1.number }
    }

    private var families: [ChannelAttribute.Family] {
        var seen: [ChannelAttribute.Family] = []
        for channel in mode.channels where !seen.contains(channel.attribute.family) {
            seen.append(channel.attribute.family)
        }
        return seen
    }
}

/// A manufacturer heading in the library: name and how many fixtures.
private struct ManufacturerRow: View {
    let name: String
    let count: Int

    var body: some View {
        HStack(spacing: 12) {
            Text(String(name.prefix(1)).uppercased())
                .font(.headline)
                .foregroundStyle(.white)
                .frame(width: 34, height: 34)
                .background(Color.yellow.gradient.opacity(0.85), in: .rect(cornerRadius: 9))
            Text(name)
                .font(.body.weight(.semibold))
            Spacer()
            Text("\(count)")
                .font(.callout.monospacedDigit())
                .foregroundStyle(.secondary)
        }
        .padding(.trailing, 14)   // clear of the letter index
    }
}

/// The A-Z strip down the right: tap or drag to jump. Letters with nothing
/// are dimmed and snap to the nearest that has.
private struct LetterIndexStrip: View {
    let available: [String]
    let jump: (String) -> Void
    @State private var current: String?

    var body: some View {
        GeometryReader { geometry in
            VStack(spacing: 0) {
                ForEach(LetterIndex.alphabet, id: \.self) { letter in
                    Text(letter)
                        .font(.system(size: 11, weight: .bold, design: .rounded))
                        .foregroundStyle(available.contains(letter) ? Color.accentColor : Color.secondary.opacity(0.4))
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            .contentShape(.rect)
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { value in
                        let fraction = value.location.y / max(geometry.size.height, 1)
                        guard let letter = LetterIndex.letter(atFraction: fraction, available: available),
                              letter != current else { return }
                        current = letter
                        jump(letter)
                        UISelectionFeedbackGenerator().selectionChanged()
                    }
                    .onEnded { _ in
                        withAnimation(.easeOut(duration: 0.3).delay(0.3)) { current = nil }
                    }
            )
        }
        .frame(width: 20)
        .frame(maxHeight: 520)
        .padding(.vertical, 8)
        .background(.ultraThinMaterial.opacity(current == nil ? 0 : 1), in: .capsule)
        .overlay(alignment: .leading) {
            if let current {
                Text(current)
                    .font(.system(size: 44, weight: .bold, design: .rounded))
                    .frame(width: 76, height: 76)
                    .glassEffect(.regular, in: .rect(cornerRadius: 18))
                    .offset(x: -96)
                    .transition(.scale.combined(with: .opacity))
            }
        }
        .accessibilityElement()
        .accessibilityLabel("Letter index")
        .accessibilityAdjustableAction { direction in
            let letters = available
            let index = current.flatMap { letters.firstIndex(of: $0) } ?? 0
            let next = direction == .increment ? min(letters.count - 1, index + 1) : max(0, index - 1)
            current = letters[next]
            jump(letters[next])
        }
    }
}
