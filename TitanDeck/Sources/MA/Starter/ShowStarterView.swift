// MA/Starter/ShowStarterView.swift
import SwiftUI

/// The MA3 Showfile Starter: list the lights a show needs, which universes
/// they're on and how those reach them, and what to build; then the console
/// adds it all to the show that's open on it, saved under a new name.
/// A list of pages beside the page you're on when there's room, the list and
/// then the page when there isn't. Works without a console: the show's kept
/// here, and can go on a USB stick as a plugin.
struct ShowStarterView: View {
    @ObservedObject var store: ShowRecipeStore
    /// Runs Lua on the console. Throws if it couldn't be sent.
    let build: (String) async throws -> Void
    /// What the console says it's doing.
    var job: ConsoleJob?
    var connected: Bool
    /// Asks the console to stop building.
    var stop: (() async -> Void)?
    /// Runs Lua on the console and gives back its answer (the Show Reader).
    var run: ((String) async throws -> Data)?
    /// Asks for Avolites Titan's patch (the Titan sheet's Patch Check). Nil where there's nobody to ask.
    var titanPatch: TitanPatchReader?

    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.dismiss) private var dismiss
    @State private var page: Page?
    @State private var confirmDelete = false
    @State private var readingShow = false

    init(store: ShowRecipeStore, build: @escaping (String) async throws -> Void, job: ConsoleJob? = nil,
         connected: Bool, stop: (() async -> Void)? = nil, run: ((String) async throws -> Data)? = nil,
         titanPatch: TitanPatchReader? = nil) {
        self.store = store
        self.build = build
        self.job = job
        self.connected = connected
        self.stop = stop
        self.run = run
        self.titanPatch = titanPatch
    }

    enum Page: String, CaseIterable, Identifiable, Hashable {
        case show, fixtures, universes, parts, build, titan

        var id: Self { self }

        var title: String {
            switch self {
            case .show: "Show"
            case .fixtures: "Fixtures"
            case .universes: "Universes"
            case .parts: "What to build"
            case .build: "Build"
            case .titan: "Titan sheet"
            }
        }

        var symbol: String {
            switch self {
            case .show: "doc.text.fill"
            case .fixtures: "lightbulb.2.fill"
            case .universes: "point.3.connected.trianglepath.dotted"
            case .parts: "checklist"
            case .build: "hammer.fill"
            case .titan: "list.clipboard.fill"
            }
        }

        var tint: Color {
            switch self {
            case .show: .gray
            case .fixtures: .yellow
            case .universes: .blue
            case .parts: .purple
            case .build: .green
            case .titan: .orange
            }
        }
    }

    var body: some View {
        Group {
            if store.selected == nil {
                StarterWelcome(store: store, read: run == nil ? nil : { readingShow = true })
            } else {
                pages
            }
        }
        .sheet(isPresented: $readingShow) {
            if let run {
                ShowReaderPage(run: run, connected: connected)
            }
        }
    }

    /// Reads the show it was made for, whichever is selected by the time it's
    /// asked: a screen on its way out still saves into its own show.
    private var recipe: Binding<ShowRecipe> {
        let id = store.selectedID
        return Binding(get: { store.recipes.first { $0.id == id } ?? ShowRecipe() }, set: { store.selected = $0 })
    }

    // MARK: Pages

    private var pages: some View {
        let plan = RigPlan(recipe.wrappedValue)
        return NavigationSplitView {
            List(selection: $page) {
                Section {
                    ForEach(Page.allCases) { page in
                        NavigationLink(value: page) { row(page, plan) }
                    }
                } footer: {
                    if let problem = store.problem {
                        Label(problem, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                    }
                }
            }
            .navigationTitle(recipe.wrappedValue.name.isEmpty ? "Untitled" : recipe.wrappedValue.name)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close", systemImage: "xmark") { dismiss() }
                }
                ToolbarItem(placement: .primaryAction) { showsMenu }
            }
        } detail: {
            let shown = page ?? .show
            NavigationStack {
                detail(shown, plan)
                    .navigationTitle(shown.title)
                    .navigationBarTitleDisplayMode(.inline)
            }
            .id("\(shown.rawValue) \(recipe.wrappedValue.id)")
        }
        .navigationSplitViewStyle(.balanced)
        .onAppear(perform: pickFirstPage)
        .onChange(of: horizontalSizeClass) { _, _ in pickFirstPage() }
        .confirmationDialog("Delete \(recipe.wrappedValue.name)?", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("Delete", role: .destructive) { store.delete(recipe.wrappedValue) }
        } message: {
            Text("It's only removed from TitanDeck. Shows on the console stay as they are.")
        }
    }

    /// Side by side, a page is always showing; on a phone the list comes first.
    private func pickFirstPage() {
        if horizontalSizeClass == .regular && page == nil { page = .fixtures }
    }

    private func row(_ page: Page, _ plan: RigPlan) -> some View {
        Label {
            VStack(alignment: .leading, spacing: 1) {
                Text(page.title)
                Text(subtitle(page, plan))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        } icon: {
            ToolIcon(symbol: page.symbol, tint: page.tint)
        }
        .badge(badge(page, plan))
    }

    private func subtitle(_ page: Page, _ plan: RigPlan) -> String {
        let recipe = self.recipe.wrappedValue
        switch page {
        case .show: return recipe.consoleName.isEmpty ? "Give it a name" : "Name, template"
        case .fixtures: return recipe.rows.isEmpty ? "None yet" : "\(recipe.fixtureCount) in \(recipe.rows.count) row\(recipe.rows.count == 1 ? "" : "s")"
        case .universes:
            let used = plan.universes.filter { $0.fixtures > 0 }
            let wireless = used.filter { $0.settings.link == .wireless }.count
            let inUse = "\(used.count) in use" + (wireless > 0 ? ", \(wireless) wireless" : "")
            return recipe.bands.isEmpty || !recipe.parts.output ? inUse : "\(StarterLua.setUp(plan)) set up, \(inUse)"
        case .parts: return "Groups, presets, effects"
        case .build:
            if job?.name == StarterLua.jobName, job?.running == true { return "Building..." }
            return connected ? "Ready when you are" : "No console, or a USB stick"
        case .titan: return "For Avolites Titan, by hand"
        }
    }

    private func badge(_ page: Page, _ plan: RigPlan) -> Text? {
        guard page == .build, !plan.problems.isEmpty else { return nil }
        return Text("\(plan.problems.count)").foregroundStyle(.red)
    }

    @ViewBuilder
    private func detail(_ page: Page, _ plan: RigPlan) -> some View {
        switch page {
        case .show: StarterShowPage(recipe: recipe)
        case .fixtures: StarterFixturesPage(recipe: recipe, plan: plan)
        case .universes: StarterUniversesPage(recipe: recipe, plan: plan)
        case .parts: StarterPartsPage(recipe: recipe)
        case .build: StarterBuildPage(recipe: recipe.wrappedValue, plan: plan, build: build, job: job, connected: connected, stop: stop)
        case .titan: StarterTitanPage(recipe: recipe.wrappedValue, plan: plan, readPatch: titanPatch)
        }
    }

    // MARK: Shows

    private var showsMenu: some View {
        Menu("Shows", systemImage: "folder") {
            Picker("Shows", selection: Binding(get: { store.selectedID }, set: { store.selectedID = $0 })) {
                ForEach(store.recipes) { recipe in
                    Text(recipe.name.isEmpty ? "Untitled" : recipe.name).tag(Optional(recipe.id))
                }
            }
            Divider()
            Menu("New Show", systemImage: "plus") { NewShowButtons(store: store) }
            Button("Duplicate", systemImage: "plus.square.on.square") { store.duplicate(recipe.wrappedValue) }
            Button("Delete...", systemImage: "trash", role: .destructive) { confirmDelete = true }
            if run != nil {
                Divider()
                Button("Read the Console's Show", systemImage: "doc.text.magnifyingglass") { readingShow = true }
            }
        }
    }
}

struct NewShowButtons: View {
    let store: ShowRecipeStore
    /// Called once it's been added and selected.
    var added: () -> Void = {}

    var body: some View {
        let usual = StarterExample.usual
        Button(usual.title, systemImage: usual.symbol) { add(usual.recipe(from: CompanionLibrary.shared)) }
        Button("Empty", systemImage: "doc") { add(ShowRecipe()) }
        Section("With lights in") {
            ForEach(StarterExample.allCases.filter { $0 != usual }) { example in
                Button(example.title, systemImage: example.symbol) {
                    add(example.recipe(from: CompanionLibrary.shared))
                }
            }
        }
    }

    private func add(_ recipe: ShowRecipe) {
        store.add(recipe)
        added()
    }
}

/// Before there's a show: what this is, and somewhere to start.
private struct StarterWelcome: View {
    @ObservedObject var store: ShowRecipeStore
    /// Opens the Show Reader, where there's a console to ask.
    var read: (() -> Void)?
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    VStack(alignment: .leading, spacing: 10) {
                        ToolIcon(symbol: "wand.and.stars", tint: .orange, size: 52)
                        Text("Start a grandMA3 show with the boring part done")
                            .font(.title2.weight(.semibold))
                        Text("List your fixtures and universes. The console takes your own template show, sets up the universes, patches it all, builds groups, masters, presets, effects, bitmaps, sequences and a layout, and saves it under a new name. TitanDeck can also write the same show as a sheet to build by hand on Avolites Titan.")
                            .foregroundStyle(.secondary)
                    }
                    .padding(.vertical, 6)
                    if let problem = store.problem {
                        Label(problem, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                    }
                }
                let usual = StarterExample.usual
                Section("Start from") {
                    start(usual.title, usual.detail, usual.symbol) { usual.recipe(from: CompanionLibrary.shared) }
                    start("An empty list", "No universes laid out. Add your own fixtures", "doc") { ShowRecipe() }
                }
                Section("Or one with lights in, to see what it makes") {
                    ForEach(StarterExample.allCases.filter { $0 != usual }) { example in
                        start(example.title, example.detail, example.symbol) { example.recipe(from: CompanionLibrary.shared) }
                    }
                }
                if let read {
                    Section("Or see what's in a show you already have") {
                        row("Read the console's show", "Lists its patch, groups, presets, pages and more. Only reads", "doc.text.magnifyingglass", action: read)
                    }
                }
            }
            .navigationTitle("Showfile Starter")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close", systemImage: "xmark") { dismiss() }
                }
            }
        }
    }

    private func start(_ title: String, _ detail: String, _ symbol: String, make: @escaping () -> ShowRecipe) -> some View {
        row(title, detail, symbol) { store.add(make()) }
    }

    private func row(_ title: String, _ detail: String, _ symbol: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 12) {
                ToolIcon(symbol: symbol, tint: .orange, size: 34)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.body.weight(.medium))
                    Text(detail).font(.caption).foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.forward").font(.footnote.weight(.semibold)).foregroundStyle(.tertiary)
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
    }
}
