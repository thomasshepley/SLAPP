// Companion/Shows/ShowsView.swift
import SwiftUI
import UniformTypeIdentifiers

/// Every show on this device. The same list as the Showfile Starter's: a show
/// made in one is there in the other.
struct ShowsView: View {
    let library: FixtureLibrary
    @ObservedObject private var store = ShowRecipeStore.shared
    @State private var open: UUID?
    @State private var importing = false
    @State private var opened: ShowFile.Opened?
    @State private var problem: String?
    @State private var deleting: ShowRecipe?

    var body: some View {
        List {
            if let problem = problem ?? store.problem {
                Label(problem, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.orange)
            }
            Section {
                ForEach(store.recipes.reversed()) { show in
                    Button { go(to: show.id) } label: { row(show) }
                        .buttonStyle(.plain)
                        .swipeActions {
                            Button("Delete", systemImage: "trash") { deleting = show }.tint(.red)
                            Button("Duplicate", systemImage: "plus.square.on.square") { store.duplicate(show) }
                        }
                        .contextMenu {
                            Button("Duplicate", systemImage: "plus.square.on.square") { store.duplicate(show) }
                            Button("Delete...", systemImage: "trash", role: .destructive) { deleting = show }
                        }
                }
            } footer: {
                if !store.recipes.isEmpty {
                    Text("The Showfile Starter in the Console tab uses these same shows.")
                }
            }
        }
        .overlay {
            if store.recipes.isEmpty {
                ContentUnavailableView {
                    Label("No shows yet", systemImage: "folder")
                } description: {
                    Text("A show holds a job's lights, universes and notes. TitanDeck works out the addresses and makes the cheat sheet.")
                } actions: {
                    Menu("New Show") { newButtons }.buttonStyle(.glassProminent)
                    Button("Open a Show File") { importing = true }
                }
            }
        }
        .navigationTitle(CompanionSection.shows.title)
        .navigationDestination(item: $open) { ShowPage(id: $0, library: library) }
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Menu("New Show", systemImage: "plus") {
                    newButtons
                    Divider()
                    Button("Open a Show File", systemImage: "square.and.arrow.down") { importing = true }
                }
            }
        }
        .fileImporter(isPresented: $importing, allowedContentTypes: [.json]) { read($0) }
        .alert("Add this show?", isPresented: Binding(get: { opened != nil }, set: { if !$0 { opened = nil } }), presenting: opened) { file in
            Button("Add") { add(file) }
            Button("Cancel", role: .cancel) {}
        } message: { Text(Self.describe($0)) }
        .confirmationDialog("Delete \(deleting?.name ?? "")?", isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }),
                            titleVisibility: .visible, presenting: deleting) { show in
            Button("Delete", role: .destructive) { store.delete(show) }
        } message: { _ in
            Text("It goes from the Showfile Starter as well. Shows on a console stay as they are.")
        }
    }

    private var newButtons: some View {
        NewShowButtons(store: store) { open = store.selectedID }
    }

    private func row(_ show: ShowRecipe) -> some View {
        HStack(spacing: 12) {
            ToolIcon(symbol: "folder.fill", tint: .green, size: 34)
            VStack(alignment: .leading, spacing: 2) {
                Text(show.name.isEmpty ? "Untitled" : show.name).font(.body.weight(.medium))
                Text(show.rows.isEmpty ? "No lights yet" : CheatSheet.count(show.fixtureCount, "light"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
            Image(systemName: "chevron.forward").font(.footnote.weight(.semibold)).foregroundStyle(.tertiary)
        }
        .contentShape(.rect)
    }

    private func go(to id: UUID) {
        store.selectedID = id
        open = id
    }

    // MARK: Show files

    private func read(_ result: Result<URL, Error>) {
        problem = nil
        do {
            let url = try result.get()
            let allowed = url.startAccessingSecurityScopedResource()
            defer { if allowed { url.stopAccessingSecurityScopedResource() } }
            opened = try ShowFile.open(Data(contentsOf: url), library: library)
        } catch {
            problem = "The show couldn't be opened. \(error.localizedDescription)"
        }
    }

    private func add(_ file: ShowFile.Opened) {
        for fixture in file.fixtures { OwnFixtures.shared.add(fixture) }
        store.add(file.show)
        open = store.selectedID
    }

    private static func describe(_ file: ShowFile.Opened) -> String {
        var lines = ["\(file.show.name): \(CheatSheet.count(file.show.fixtureCount, "light"))."]
        if !file.fixtures.isEmpty { lines.append("It adds \(CheatSheet.count(file.fixtures.count, "type")) to your fixture library.") }
        return (lines + file.notes).joined(separator: "\n")
    }
}

/// One show: its patch, its papers, and how to pass it on.
struct ShowPage: View {
    let id: UUID
    let library: FixtureLibrary
    @ObservedObject private var store = ShowRecipeStore.shared
    @AppStorage(CompanionSettings.voltageKey) private var voltage: Double = 230
    @State private var file: URL?
    @State private var copying = false

    private var recipe: Binding<ShowRecipe> {
        Binding(get: { store.recipes.first { $0.id == id } ?? ShowRecipe() }, set: { store.selected = $0 })
    }

    var body: some View {
        if let show = store.recipes.first(where: { $0.id == id }) {
            page(show, RigPlan(show))
        } else {
            ContentUnavailableView("This show has been deleted", systemImage: "folder")
        }
    }

    private func page(_ show: ShowRecipe, _ plan: RigPlan) -> some View {
        Form {
            Section {
                TextField("Show name", text: recipe.name).font(.title3.weight(.medium))
                TextField("Notes", text: recipe.notes, axis: .vertical).lineLimit(2 ... 8)
            } footer: {
                Text("Notes go on the cheat sheet.")
            }
            Section("Patch") {
                NavigationLink {
                    Live(id: id) { StarterFixturesPage(recipe: $0, plan: $1).navigationTitle("Fixtures") }
                } label: { link("Fixtures", "lightbulb.2.fill", .yellow, show.rows.isEmpty ? "None yet" : "\(show.fixtureCount)") }
                NavigationLink {
                    Live(id: id) { StarterUniversesPage(recipe: $0, plan: $1).navigationTitle("Universes") }
                } label: { link("Universes", "point.3.connected.trianglepath.dotted", .blue, "\(plan.universes.filter { $0.fixtures > 0 }.count) in use") }
                NavigationLink {
                    Live(id: id) { PatchSheetView(recipe: $0.wrappedValue, plan: $1) }
                } label: { link("Patch Sheet", "tablecells.fill", .indigo, "Every address") }
                if store.recipes.count > 1 {
                    Button("Copy Lights from Another Show", systemImage: "square.on.square.dashed") { copying = true }
                }
                ForEach(plan.problems) { IssueRow(issue: $0) }
            }
            Section {
                NavigationLink {
                    Live(id: id) { CheatSheetView(recipe: $0.wrappedValue, plan: $1, library: library) }
                } label: { link("Cheat Sheet", "doc.richtext.fill", .orange, "PDF to print or send") }
                if let file {
                    ShareLink(item: file) { Label("Share the Show", systemImage: "square.and.arrow.up") }
                }
            } footer: {
                Text("A shared show opens in TitanDeck on another device: Companion, Shows, then Open a Show File. Lights you've added yourself go with it.")
            }
            power(show)
            Section {
            } footer: {
                Text("To build this show on a grandMA3, or get its Avolites Titan build sheet and patch check, open the Showfile Starter in the Console tab.")
            }
        }
        .keyboardDone()
        .navigationTitle(show.name.isEmpty ? "Untitled" : show.name)
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { store.selectedID = id }
        .task(id: show) {
            // Once the typing stops.
            guard (try? await Task.sleep(for: .milliseconds(300))) != nil else { return }
            file = try? SharedFile.write(ShowFile(show, library: library).data(), ShowFile.name(show, ending: ".slapp.json"))
        }
        .sheet(isPresented: $copying) { CopyLightsView(recipe: recipe, others: store.recipes.filter { $0.id != id }) }
    }

    private func link(_ title: String, _ symbol: String, _ tint: Color, _ detail: String) -> some View {
        LabeledContent {
            Text(detail)
        } label: {
            Label { Text(title) } icon: { ToolIcon(symbol: symbol, tint: tint) }
        }
    }

    @ViewBuilder
    private func power(_ show: ShowRecipe) -> some View {
        if !show.rows.isEmpty {
            let loads = show.loads(library)
            let result = PowerBudget.compute(items: loads, voltage: voltage, distroRatingAmps: nil)
            let unknown = loads.filter { $0.watts == 0 }.map(\.name)
            Section {
                ResultRow(title: "All on", value: "\(result.totalAmps.formatted()) A", detail: "\(result.totalWatts.formatted()) W at \(Int(voltage)) V, single phase")
                NavigationLink {
                    PowerToolView(library: library, items: loads)
                } label: { Label("Distro and Cable", systemImage: CompanionSection.power.symbol) }
            } header: {
                Text("Power")
            } footer: {
                if !unknown.isEmpty { Text("No power figure for \(unknown.joined(separator: ", ")), so the real load is higher.") }
            }
        }
    }
}

/// A pushed page that keeps up with the show as it's edited.
private struct Live<Page: View>: View {
    let id: UUID
    @ViewBuilder let page: (Binding<ShowRecipe>, RigPlan) -> Page
    @ObservedObject private var store = ShowRecipeStore.shared

    var body: some View {
        let recipe = Binding(get: { store.recipes.first { $0.id == id } ?? ShowRecipe() }, set: { store.selected = $0 })
        page(recipe, RigPlan(recipe.wrappedValue)).navigationBarTitleDisplayMode(.inline)
    }
}

/// Files for the share sheet, each in a folder of its own so names never clash.
enum SharedFile {
    static func write(_ data: Data, _ name: String) throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("Shared shows", isDirectory: true)
            .appendingPathComponent(name, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let url = folder.appendingPathComponent(name)
        try data.write(to: url, options: .atomic)
        return url
    }
}

/// Every light and its address, universe by universe.
struct PatchSheetView: View {
    let recipe: ShowRecipe
    let plan: RigPlan
    @State private var file: URL?

    var body: some View {
        let list = PatchList(recipe, plan: plan)
        List {
            if !plan.problems.isEmpty {
                Section("Sort these out first") {
                    ForEach(plan.problems) { IssueRow(issue: $0) }
                }
            }
            ForEach(list.universes) { universe in
                Section {
                    VStack(alignment: .leading, spacing: 6) {
                        UniverseStrip(number: universe.id, recipe: recipe, plan: plan)
                        Text("\(universe.detail) · \(universe.use.channels) of 512 used").font(.caption).foregroundStyle(.secondary)
                    }
                    ForEach(Array(universe.lines.enumerated()), id: \.offset) { _, line in
                        HStack(spacing: 12) {
                            Text("\(line.id)").monospacedDigit().foregroundStyle(.secondary).frame(minWidth: 44, alignment: .leading)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(line.name)
                                Text([line.type, line.mode, "\(line.channels) ch"].filter { !$0.isEmpty }.joined(separator: " · "))
                                    .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                            }
                            Spacer(minLength: 8)
                            Text(line.dmx).font(.title3.weight(.semibold).monospacedDigit())
                        }
                        .accessibilityElement(children: .combine)
                    }
                } header: {
                    Text(universe.title)
                }
            }
        }
        .overlay {
            if list.universes.isEmpty && plan.problems.isEmpty {
                ContentUnavailableView("No lights yet", systemImage: "tablecells", description: Text("Add some on the Fixtures page."))
            }
        }
        .navigationTitle("Patch Sheet")
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                if let file { ShareLink(item: file) { Label("Share as CSV", systemImage: "square.and.arrow.up") } }
            }
        }
        .task(id: list) {
            // With the mark that tells Excel it's UTF-8.
            file = list.universes.isEmpty ? nil : try? SharedFile.write(Data([0xEF, 0xBB, 0xBF]) + Data(list.csv.utf8), ShowFile.name(recipe, ending: "-patch.csv"))
        }
    }
}

/// Rows from another show, brought into this one.
private struct CopyLightsView: View {
    @Binding var recipe: ShowRecipe
    let others: [ShowRecipe]
    @State private var from: UUID?
    @State private var chosen: Set<UUID> = []
    @State private var changed: Int?
    @Environment(\.dismiss) private var dismiss

    private var source: ShowRecipe? { others.first { $0.id == from } ?? others.first { !$0.rows.isEmpty } }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Picker("From", selection: Binding(get: { source?.id }, set: { from = $0; chosen = [] })) {
                        ForEach(others.filter { !$0.rows.isEmpty }) { Text($0.name.isEmpty ? "Untitled" : $0.name).tag(Optional($0.id)) }
                    }
                } footer: {
                    Text("Fixture IDs already used here are changed, and so are addresses that would land on another light.")
                }
                if let source {
                    Section {
                        ForEach(source.rows) { row in
                            Button {
                                if chosen.remove(row.id) == nil { chosen.insert(row.id) }
                            } label: {
                                HStack {
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text("\(row.count) \(row.title)")
                                        Text("\(row.typeName) · \(row.idRange)").font(.caption).foregroundStyle(.secondary)
                                    }
                                    Spacer()
                                    Image(systemName: chosen.contains(row.id) ? "checkmark.circle.fill" : "circle")
                                        .foregroundStyle(chosen.contains(row.id) ? Color.accentColor : Color.secondary)
                                }
                                .contentShape(.rect)
                            }
                            .buttonStyle(.plain)
                            .accessibilityAddTraits(chosen.contains(row.id) ? .isSelected : [])
                        }
                        Button("Choose All") { chosen = Set(source.rows.map(\.id)) }
                    }
                } else {
                    Section { Text("No other show has lights in it.").foregroundStyle(.secondary) }
                }
            }
            .navigationTitle("Copy Lights")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("Copy") { copy() }.disabled(chosen.isEmpty) }
            }
            .alert("Copied", isPresented: Binding(get: { changed != nil }, set: { if !$0 { changed = nil } })) {
                Button("OK") { dismiss() }
            } message: {
                Text("\(CheatSheet.count(changed ?? 0, "row")) got new fixture IDs or addresses to fit.")
            }
        }
    }

    private func copy() {
        guard let source else { return }
        var new = recipe
        let moved = new.bring(source.rows.filter { chosen.contains($0.id) }, from: source)
        recipe = new
        if moved > 0 { changed = moved } else { dismiss() }
    }
}
