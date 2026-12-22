// MA/Starter/StarterUniversesPage.swift
import SwiftUI

/// Every universe: how full it is, and how it gets to the lights.
struct StarterUniversesPage: View {
    @Binding var recipe: ShowRecipe
    let plan: RigPlan

    var body: some View {
        Form {
            Section {
                ForEach(plan.universes) { use in
                    NavigationLink {
                        UniverseEditor(recipe: $recipe, number: use.number)
                    } label: {
                        label(use)
                    }
                    .deleteDisabled(use.fixtures > 0)
                }
                .onDelete { offsets in
                    let numbers = Set(offsets.map { plan.universes[$0].number })
                    recipe.universes.removeAll { numbers.contains($0.number) }
                }
                Button("Add a Universe", systemImage: "plus") {
                    recipe.ensureUniverse((plan.universes.map(\.number).max() ?? 0) + 1)
                }
                .disabled((plan.universes.map(\.number).max() ?? 0) >= RigPlan.universeCount)
            } footer: {
                Text("Tap one to choose copper or wireless and how it leaves the console. Only universes with lights on are set up.")
            }
            Section {
                Menu("Set Them All", systemImage: "arrow.triangle.branch") {
                    ForEach(RigUniverse.Output.allCases) { output in
                        Button(output.title) { setAll(output) }
                    }
                }
                Toggle("Start sending when it's built", isOn: $recipe.sendsDMX)
            } header: {
                Text("DMX output")
            } footer: {
                Text(recipe.sendsDMX
                     ? "The console switches its sACN and Art-Net output on at the end. Only use this on the show's own network."
                     : "The sACN and Art-Net lines are added to the console's menus, switched off. Turn them on there when you're on the show's network.")
            }
            let issues = plan.issues.filter { $0.universe != nil }
            if !issues.isEmpty {
                Section("Worth a look") {
                    ForEach(issues) { IssueRow(issue: $0) }
                }
            }
        }
    }

    private func label(_ use: RigPlan.UniverseUse) -> some View {
        let settings = use.settings
        return HStack(spacing: 12) {
            ToolIcon(symbol: settings.link.symbol, tint: settings.link == .wireless ? .cyan : .blue, size: 34)
            VStack(alignment: .leading, spacing: 4) {
                HStack(alignment: .firstTextBaseline) {
                    Text(settings.name.isEmpty ? "Universe \(use.number)" : "\(use.number) \(settings.name)").font(.body.weight(.medium))
                    Spacer(minLength: 8)
                    Text(use.fixtures == 0 ? "Empty" : "\(use.channels) of 512")
                        .font(.callout.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
                UniverseStrip(number: use.number, recipe: recipe, plan: plan)
                Text(([settings.link.title, settings.outputTitle] + (settings.box.isEmpty ? [] : [settings.box])).joined(separator: " · "))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        }
    }

    private func setAll(_ output: RigUniverse.Output) {
        // The ones a row has run on to become the show's own.
        recipe.adopt(plan)
        for index in recipe.universes.indices {
            recipe.universes[index].output = output
            recipe.universes[index].outputNumber = nil
        }
    }
}

private struct UniverseEditor: View {
    @Binding var recipe: ShowRecipe
    let number: Int

    /// Changing one a row has run on to makes it the show's own.
    private var universe: Binding<RigUniverse> {
        Binding(get: {
            recipe.universe(number) ?? RigPlan(recipe).universes.first { $0.number == number }?.settings ?? RigUniverse(number: number)
        }, set: { new in
            if let index = recipe.universes.firstIndex(where: { $0.number == number }) {
                recipe.universes[index] = new
            } else {
                recipe.universes.append(new)
                recipe.universes.sort { $0.number < $1.number }
            }
        })
    }

    var body: some View {
        let settings = universe.wrappedValue
        let plan = RigPlan(recipe)
        Form {
            Section {
                Picker("To the lights by", selection: universe.link) {
                    ForEach(RigUniverse.Link.allCases) { link in
                        Label(link.title, systemImage: link.symbol).tag(link)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                LabeledContent("Name") {
                    TextField("Optional", text: universe.name).multilineTextAlignment(.trailing)
                }
                LabeledContent(settings.link == .wireless ? "Transmitter" : "Node or port") {
                    TextField(settings.link == .wireless ? "CRMX TX 1" : "Optional", text: universe.box).multilineTextAlignment(.trailing)
                }
            } header: {
                Text("To the lights by")
            } footer: {
                Text(settings.link == .wireless
                     ? "This universe feeds one transmitter (CRMX, LumenRadio), and every light on it is linked to that transmitter. Its lights get their own group, so you can check the radio side in one go."
                     : "A cable from a node, or from a DMX port on the console.")
            }
            Section {
                Picker("Leaves the console as", selection: Binding(get: { settings.output }, set: { new in
                    var changed = universe.wrappedValue
                    changed.output = new
                    changed.outputNumber = nil
                    universe.wrappedValue = changed
                })) {
                    ForEach(RigUniverse.Output.allCases) { Text($0.title).tag($0) }
                }
                if settings.output.isNetwork {
                    WholeField(title: "\(settings.output.title) universe", value: Binding(
                        get: { universe.wrappedValue.goesOutAs },
                        set: { universe.wrappedValue.outputNumber = $0 }), range: RigUniverse.range(of: settings.output), steps: true)
                        .id(settings.output)
                    LabeledContent("Goes out as", value: settings.outputTitle)
                }
            } footer: {
                switch settings.output {
                case .sacn: Text("A multicast sACN line is added for it.")
                case .artnet: Text("Art-Net counts from 0, so universe 1 is usually Art-Net 0. In brackets: net, sub-net, universe. It's sent as broadcast.")
                case .port: Text("Set which port it comes out of on the console, in Menu, Output Configuration.")
                case .none: Text("Nothing's changed for this universe.")
                }
            }
            if let use = plan.universes.first(where: { $0.number == number }) {
                Section("On it") {
                    UniverseStrip(number: number, recipe: recipe, plan: plan)
                    LabeledContent("Channels", value: "\(use.channels) of 512")
                    LabeledContent("Lights", value: "\(use.fixtures)")
                    ForEach(plan.issues.filter { $0.universe == number }) { IssueRow(issue: $0) }
                }
            }
        }
        .keyboardDone()
        .navigationTitle("Universe \(number)")
        .navigationBarTitleDisplayMode(.inline)
    }
}
