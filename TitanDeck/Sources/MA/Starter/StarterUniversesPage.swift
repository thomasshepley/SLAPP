// MA/Starter/StarterUniversesPage.swift
import SwiftUI

/// Every universe: how full it is, and how it gets to the lights. A show
/// with bands lists them band by band.
struct StarterUniversesPage: View {
    @Binding var recipe: ShowRecipe
    let plan: RigPlan
    @State private var confirmLayout = false

    var body: some View {
        Form {
            ForEach(recipe.bands) { band in
                Section {
                    NavigationLink {
                        BandEditor(recipe: $recipe, id: band.id)
                    } label: {
                        Label {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Universes \(band.span)")
                                Text(band.detail).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                            }
                        } icon: {
                            Image(systemName: "slider.horizontal.3")
                        }
                    }
                    ForEach(plan.universes.filter { $0.band?.id == band.id }) { row($0) }
                } header: {
                    Text(band.title)
                }
            }
            Section {
                let loose = plan.universes.filter { $0.band == nil }
                ForEach(loose) { use in
                    row(use).deleteDisabled(use.fixtures > 0)
                }
                .onDelete { offsets in
                    let numbers = Set(offsets.map { loose[$0].number })
                    recipe.universes.removeAll { numbers.contains($0.number) }
                }
                Button("Add a Universe", systemImage: "plus") { addUniverse() }
                    .disabled(nextLoose == nil)
                Button("Add a Band", systemImage: "rectangle.stack.badge.plus") { addBand() }
                    .disabled(nextLoose == nil)
                if recipe.bands.isEmpty {
                    Button("Use the TV & Film Universes", systemImage: "video") { confirmLayout = true }
                }
            } header: {
                if !recipe.bands.isEmpty { Text("Other universes") }
            } footer: {
                Text(recipe.bands.isEmpty
                     ? "Tap one to choose wired or wireless and how it leaves the console. Only universes with lights on are set up. A band is a run of universes that all go the same way, and its universes are set up whether there are lights on them or not."
                     : "Every universe of a band is set up on the console, lights on it or not. Lights that fill one carry on in the same band and never leave it.")
            }
            Section {
                Menu("Set Them All", systemImage: "arrow.triangle.branch") {
                    ForEach(RigUniverse.Output.networks) { output in
                        Button(output == .none ? "No network" : output.title) { setAll(output) }
                    }
                }
                Toggle("Start sending when it's built", isOn: $recipe.sendsDMX)
            } header: {
                Text("DMX output")
            } footer: {
                Text(recipe.sendsDMX
                     ? "The console switches its sACN and Art-Net output on at the end. Only use this on the show's own network."
                     : "The sACN and Art-Net lines are added to the console's menus, switched off. Turn them on there when you're on the show's network. Its own DMX sockets send as soon as they're set.")
            }
            let issues = plan.issues.filter { $0.universe != nil || $0.row == nil }
            if !issues.isEmpty {
                Section("Worth a look") {
                    ForEach(issues) { IssueRow(issue: $0) }
                }
            }
        }
        .confirmationDialog("Use the TV & Film universes?", isPresented: $confirmLayout, titleVisibility: .visible) {
            Button("Use Them") {
                recipe.setBands(RigBand.tvAndFilm)
            }
        } message: {
            Text("Universes 1-6 go out of the console's DMX sockets and sACN, 7-10 on sACN, and 11-17 are wireless on sACN. Universes 1 to 17 here are changed to match. Your lights keep their universe, but a row that ran on into the next universe now stays inside its band, so check the fixture list afterwards.")
        }
    }

    private func row(_ use: RigPlan.UniverseUse) -> some View {
        NavigationLink {
            UniverseEditor(recipe: $recipe, number: use.number)
        } label: {
            label(use)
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
                if use.fixtures > 0 { UniverseStrip(number: use.number, recipe: recipe, plan: plan) }
                Text(([settings.link.title, settings.outputTitle] + (settings.box.isEmpty ? [] : [settings.box])).joined(separator: " · "))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        }
    }

    /// The first universe past everything that's in no band.
    private var nextLoose: Int? {
        var number = (plan.universes.map(\.number).max() ?? 0) + 1
        while number <= RigPlan.universeCount, recipe.band(of: number) != nil { number += 1 }
        return number <= RigPlan.universeCount ? number : nil
    }

    private func addUniverse() {
        guard let number = nextLoose else { return }
        recipe.ensureUniverse(number, like: plan.universes.last { $0.band == nil }?.settings)
    }

    private func addBand() {
        guard let number = nextLoose else { return }
        recipe.setBands(recipe.bands + [RigBand(name: recipe.newBandName, first: number, last: number)])
    }

    private func setAll(_ output: RigUniverse.Output) {
        // The ones a row has run on to become the show's own.
        recipe.adopt(plan)
        recipe.fillBands()
        for index in recipe.universes.indices {
            recipe.universes[index].network = output
            recipe.universes[index].outputNumber = nil
        }
        for index in recipe.bands.indices { recipe.bands[index].output = output }
    }
}

// MARK: One band

private struct BandEditor: View {
    @Binding var recipe: ShowRecipe
    let id: UUID
    /// What's on screen. It's put into the show on the way out, so a number
    /// half typed never moves any universes.
    @State private var draft: RigBand
    @Environment(\.dismiss) private var dismiss

    init(recipe: Binding<ShowRecipe>, id: UUID) {
        _recipe = recipe
        self.id = id
        _draft = State(initialValue: recipe.wrappedValue.bands.first { $0.id == id } ?? RigBand())
    }

    /// Changing the band changes its universes with it.
    private func keep() {
        guard let index = recipe.bands.firstIndex(where: { $0.id == id }), recipe.bands[index] != draft else { return }
        var bands = recipe.bands
        bands[index] = draft
        recipe.setBands(bands)
    }

    var body: some View {
        let now = draft
        let band = $draft
        let plan = RigPlan(recipe)
        // What it will hold once it's saved, so the three rows below agree.
        let inIt = plan.universes.filter { now.range.contains($0.number) }
        Form {
            Section {
                LabeledContent("Name") {
                    TextField("Wired sACN", text: band.name).multilineTextAlignment(.trailing)
                }
                WholeField(title: "First universe", value: band.first, range: 1 ... RigPlan.universeCount, steps: true)
                WholeField(title: "Last universe", value: band.last, range: 1 ... RigPlan.universeCount, steps: true)
                if now.last < now.first {
                    IssueRow(issue: RigPlan.Issue(kind: .problem, text: "The last universe can't come before the first."))
                } else if let other = recipe.clash(of: now) {
                    IssueRow(issue: RigPlan.Issue(kind: .problem, text: "\(other.title) already has some of these universes (\(other.span))."))
                }
            } footer: {
                Text("Its universes are named after it on the console, and its lights get a group of their own when that's not simply all the wired or all the wireless. Universes it takes in are set up its way when you go back.")
            }
            Section {
                Picker("To the lights by", selection: band.link) {
                    ForEach(RigUniverse.Link.allCases) { link in
                        Label(link.title, systemImage: link.symbol).tag(link)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                LabeledContent(now.link == .wireless ? "Transmitters" : "Nodes") {
                    TextField(now.link == .wireless ? "CRMX transmitter" : "Optional", text: band.box).multilineTextAlignment(.trailing)
                }
            } header: {
                Text("To the lights by")
            }
            Section {
                Toggle("Console's DMX sockets", isOn: band.socket)
                Picker("Over the network", selection: band.output) {
                    ForEach(RigUniverse.Output.networks) { Text($0.title).tag($0) }
                }
            } header: {
                Text("Leaves the console by")
            } footer: {
                Text(now.socket
                     ? "The console's DMX sockets are given these universes in order, A first. A socket whose universe has lights on it is never taken, and the build says which universes didn't get one."
                     : "Both can be on: the same universe out of a socket on the back and on the network.")
            }
            Section("In it") {
                LabeledContent("Universes", value: "\(now.count)")
                LabeledContent("Lights", value: "\(inIt.reduce(0) { $0 + $1.fixtures })")
                LabeledContent("Channels", value: "\(inIt.reduce(0) { $0 + $1.channels }) of \(now.count * 512)")
            }
            Section {
                Button("Remove This Band", systemImage: "trash", role: .destructive) {
                    dismiss()
                    recipe.setBands(recipe.bands.filter { $0.id != id })
                }
            } footer: {
                Text("Its universes stay as they are.")
            }
        }
        .keyboardDone()
        .navigationTitle(now.title)
        .navigationBarTitleDisplayMode(.inline)
        .onDisappear { keep() }
    }
}

// MARK: One universe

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
                    TextField(recipe.band(of: number)?.title ?? "Optional", text: universe.name).multilineTextAlignment(.trailing)
                }
                LabeledContent(settings.link == .wireless ? "Transmitter" : "Node or port") {
                    TextField(settings.link == .wireless ? "CRMX TX 1" : "Optional", text: universe.box).multilineTextAlignment(.trailing)
                }
            } header: {
                Text("To the lights by")
            } footer: {
                VStack(alignment: .leading, spacing: 6) {
                    if let band = recipe.band(of: number) {
                        Text("Part of \(band.title). Change the band to change all of its universes at once.")
                    }
                    Text(settings.link == .wireless
                         ? "This universe feeds one transmitter (CRMX, LumenRadio), and every light on it is linked to that transmitter. Its lights get their own group, so you can check the radio side in one go."
                         : "A cable from a node, or from a DMX socket on the console.")
                }
            }
            Section {
                Toggle("Console's DMX socket", isOn: universe.onSocket)
                Picker("Over the network", selection: Binding(get: { settings.network }, set: { new in
                    var changed = universe.wrappedValue
                    changed.network = new
                    changed.outputNumber = nil
                    universe.wrappedValue = changed
                })) {
                    ForEach(RigUniverse.Output.networks) { Text($0.title).tag($0) }
                }
                if settings.output.isNetwork {
                    WholeField(title: "\(settings.output.title) universe", value: Binding(
                        get: { universe.wrappedValue.goesOutAs },
                        set: { universe.wrappedValue.outputNumber = $0 }), range: RigUniverse.range(of: settings.output), steps: true)
                        .id(settings.output)
                }
                LabeledContent("Goes out as", value: settings.outputTitle)
            } header: {
                Text("Leaves the console by")
            } footer: {
                VStack(alignment: .leading, spacing: 6) {
                    if settings.onSocket { Text("It's given one of the console's DMX sockets. A socket whose universe has lights on it is never taken.") }
                    switch settings.network {
                    case .sacn: Text("A multicast sACN line is added for it.")
                    case .artnet: Text("Art-Net counts from 0, so universe 1 is usually Art-Net 0. In brackets: net, sub-net, universe. It's sent as broadcast.")
                    default: if !settings.onSocket { Text(recipe.band(of: number) == nil ? "Nothing's changed for this universe." : "No output is set up for this universe. The console still names it: after its band, unless it has a name of its own.") }
                    }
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
