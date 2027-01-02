// MA/Starter/StarterFixturesPage.swift
import SwiftUI

/// The lights: a row for each kind, with how many, their IDs and addresses.
struct StarterFixturesPage: View {
    @Binding var recipe: ShowRecipe
    let plan: RigPlan
    @State private var choosing = false

    var body: some View {
        Form {
            if recipe.rows.isEmpty {
                Section {
                    ContentUnavailableView {
                        Label("No fixtures yet", systemImage: "lightbulb.2")
                    } description: {
                        Text(plan.isOnlyUniverses
                             ? "Add a row for each kind of light. They're numbered and addressed for you, and you can change any of it. With none, Build sets up the universes on their own."
                             : "Add a row for each kind of light. They're numbered and addressed for you, and you can change any of it.")
                    } actions: {
                        Button("Add Fixtures", systemImage: "plus") { choosing = true }
                            .buttonStyle(.glassProminent)
                    }
                }
            } else {
                Section {
                    ForEach(Array(recipe.rows.enumerated()), id: \.element.id) { index, row in
                        NavigationLink {
                            RigRowEditor(recipe: $recipe, id: row.id)
                        } label: {
                            RigRowLabel(row: row, span: span(index), colour: RigColour.row(index),
                                        isWrong: plan.problems.contains { $0.row == row.id })
                        }
                    }
                    .onDelete { recipe.rows.remove(atOffsets: $0) }
                    .onMove { recipe.rows.move(fromOffsets: $0, toOffset: $1) }
                    Button("Add Fixtures", systemImage: "plus") { choosing = true }
                } footer: {
                    Text("Rows are addressed from the top down. Hold and drag one to move it.")
                }
                Section("From above") {
                    StagePlot(plan: plan)
                }
                if !plan.issues.isEmpty {
                    Section("Worth a look") {
                        ForEach(plan.issues) { IssueRow(issue: $0) }
                    }
                }
            }
        }
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button("Add Fixtures", systemImage: "plus") { choosing = true }
            }
        }
        .sheet(isPresented: $choosing) {
            RigFixtureChooser { fixture in
                add(fixture)
            }
        }
    }

    private func span(_ index: Int) -> String {
        index < plan.rows.count ? plan.rows[index].span : ""
    }

    private func add(_ fixture: Fixture?) {
        // On the last row's universe: they fill up and run on by themselves.
        let universe = recipe.rows.last?.universe ?? recipe.bands.map(\.first).min() ?? recipe.universes.first?.number ?? 1
        var row = fixture.map { FixtureCatalogue.row($0, count: 8, firstID: recipe.nextID, universe: universe) }
            ?? RigRow(model: "My fixture", mode: "", channels: 16)
        row.firstID = recipe.nextID
        row.universe = universe
        if fixture == nil { row.count = 8 }
        recipe.add(row)
    }
}

private struct RigRowLabel: View {
    let row: RigRow
    let span: String
    let colour: Color
    let isWrong: Bool

    var body: some View {
        HStack(spacing: 12) {
            ToolIcon(symbol: row.fixtureID.flatMap { CompanionLibrary.shared.fixture(id: $0)?.symbol } ?? "lightbulb.fill", tint: colour, size: 34)
            VStack(alignment: .leading, spacing: 2) {
                HStack(alignment: .firstTextBaseline) {
                    Text("\(row.count) \(row.title)").font(.body.weight(.medium))
                    Spacer(minLength: 8)
                    if isWrong { Image(systemName: "xmark.octagon.fill").foregroundStyle(.red).accessibilityLabel("Has a problem") }
                    Text(row.idRange).monospacedDigit().foregroundStyle(.secondary)
                }
                Text("\(row.typeName) · \(row.channels) ch")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                Text(span)
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
        }
    }
}

// MARK: One row

private struct RigRowEditor: View {
    @Binding var recipe: ShowRecipe
    let id: UUID
    @State private var choosing = false
    @Environment(\.dismiss) private var dismiss

    private var row: Binding<RigRow> {
        Binding(get: { recipe.rows.first { $0.id == id } ?? RigRow() }, set: { new in
            guard let index = recipe.rows.firstIndex(where: { $0.id == id }) else { return }
            recipe.rows[index] = new
            recipe.ensureUniverse(new.universe)
        })
    }

    private var fixture: Fixture? { row.wrappedValue.fixtureID.flatMap { CompanionLibrary.shared.fixture(id: $0) } }

    var body: some View {
        let plan = RigPlan(recipe)
        let index = recipe.rows.firstIndex { $0.id == id }
        Form {
            typeSection
            Section {
                WholeField(title: "How many", value: row.count, range: 1 ... 999, steps: true)
                LabeledContent("Called") {
                    TextField("Spots", text: row.label).multilineTextAlignment(.trailing)
                }
                WholeField(title: "First fixture ID", value: row.firstID, range: 1 ... 99999)
            } footer: {
                Text("Fixture IDs \(row.wrappedValue.idRange). Groups, effects and sequences are made for each name, so give two rows the same name to treat them as one.")
            }
            Section {
                if !recipe.bands.isEmpty {
                    Picker("Goes out on", selection: Binding(
                        get: { recipe.band(of: row.wrappedValue.universe)?.id },
                        set: { new in
                            guard let band = recipe.bands.first(where: { $0.id == new }) else { return }
                            var changed = row.wrappedValue
                            changed.universe = band.first
                            changed.address = nil
                            row.wrappedValue = changed
                        })) {
                        ForEach(recipe.bands) { band in
                            Text("\(band.title) (\(band.span))").tag(Optional(band.id))
                        }
                        if recipe.band(of: row.wrappedValue.universe) == nil {
                            Text("Universe \(row.wrappedValue.universe)").tag(UUID?.none)
                        }
                    }
                }
                WholeField(title: "Universe", value: row.universe, range: 1 ... RigPlan.universeCount, steps: true)
                Toggle("Find the next free address", isOn: Binding(
                    get: { row.wrappedValue.address == nil },
                    set: { row.wrappedValue.address = $0 ? nil : (index.flatMap { plan.rows[$0].units.first?.address } ?? 1) }))
                if row.wrappedValue.address != nil {
                    WholeField(title: "First address", value: Binding(get: { row.wrappedValue.address ?? 1 }, set: { row.wrappedValue.address = $0 }),
                               range: 1 ... 512, steps: true)
                }
                if let index { LabeledContent("Addresses", value: plan.rows[index].span).monospacedDigit() }
                ForEach(plan.problems.filter { $0.row == id }) { IssueRow(issue: $0) }
            } header: {
                Text("DMX")
            } footer: {
                if let band = recipe.band(of: row.wrappedValue.universe) {
                    Text("A light is never split over two universes. When one's full, the rest go on the next one in \(band.title), and never outside it.")
                } else {
                    Text("A light is never split over two universes. When one's full, the rest go on the next that reaches the lights the same way, wired or wireless.")
                }
            }
            Section {
                NumberField(title: "Width of the line", value: row.width, unit: "m", places: 1)
                NumberField(title: "Upstage", value: row.upstage, unit: "m", places: 1, allowsNegative: true)
                NumberField(title: "Height", value: row.height, unit: "m", places: 1)
            } header: {
                Text("Where they hang")
            } footer: {
                Text("Number 1 is on the left as you look at the stage. Used for the 3D view, and for the layout.")
            }
            Section {
                LabeledContent("GDTF file") {
                    TextField("Find it for me", text: row.file)
                        .multilineTextAlignment(.trailing)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                }
            } header: {
                Text("On the console")
            } footer: {
                Text(FixtureCatalogue.isDimmer(row.wrappedValue)
                     ? "Patched as the console's own Dimmer."
                     : "The console looks for this type in your show, then in the GDTFs you've imported, then in its grandMA3 and grandMA2 libraries, and matches the mode by its name and channels. If it picks the wrong one, type the file's name as the console's library shows it.")
            }
            Section {
                Button("Remove These Fixtures", systemImage: "trash", role: .destructive) {
                    dismiss()
                    recipe.rows.removeAll { $0.id == id }
                }
            }
        }
        .keyboardDone()
        .navigationTitle(row.wrappedValue.title)
        .navigationBarTitleDisplayMode(.inline)
        .sheet(isPresented: $choosing) {
            RigFixtureChooser { change(to: $0) }
        }
    }

    @ViewBuilder
    private var typeSection: some View {
        Section("Fixture") {
            if let fixture {
                FixtureRow(fixture: fixture)
                Picker("Mode", selection: Binding(get: { row.wrappedValue.mode }, set: { setMode($0, of: fixture) })) {
                    ForEach(fixture.modes, id: \.name) { mode in
                        Text("\(mode.title) (\(mode.channelCount) ch)").tag(mode.name)
                    }
                }
                .pickerStyle(.navigationLink)
            } else {
                LabeledContent("Maker") { TextField("Robe", text: row.maker).multilineTextAlignment(.trailing) }
                LabeledContent("Model") { TextField("MegaPointe", text: row.model).multilineTextAlignment(.trailing) }
                LabeledContent("Mode") { TextField("As the console names it", text: row.mode).multilineTextAlignment(.trailing) }
                WholeField(title: "Channels", value: row.channels, range: 1 ... 512)
            }
            Button("Choose Another", systemImage: "arrow.triangle.2.circlepath") { choosing = true }
        }
    }

    private func setMode(_ name: String, of fixture: Fixture) {
        guard let mode = fixture.modes.first(where: { $0.name == name }) else { return }
        var new = row.wrappedValue
        new.mode = mode.name
        new.channels = mode.channelCount
        row.wrappedValue = new
    }

    private func change(to other: Fixture?) {
        var new = row.wrappedValue
        let wasUsual = fixture.map { FixtureCatalogue.label(for: $0) == new.label } ?? new.label.isEmpty
        new.file = ""
        new.fixtureID = other?.id
        if let other {
            let made = FixtureCatalogue.row(other)
            new.maker = made.maker
            new.model = made.model
            new.mode = made.mode
            new.channels = made.channels
            if wasUsual { new.label = made.label }
        }
        row.wrappedValue = new
    }
}

/// The app's library, or a light that isn't in it.
private struct RigFixtureChooser: View {
    let choose: (Fixture?) -> Void
    @State private var search = ""
    @State private var importing = false
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var own = OwnFixtures.shared
    private var library: FixtureLibrary { CompanionLibrary.shared }

    var body: some View {
        let found = library.search(search)
        NavigationStack {
            List {
                Section {
                    Button { pick(nil) } label: {
                        Label("One that isn't listed", systemImage: "square.and.pencil")
                    }
                    Button { importing = true } label: {
                        Label("Add one from a GDTF file", systemImage: "square.and.arrow.down")
                    }
                }
                Section {
                    ForEach(found) { fixture in
                        Button { pick(fixture) } label: { FixtureRow(fixture: fixture) }
                            .buttonStyle(.plain)
                    }
                }
            }
            .overlay { if found.isEmpty { ContentUnavailableView.search(text: search) } }
            .searchable(text: $search, placement: .navigationBarDrawer(displayMode: .always), prompt: "Search \(library.fixtures.count) fixtures")
            .gdtfImporter(isPresented: $importing)
            .navigationTitle("Choose Fixture")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel", systemImage: "xmark") { dismiss() }
                }
            }
        }
    }

    private func pick(_ fixture: Fixture?) {
        choose(fixture)
        dismiss()
    }
}
