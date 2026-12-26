// MA/Starter/StarterTitanPage.swift
import SwiftUI

/// The show for an Avolites Titan desk: a sheet to build it by hand, and a
/// check of Titan's patch against the plan. Nothing here is sent to Titan.
/// A Form, so it lays itself out by the space it has.
struct StarterTitanPage: View {
    let recipe: ShowRecipe
    let plan: RigPlan
    /// Asks for Titan's patch (AppState hands it down). Nil where there's nobody to ask.
    let readPatch: TitanPatchReader?

    enum Showing: String, CaseIterable, Identifiable {
        case sheet, check
        var id: Self { self }
        var title: String { self == .sheet ? "Build Sheet" : "Patch Check" }
    }

    /// About the PC, not the show, so it's kept on the device and not in the recipe.
    @AppStorage("starter.titanHardware") private var hardwareID = ""
    @State private var showing = Showing.sheet
    /// Kept here so it's still there after a look at the sheet.
    @State private var answer: TitanPatchAnswer?
    @State private var file: URL?

    private var hardware: TitanSheet.Hardware? { TitanSheet.Hardware(rawValue: hardwareID) }

    var body: some View {
        let sheet = TitanSheet.sheet(recipe, plan: plan, hardware: hardware)
        Form {
            Section {
                Picker("Show", selection: $showing) {
                    ForEach(Showing.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
                .listRowInsets(EdgeInsets())
                .listRowBackground(Color.clear)
            }
            switch showing {
            case .sheet: sheetSections(sheet)
            case .check: TitanPatchCheckSection(recipe: recipe, plan: plan, read: readPatch, answer: $answer)
            }
        }
        .task(id: sheet.text) { file = Self.write(sheet) }
    }

    @ViewBuilder
    private func sheetSections(_ sheet: TitanSheet.Sheet) -> some View {
        if let blocker = TitanSheet.blocker(recipe, plan) {
            Section {
                Label(blocker, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.orange)
            } footer: {
                Text(Self.why)
            }
        } else {
            Section {
                ShareLink(item: sheet.text, subject: Text(sheet.title)) { Label("Share as Text", systemImage: "text.alignleft") }
                if let file {
                    ShareLink(item: file) { Label("Share as a File", systemImage: "square.and.arrow.up") }
                }
            } header: {
                Text(sheet.intro.first ?? "")
            } footer: {
                Text(Self.why)
            }
            Section {
                Picker("Titan runs on", selection: $hardwareID) {
                    Text("Not sure").tag("")
                    ForEach(TitanSheet.Hardware.allCases) { Text($0.title).tag($0.rawValue) }
                }
            } footer: {
                Text("DMX lines and XLR outputs are the figures in Avolites' Titan 19 manual. The manual gives no figures for the other AvoKeys, so they aren't listed.")
            }
            ForEach(sheet.sections) { section in
                Section(section.title) {
                    ForEach(section.steps, id: \.text) { step in
                        VStack(alignment: .leading, spacing: 6) {
                            Text(step.text)
                            if !step.list.isEmpty {
                                Text(step.list.joined(separator: "\n"))
                                    .font(.callout.monospacedDigit())
                                    .foregroundStyle(.secondary)
                            }
                        }
                        .textSelection(.enabled)
                    }
                }
            }
        }
    }

    private static let why = "A sheet for whoever is at the desk. TitanDeck sends nothing to Titan for this: it can't write a Titan show file, and Avolites' manual shows no way for Titan to load a patch list from a file. The steps are from Avolites' Titan 19 manual and haven't been tried one by one on a desk yet."

    /// Kept ready for the share sheet.
    private static func write(_ sheet: TitanSheet.Sheet) -> URL? {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("Titan sheet", isDirectory: true)
        try? FileManager.default.removeItem(at: folder)
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let url = folder.appendingPathComponent(sheet.fileName)
            try sheet.text.write(to: url, atomically: true, encoding: .utf8)
            return url
        } catch {
            return nil
        }
    }
}
