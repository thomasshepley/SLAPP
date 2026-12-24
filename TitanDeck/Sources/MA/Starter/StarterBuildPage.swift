// MA/Starter/StarterBuildPage.swift
import SwiftUI
import UniformTypeIdentifiers

/// Builds it: on the console the app's connected to, or as a plugin on a
/// USB stick. Shows how it's going and what the console said it did.
struct StarterBuildPage: View {
    let recipe: ShowRecipe
    let plan: RigPlan
    let build: (String) async throws -> Void
    let job: ConsoleJob?
    let connected: Bool
    let stop: (() async -> Void)?

    @State private var confirming = false
    @State private var isSending = false
    @State private var isStopping = false
    @State private var failure: String?

    private static let sources = StarterLua.Sources.bundled()

    /// The console's job, when it's this one.
    private var ours: ConsoleJob? { job?.name == StarterLua.jobName ? job : nil }
    private var isRunning: Bool { ours?.running == true }

    /// Why it can't be built yet.
    private var blocker: String? {
        if Self.sources == nil { return "This copy of TitanDeck is missing its console code. Reinstall it." }
        if recipe.rows.isEmpty, !plan.isOnlyUniverses {
            if recipe.bands.isEmpty { return "Add some fixtures first." }
            return recipe.parts.output
                ? "Add some fixtures first, or give a band a network output or the console's DMX sockets on the Universes page to set up the universes on their own."
                : "Add some fixtures first, or switch on DMX output in What to build to set up the universes on their own."
        }
        if recipe.consoleName.isEmpty { return "Give the show a name first." }
        if recipe.parts.isEmpty { return "Everything's switched off in What to build." }
        if !plan.isReady { return "Put right what's in red first." }
        return nil
    }

    var body: some View {
        Form {
            Section {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 130), spacing: 10)], spacing: 10) {
                    // The universes the console is told about: used ones, and a band's.
                    let used = StarterLua.sent(plan)
                    StatTile(title: "Lights", value: "\(recipe.fixtureCount)", symbol: "lightbulb.fill", tint: .yellow)
                    StatTile(title: "Channels", value: "\(used.reduce(0) { $0 + $1.channels })", symbol: "slider.vertical.3", tint: .purple)
                    StatTile(title: "Wired", value: "\(used.filter { $0.settings.link == .copper }.count)", symbol: RigUniverse.Link.copper.symbol, tint: .blue)
                    StatTile(title: "Wireless", value: "\(used.filter { $0.settings.link == .wireless }.count)", symbol: RigUniverse.Link.wireless.symbol, tint: .cyan)
                }
                .listRowInsets(EdgeInsets())
                .listRowBackground(Color.clear)
            }
            if !plan.issues.isEmpty {
                Section("Worth a look") {
                    ForEach(plan.issues) { IssueRow(issue: $0) }
                }
            }
            consoleSection
            if let ours { progressSections(ours) }
            if let sources = Self.sources, blocker == nil {
                PluginSection(recipe: recipe, sources: sources)
            }
        }
        .confirmationDialog("Build \(recipe.consoleName)?", isPresented: $confirming, titleVisibility: .visible) {
            Button("Build") { start() }
        } message: {
            Text(recipe.rows.isEmpty
                 ? "The show open on the console is saved as \(recipe.consoleName), then \(StarterLua.setUp(plan)) of its universes \(StarterLua.setUp(plan) == 1 ? "is" : "are") set up on that. There are no fixtures in the list yet, so nothing's patched. The console's busy while it works, so don't use this on one that's running a show."
                 : "The show open on the console is saved as \(recipe.consoleName), then \(recipe.fixtureCount) lights and the rest are added to that. The console's busy while it works, so don't use this on one that's running a show.")
        }
    }

    // MARK: On the console

    private var consoleSection: some View {
        Section {
            if isRunning {
                if stop != nil {
                    Button("Stop", systemImage: "stop.fill", role: .destructive) { halt() }
                        .disabled(isStopping)
                }
            } else {
                Button { confirming = true } label: {
                    Group {
                        if isSending {
                            HStack(spacing: 8) { ProgressView(); Text("Sending...") }
                        } else {
                            Label("Build on the Console", systemImage: "hammer.fill")
                        }
                    }
                    .font(.headline)
                    .frame(maxWidth: .infinity, minHeight: 34)
                }
                .buttonStyle(.glassProminent)
                .disabled(!connected || isSending || blocker != nil)
                .listRowInsets(EdgeInsets())
                .listRowBackground(Color.clear)
            }
            if let failure {
                Label(failure, systemImage: "xmark.octagon.fill").foregroundStyle(.red)
            }
        } header: {
            Text("On the console")
        } footer: {
            VStack(alignment: .leading, spacing: 6) {
                if let blocker {
                    Text(blocker)
                } else if !connected {
                    Text("Connect to a grandMA3 in the Console tab, or take it across on a USB stick below.")
                }
                Text("New, and not yet proven on a real console. Try it on onPC or away from a show first. Your template is saved to a new show before anything's added, and nothing in it is overwritten. The one thing that's moved is a DMX socket on the console whose universe has no lights on it: it can be given one of yours.")
            }
        }
    }

    private func start() {
        guard let sources = Self.sources else { return }
        let lua = StarterLua.live(recipe, sources: sources)
        isSending = true
        isStopping = false
        failure = nil
        Task {
            do { try await build(lua) } catch { failure = error.localizedDescription }
            isSending = false
        }
    }

    private func halt() {
        guard let stop else { return }
        isStopping = true
        Task {
            await stop()
            // It tidies up before it ends. If it's still going after this,
            // Stop can be pressed again.
            try? await Task.sleep(for: .seconds(5))
            isStopping = false
        }
    }

    // MARK: How it's going

    @ViewBuilder
    private func progressSections(_ job: ConsoleJob) -> some View {
        let lines = StarterLogLine.lines(job.log)
        let problems = lines.filter { $0.kind == .problem }
        Section {
            if isRunning {
                VStack(alignment: .leading, spacing: 8) {
                    ProgressView(value: Double(min(job.done ?? 0, max(job.of ?? 1, 1))), total: Double(max(job.of ?? 1, 1)))
                    Text(isStopping ? "Stopping..." : job.text ?? "Working...")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
                .padding(.vertical, 4)
                .animation(.snappy, value: job.done)
            } else if let why = job.failed {
                Label(why, systemImage: "xmark.octagon.fill").foregroundStyle(.red)
            } else if job.finished == true {
                Label(job.result ?? "Finished.", systemImage: problems.isEmpty ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                    .foregroundStyle(problems.isEmpty ? .green : .orange)
            }
        } header: {
            Text(isRunning ? "Building" : "Last build")
        }
        if !problems.isEmpty {
            Section("Problems") { ForEach(problems) { logRow($0) } }
        }
        if !lines.isEmpty {
            Section {
                DisclosureGroup("Everything it did (\(lines.count))") {
                    ForEach(lines) { logRow($0) }
                }
            }
        }
    }

    private func logRow(_ line: StarterLogLine) -> some View {
        Label {
            Text(line.text).font(.callout).textSelection(.enabled)
        } icon: {
            switch line.kind {
            case .done: Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
            case .skipped: Image(systemName: "arrow.uturn.right.circle").foregroundStyle(.secondary)
            case .problem: Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
            case .note: Image(systemName: "info.circle").foregroundStyle(.blue)
            }
        }
    }
}

// MARK: On a stick

/// The same thing as a plugin, for a console that isn't on the network.
private struct PluginSection: View {
    let recipe: ShowRecipe
    let sources: StarterLua.Sources
    @State private var files: [URL] = []
    @State private var problem: String?
    @State private var choosingStick = false
    @State private var savedTo: String?

    var body: some View {
        let plugin = PluginExporter(recipe: recipe, sources: sources)
        Section {
            Button("Save to a USB Stick", systemImage: "externaldrive.badge.plus") { choosingStick = true }
                .fileImporter(isPresented: $choosingStick, allowedContentTypes: [.folder]) { save(plugin, to: $0) }
                .task(id: recipe) {
                    savedTo = nil
                    write(plugin)
                }
            if !files.isEmpty {
                ShareLink(items: files) { Label("Share the Plugin Files", systemImage: "square.and.arrow.up") }
            }
            if let savedTo {
                Label("Saved to \(savedTo).", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
            }
            if let problem {
                Label(problem, systemImage: "xmark.octagon.fill").foregroundStyle(.red)
            }
        } header: {
            Text("As a plugin")
        } footer: {
            VStack(alignment: .leading, spacing: 6) {
                Text("Pick the stick itself and the files go where a console looks: grandMA3, gma3_library, datapools, plugins. If you share them instead, keep the two together in that folder.")
                Text("On the console: open your template show, edit an empty plugin in the Plugins pool, Import, choose the stick's drive, pick \(plugin.title), then tap the plugin to run it. It asks before it does anything.")
            }
        }
    }

    /// Kept ready for the share sheet.
    private func write(_ plugin: PluginExporter) {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("Starter plugin", isDirectory: true)
        try? FileManager.default.removeItem(at: folder)
        do {
            files = try plugin.write(to: folder)
            problem = nil
        } catch {
            files = []
            problem = error.localizedDescription
        }
    }

    private func save(_ plugin: PluginExporter, to result: Result<URL, Error>) {
        savedTo = nil
        do {
            let folder = try result.get()
            let isOpen = folder.startAccessingSecurityScopedResource()
            defer { if isOpen { folder.stopAccessingSecurityScopedResource() } }
            try plugin.write(toStick: folder)
            savedTo = folder.lastPathComponent
            problem = nil
        } catch {
            problem = "Couldn't save there: \(error.localizedDescription)"
        }
    }
}
