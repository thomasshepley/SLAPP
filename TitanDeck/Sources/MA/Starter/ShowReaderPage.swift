// MA/Starter/ShowReaderPage.swift
import SwiftUI

/// Reads the show that's open on the console and lays out what's in it: to
/// look through, and to share as a file or as text. It only reads (see
/// Resources/MA3/reader.lua): no command is run and nothing is changed.
struct ShowReaderPage: View {
    /// Runs Lua on the console and gives back its answer.
    let run: (String) async throws -> Data
    let connected: Bool

    @Environment(\.dismiss) private var dismiss
    @State private var show: ConsoleShow?
    @State private var file: URL?
    @State private var progress: ShowReader.Progress?
    @State private var failure: String?
    @State private var reading: Task<Void, Never>?
    /// The one that was stopped, until it has ended itself on the console.
    /// Kept outside the screen, so closing it and opening it again waits too.
    private static var ending: Task<Void, Never>?

    private static let sources = ShowReader.Sources.bundled()

    private var isReading: Bool { reading != nil }

    var body: some View {
        NavigationStack {
            Form {
                readSection
                if let show {
                    shareSection(show)
                    ForEach(show.sections) { section in
                        Section {
                            DisclosureGroup {
                                ForEach(Array(section.lines.enumerated()), id: \.offset) { line in
                                    Text(line.element)
                                        .font(.callout)
                                        .textSelection(.enabled)
                                }
                            } label: {
                                Label {
                                    VStack(alignment: .leading, spacing: 1) {
                                        Text(section.title)
                                        Text(section.summary).font(.caption).foregroundStyle(.secondary)
                                    }
                                } icon: {
                                    Image(systemName: section.symbol).foregroundStyle(.orange)
                                }
                            }
                        }
                    }
                }
            }
            .navigationTitle("Read the Console's Show")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close", systemImage: "xmark") { dismiss() }
                }
            }
        }
        // The reading tells the console itself when it's cancelled.
        .onDisappear { halt() }
    }

    // MARK: Reading

    private var readSection: some View {
        Section {
            if isReading {
                VStack(alignment: .leading, spacing: 8) {
                    switch progress {
                    case let .reading(done, of, text)?:
                        ProgressView(value: Double(min(done, max(of, 1))), total: Double(max(of, 1)))
                        Text(text.isEmpty ? "Reading..." : text + "...")
                    case let .fetching(have, of)?:
                        ProgressView(value: Double(min(have, max(of, 1))), total: Double(max(of, 1)))
                        Text("Bringing it across...")
                    case .none:
                        ProgressView()
                        Text("Asking the console...")
                    }
                }
                .font(.callout)
                .foregroundStyle(.secondary)
                .padding(.vertical, 4)
                Button("Stop", systemImage: "stop.fill", role: .destructive) { halt() }
            } else {
                Button { start() } label: {
                    Label(show == nil ? "Read the Show" : "Read It Again", systemImage: "doc.text.magnifyingglass")
                        .font(.headline)
                        .frame(maxWidth: .infinity, minHeight: 34)
                }
                .buttonStyle(.glassProminent)
                .disabled(!connected || Self.sources == nil)
                .listRowInsets(EdgeInsets())
                .listRowBackground(Color.clear)
            }
            if let failure {
                Label(failure, systemImage: "xmark.octagon.fill").foregroundStyle(.red)
            }
        } header: {
            if let show {
                Text(show.name.isEmpty ? show.console : "\(show.name), on \(show.console)")
            }
        } footer: {
            VStack(alignment: .leading, spacing: 6) {
                if Self.sources == nil {
                    Text("This copy of TitanDeck is missing its console code. Reinstall it.")
                } else if !connected {
                    Text("Connect to a grandMA3 in the Console tab first, with the show you want read open on it.")
                }
                Text("Lists what's in the show that's open on the console: the patch, universes and outputs, groups and their masters, the names of presets, sequences and cues, macros and their lines, pages and layouts. It only reads. No command is run and nothing in the show is changed, and what's stored inside presets and cues isn't read.")
            }
        }
    }

    private func shareSection(_ show: ConsoleShow) -> some View {
        Section {
            if let file {
                ShareLink(item: file) { Label("Share as a File", systemImage: "square.and.arrow.up") }
            }
            ShareLink(item: show.outline) { Label("Share as Text", systemImage: "text.alignleft") }
        } footer: {
            Text("The file has everything that was read, for someone setting up a Showfile Starter to match. The text is the lists below.")
        }
    }

    private func start() {
        guard let sources = Self.sources, reading == nil else { return }
        failure = nil
        progress = nil
        let earlier = Self.ending
        reading = Task {
            // The console takes one reading at a time: the one just stopped
            // has to have ended there before this one is asked for.
            await earlier?.value
            do {
                let data = try await ShowReader.read(sources, run: run, progress: { if !Task.isCancelled { progress = $0 } })
                let found = try ConsoleShow(json: data)
                // Stopped while the last piece came: another reading may
                // have begun.
                guard !Task.isCancelled else { return }
                show = found
                file = Self.write(found)
            } catch {
                guard !Task.isCancelled else { return }
                failure = error.localizedDescription
            }
            reading = nil
        }
    }

    /// Stop, and closing the screen. Cancelling is all it takes: the reading
    /// then ends itself on the console, and only itself, so a Showfile
    /// Starter build that's running there is never stopped from here.
    private func halt() {
        guard let reading else { return }
        reading.cancel()
        Self.ending = reading
        self.reading = nil
    }

    /// Kept ready for the share sheet.
    private static func write(_ show: ConsoleShow) -> URL? {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("Show reader", isDirectory: true)
        try? FileManager.default.removeItem(at: folder)
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let url = folder.appendingPathComponent(show.fileName)
            try show.json.write(to: url, options: .atomic)
            return url
        } catch {
            return nil
        }
    }
}
