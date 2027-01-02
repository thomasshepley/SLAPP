// Companion/GDTF/GDTFImportView.swift
import SwiftUI
import UniformTypeIdentifiers

/// How one file went.
struct GDTFImport: Identifiable {
    var id = UUID()
    var file: String
    var outcome: Result<GDTFFile, Error>

    /// Reads files the person picked. Off the main thread, as a GDTF can be
    /// tens of megabytes of 3D models.
    nonisolated static func read(_ urls: [URL]) async -> [GDTFImport] {
        urls.map { url in
            let opened = url.startAccessingSecurityScopedResource()
            defer { if opened { url.stopAccessingSecurityScopedResource() } }
            return GDTFImport(file: url.lastPathComponent, outcome: Result { try GDTFFile(data: Data(contentsOf: url, options: .mappedIfSafe)) })
        }
    }
}

extension View {
    /// Picks .gdtf files, adds them to your fixtures and says how it went.
    func gdtfImporter(isPresented: Binding<Bool>) -> some View { modifier(GDTFImporter(isPresented: isPresented)) }
}

private struct GDTFImporter: ViewModifier {
    @Binding var isPresented: Bool
    @State private var report: Report?

    private struct Report: Identifiable {
        let id = UUID()
        var imports: [GDTFImport]
    }

    /// A zip too, as some downloads get renamed.
    private static let types: [UTType] = [UTType(filenameExtension: "gdtf"), .zip].compactMap { $0 }

    func body(content: Content) -> some View {
        content
            .fileImporter(isPresented: $isPresented, allowedContentTypes: Self.types, allowsMultipleSelection: true) { result in
                Task {
                    switch result {
                    case .success(let urls):
                        let imports = await GDTFImport.read(urls)
                        for case .success(let file) in imports.map(\.outcome) { OwnFixtures.shared.add(file.fixture) }
                        report = Report(imports: imports)
                    case .failure(let error):
                        report = Report(imports: [GDTFImport(file: "Files", outcome: .failure(error))])
                    }
                }
            }
            .sheet(item: $report) { GDTFReport(imports: $0.imports) }
    }
}

/// What came in, and what the file left out.
private struct GDTFReport: View {
    let imports: [GDTFImport]
    @ObservedObject private var own = OwnFixtures.shared
    @State private var editing: Fixture?
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                if let problem = own.problem {
                    Label(problem, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                }
                ForEach(imports) { item in
                    Section(item.file) {
                        switch item.outcome {
                        case .success(let file):
                            let fixture = own.fixtures.first { $0.id == file.fixture.id } ?? file.fixture
                            FixtureRow(fixture: fixture)
                            LabeledContent("DMX modes", value: "\(fixture.modes.count)")
                            ForEach(file.notes, id: \.self) { note in
                                Label(note, systemImage: "info.circle").font(.callout)
                            }
                            Button("Edit Details", systemImage: "pencil") { editing = fixture }
                        case .failure(let error):
                            Label(error.localizedDescription, systemImage: "xmark.octagon.fill").foregroundStyle(.red)
                        }
                    }
                }
            }
            .navigationTitle("Added from GDTF")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
            .sheet(item: $editing) { OwnFixtureEditor(fixture: $0) }
        }
    }
}

/// The details a GDTF file often leaves out. The modes stay as the file has them.
struct OwnFixtureEditor: View {
    @State private var fixture: Fixture
    @State private var watts: Double
    @State private var weight: Double
    @State private var lux: Double
    @State private var angle: Double
    @Environment(\.dismiss) private var dismiss

    init(fixture: Fixture) {
        _fixture = State(initialValue: fixture)
        _watts = State(initialValue: fixture.powerW ?? 0)
        _weight = State(initialValue: fixture.weightKg ?? 0)
        _lux = State(initialValue: fixture.photometry(for: nil)?.luxAt1m ?? 0)
        _angle = State(initialValue: fixture.beam?.angleDeg ?? 0)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    LabeledContent("Maker") { TextField("Maker", text: $fixture.manufacturer).multilineTextAlignment(.trailing) }
                    LabeledContent("Model") { TextField("Model", text: $fixture.model).multilineTextAlignment(.trailing) }
                    LabeledContent("Type") {
                        HStack {
                            TextField("LED Panel", text: Binding(get: { fixture.category ?? "" }, set: { fixture.category = $0.isEmpty ? nil : $0 }))
                                .multilineTextAlignment(.trailing)
                            Menu("Choose a type", systemImage: "chevron.up.chevron.down") {
                                ForEach(CompanionLibrary.shared.categories, id: \.self) { name in
                                    Button(name) { fixture.category = name }
                                }
                            }
                            .labelStyle(.iconOnly)
                        }
                    }
                } footer: {
                    Text("A console looks for the light by its maker and model, so keep those as the GDTF has them if it's on the console too.")
                }
                Section {
                    NumberField(title: "Power", value: $watts, unit: "W", places: 0)
                    NumberField(title: "Weight", value: $weight, unit: "kg", places: 1)
                    NumberField(title: "Beam angle", value: $angle, unit: "°", places: 1)
                    NumberField(title: "Light at 1 m", value: $lux, unit: "lux", places: 0)
                } footer: {
                    Text("Leave any you don't know at 0. The beam and stops tools need the light at 1 metre: multiply a maker's lux figure by the distance in metres, twice.")
                }
            }
            .keyboardDone()
            .navigationTitle("Edit Details")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { save() }
                        .disabled(fixture.model.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
        }
    }

    private func save() {
        func known(_ value: Double) -> Double? { value > 0 ? value : nil }
        fixture.setPower(known(watts))
        fixture.weightKg = known(weight)
        var beam = fixture.beam ?? FixtureBeam()
        beam.angleDeg = known(angle)
        fixture.beam = beam
        var light = fixture.photometry(for: nil) ?? FixturePhotometry(dimmingCurve: .linear)
        light.luxAt1m = known(lux)
        fixture.photometry[Fixture.defaultPhotometryKey] = light
        OwnFixtures.shared.update(fixture)
        dismiss()
    }
}
