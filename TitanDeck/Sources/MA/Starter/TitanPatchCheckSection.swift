// MA/Starter/TitanPatchCheckSection.swift
import SwiftUI

/// The Patch Check on the Starter's Titan page: asks for Titan's patch
/// (through whoever AppState handed down), holds it against the plan and
/// says what's different. It only reads, and only when asked. Sections for a
/// Form.
struct TitanPatchCheckSection: View {
    let recipe: ShowRecipe
    let plan: RigPlan
    /// Asks for Titan's patch. Nil where there's nobody to ask (previews).
    let read: TitanPatchReader?
    @Binding var answer: TitanPatchAnswer?

    @State private var isChecking = false

    var body: some View {
        Section {
            status
            Button(answer == nil ? "Check Titan's Patch" : "Check Again", systemImage: "arrow.clockwise") { check() }
                .disabled(read == nil || isChecking)
        } footer: {
            VStack(alignment: .leading, spacing: 6) {
                Text("TitanDeck only reads here: one request to TitanDeck Host on the Titan PC, and nothing is sent to Titan. User numbers, DMX lines and addresses are compared, and channel counts where Titan's list gives them. Names aren't, as Titan's library spells lights its own way.")
                Text("TitanDeck Host gives the newest list it has. With Follow selection via CITP on in the Host's window, Titan shares its patch with the Host. Otherwise it's the newest Fixtures report saved on the PC, which is only as new as when it was saved. \(TitanPatchReading.reportSteps) The Host looks for a new one every 15 seconds, then check again.")
                Text("A fixture the Host can't read a user number or an address for isn't in the list. A report picked by hand in the Host's window is dated when it was picked.")
            }
        }
        if case .patch(let reading)? = answer, !reading.fixtures.isEmpty {
            results(TitanPatchCheck(recipe, plan: plan, patched: reading.fixtures))
        }
    }

    private func check() {
        guard let read, !isChecking else { return }
        isChecking = true
        Task {
            answer = await read()
            isChecking = false
        }
    }

    // MARK: What came back

    @ViewBuilder
    private var status: some View {
        if isChecking {
            HStack(spacing: 8) {
                ProgressView()
                Text("Asking TitanDeck Host for Titan's patch...")
            }
            .foregroundStyle(.secondary)
        } else {
            switch answer {
            case nil:
                let lights = TitanPatchCheck.planned(recipe, plan: plan).count
                Text("Not checked yet. It compares Titan's patch, as TitanDeck Host has it, with this plan's \(lights) light\(lights == 1 ? "" : "s").")
                    .foregroundStyle(.secondary)
            case .noHost?:
                Label("No TitanDeck Host paired", systemImage: "desktopcomputer").font(.headline)
                Text("The check reads Titan's patch through TitanDeck Host, which runs on the Titan PC. Install it there, then pair it in Settings, under TitanDeck Host. The build sheet works without it.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            case .failed(let why)?:
                Label(why, systemImage: "xmark.octagon.fill").foregroundStyle(.red)
            case .patch(let reading)?:
                if reading.fixtures.isEmpty {
                    caution(reading.problem.map { "TitanDeck Host says: \($0)" } ?? "TitanDeck Host has no patch from Titan yet.")
                } else {
                    summary(TitanPatchCheck(recipe, plan: plan, patched: reading.fixtures), reading)
                }
            }
        }
    }

    @ViewBuilder
    private func summary(_ check: TitanPatchCheck, _ reading: TitanPatchReading) -> some View {
        Label(check.verdict, systemImage: check.isMatch ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
            .font(.headline)
            .foregroundStyle(check.isMatch ? .green : .orange)
        Text(source(reading)).font(.callout).foregroundStyle(.secondary)
        if let note = check.shiftNote { caution(note) }
        if let problem = reading.problem { caution("TitanDeck Host says: \(problem)") }
        if !plan.problems.isEmpty {
            caution("The plan has problems of its own (see Build). Lights it couldn't place aren't checked, and where two lights share a fixture ID only one of them is.")
        }
        let unsized = check.items.filter { ($0.kind == .matched || $0.kind == .number) && $0.patched?.channels == nil }.count
        if unsized > 0 {
            caution("Titan's list gives no channel count for \(unsized == 1 ? "1 light that is at its planned address" : "\(unsized) lights that are at their planned addresses"), so \(unsized == 1 ? "its mode wasn't" : "their modes weren't") checked.")
        }
    }

    private func caution(_ text: String) -> some View {
        Label(text, systemImage: "exclamationmark.triangle.fill").font(.callout).foregroundStyle(.orange)
    }

    /// "396 fixtures in Titan's list. TitanDeck Host had it from: Patch.csv. Dated 26 Dec 2026 at 14:03 by the PC's clock."
    private func source(_ reading: TitanPatchReading) -> String {
        let count = "\(reading.fixtures.count) fixture\(reading.fixtures.count == 1 ? "" : "s") in Titan's list."
        let from = reading.source.map { " TitanDeck Host had it from: \($0)." } ?? ""
        let dated = reading.written.map { " Dated \($0.formatted(date: .abbreviated, time: .shortened)) by the PC's clock." } ?? ""
        return count + from + dated
    }

    // MARK: What's different

    @ViewBuilder
    private func results(_ check: TitanPatchCheck) -> some View {
        ForEach(TitanPatchCheck.Kind.allCases.filter { $0 != .matched && check.count($0) > 0 }, id: \.self) { kind in
            Section {
                ForEach(check.lines(kind)) { line in
                    Label {
                        Text(line.text).font(.callout).textSelection(.enabled)
                    } icon: {
                        Image(systemName: kind == .extra ? "plus.circle" : "exclamationmark.triangle.fill")
                            .foregroundStyle(kind == .extra ? Color.secondary : Color.orange)
                    }
                }
            } header: {
                Text("\(kind.title) (\(check.count(kind)))")
            } footer: {
                if let hint = kind.hint { Text(hint) }
            }
        }
        if !check.clashes.isEmpty {
            Section("Worth a look") {
                ForEach(check.clashes, id: \.self) { Label($0, systemImage: "info.circle").font(.callout) }
            }
        }
        if check.count(.matched) > 0 {
            Section {
                DisclosureGroup("\(TitanPatchCheck.Kind.matched.title) (\(check.count(.matched)))") {
                    ForEach(check.lines(.matched)) { line in
                        Label {
                            Text(line.text).font(.callout).textSelection(.enabled)
                        } icon: {
                            Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
                        }
                    }
                }
            }
        }
    }
}
