// Companion/Shows/CheatSheetView.swift
import PDFKit
import SwiftUI

/// The cheat sheet as it'll print, ready to share.
struct CheatSheetView: View {
    let recipe: ShowRecipe
    let plan: RigPlan
    let library: FixtureLibrary
    @AppStorage("companion.cheatSheetCharts") private var withCharts = true
    @State private var pdf: Data?
    @State private var file: URL?

    var body: some View {
        let sheet = CheatSheet(recipe, plan: plan, library: library, withCharts: withCharts)
        Group {
            if sheet.universes.isEmpty {
                ContentUnavailableView("No lights yet", systemImage: "doc.richtext", description: Text("Add some on the Fixtures page, and their addresses go on the sheet."))
            } else if let pdf {
                PDFPreview(data: pdf).ignoresSafeArea(edges: .bottom)
            } else {
                ProgressView()
            }
        }
        .navigationTitle("Cheat Sheet")
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Toggle("Channel lists", systemImage: "list.number", isOn: $withCharts)
            }
            ToolbarItem(placement: .primaryAction) {
                if let file, !sheet.universes.isEmpty { ShareLink(item: file) { Label("Share", systemImage: "square.and.arrow.up") } }
            }
        }
        .task(id: sheet) {
            let data = CheatSheetPDF.data(sheet)
            pdf = data
            file = try? SharedFile.write(data, ShowFile.name(recipe, ending: "-cheat-sheet.pdf"))
        }
    }
}

private struct PDFPreview: UIViewRepresentable {
    let data: Data

    func makeUIView(context: Context) -> PDFView {
        let view = PDFView()
        view.autoScales = true
        return view
    }

    func updateUIView(_ view: PDFView, context: Context) {
        guard context.coordinator.shown != data else { return }
        context.coordinator.shown = data
        view.document = PDFDocument(data: data)
    }

    func makeCoordinator() -> Shown { Shown() }

    final class Shown { var shown: Data? }
}
