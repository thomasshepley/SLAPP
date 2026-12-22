// Settings/DeskRoutesSection.swift
import SwiftUI

/// Settings > Desk > Find the best way in (Test mode): tests each way a
/// keypad line can get to the desk's own command line by selecting a fixture
/// on the desk, and picks the one to use. TitanDeck Host does it and keeps
/// the choice, so it's the same for every device paired with that PC.
struct DeskRoutesSection: View {
    @ObservedObject var store: DeskRoutesStore
    @ObservedObject var host: HostStore
    @State private var fixture: Int?
    @State private var confirmTest = false

    var body: some View {
        Section {
            if !host.isPaired {
                Text("Pair with TitanDeck Host first.").foregroundStyle(.secondary)
            } else if store.needsNewerHost {
                Text("TitanDeck Host on the PC is too old for this. Update it from its own window.").foregroundStyle(.secondary)
            } else if let routes = store.routes {
                ForEach(routes.routes) { route in
                    row(route, routes: routes)
                }
                LabeledContent("Fixture to select") {
                    TextField(routes.fixture.map { "\($0)" } ?? "Number", value: $fixture, format: .number.grouping(.never))
                        .keyboardType(.numberPad)
                        .multilineTextAlignment(.trailing)
                        .frame(maxWidth: 120)
                }
                Button {
                    confirmTest = true
                } label: {
                    if store.testing != nil {
                        HStack { ProgressView(); Text("Testing...") }
                    } else {
                        Label("Find the best way in", systemImage: "point.topleft.down.to.point.bottomright.curvepath")
                    }
                }
                .disabled(store.testing != nil || routes.cantWatch != nil)
                .confirmationDialog("Test the ways in to the desk?", isPresented: $confirmTest, titleVisibility: .visible) {
                    Button("Test") { Task { await store.findBestWay(fixture: fixture) } }
                    Button("Cancel", role: .cancel) {}
                } message: {
                    Text("Each way selects a fixture on the desk, so the desk's selection changes. No levels are set. If one doesn't get there, Exit is pressed to tidy up. Leave the desk alone while it runs: a few seconds each.")
                }
                if let cantWatch = routes.cantWatch {
                    Text(cantWatch).font(.callout).foregroundStyle(.orange)
                    Button("Check Again") { Task { await store.refresh() } }
                }
                NavigationLink {
                    TeachTitanView(store: store)
                } label: {
                    Label {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Teach Titan the keys")
                            Text(DeskRoutesText.progress(routes.keys)).font(.caption).foregroundStyle(.secondary)
                        }
                    } icon: {
                        Image(systemName: "graduationcap")
                    }
                }
                .disabled(store.testing != nil)
            } else if store.problem == nil {
                ProgressView()
            }
            if let problem = store.problem {
                Text(problem).font(.callout).foregroundStyle(.orange)
            }
        } header: {
            Text("Ways in to the desk (experimental)")
        } footer: {
            Text("How the deck's keypad lines get to the desk's own command line. The test sends \"fixture number, Enter\" each way and watches the desk's real selection over CITP, so it knows which ones truly get there. A new way can only be used once it has worked on this PC, and one that later fails its test goes back to Typing. Whichever is used, a line goes whole or the deck says it failed: it's never sent again another way.")
        }
        .task(id: host.isPaired) { await store.refresh() }
    }

    private func row(_ route: HostDeskRoutes.Route, routes: HostDeskRoutes) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(route.name).font(.headline)
                Spacer()
                if store.testing == route.id {
                    ProgressView()
                } else if routes.chosen == route.id {
                    Label("In use", systemImage: "checkmark.circle.fill")
                        .font(.callout)
                        .foregroundStyle(.green)
                } else if route.canUse {
                    Button("Use This One") { Task { await store.choose(route.id) } }
                        .buttonStyle(.bordered)
                        .disabled(store.testing != nil)
                }
            }
            Text(DeskRoutesText.about(route.id)).font(.caption).foregroundStyle(.secondary)
            if let why = store.notTried[route.id] {
                Text("Not tested: \(why)").font(.callout).foregroundStyle(.orange)
            } else if let test = route.test {
                Text(DeskRoutesText.title(test) + (DeskRoutesText.quickest(routes) == route.id ? " (the quickest)" : ""))
                    .font(.callout)
                    .foregroundStyle(colour(DeskRoutesText.verdict(test)))
                if DeskRoutesText.verdict(test) != .worked {
                    Text(test.message).font(.caption).foregroundStyle(.secondary)
                }
            }
            if let notReady = route.notReady {
                Text(notReady).font(.callout).foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 2)
    }

    private func colour(_ verdict: DeskRoutesText.Verdict) -> Color {
        switch verdict {
        case .worked: .green
        case .missed: .red
        case .cantTell: .secondary
        }
    }
}

/// Steps through the desk's keys one at a time, so Titan's Triggers window
/// learns which sACN address presses each. Titan's own button names, from
/// its manual (Running the show > External triggering).
struct TeachTitanView: View {
    @ObservedObject var store: DeskRoutesStore
    @State private var current = ""
    @State private var universe: Int?

    var body: some View {
        Form {
            if let routes = store.routes {
                Section {
                    steps(DeskRoutesText.setUpSteps)
                } header: {
                    Text("First, once")
                } footer: {
                    Text("Titan then presses its own keys when TitanDeck Host sends sACN on universe \(routes.universe). Another Titan on the same network with these triggers in its show would press its keys too, so only teach the one you're using.")
                }
                if let key = routes.keys.first(where: { $0.key == current }) {
                    keySection(key, routes: routes)
                }
                Section("Keys") {
                    ForEach(routes.keys) { key in
                        keyRow(key)
                    }
                }
                universeSection(routes)
            } else {
                Text(store.problem ?? "TitanDeck Host isn't answering.").foregroundStyle(.secondary)
            }
        }
        .navigationTitle("Teach Titan the keys")
        .onAppear {
            if current.isEmpty, let keys = store.routes?.keys {
                current = DeskRoutesText.nextToTeach(keys)?.key ?? keys.first?.key ?? ""
            }
        }
    }

    private func keySection(_ key: HostDeskRoutes.Key, routes: HostDeskRoutes) -> some View {
        Section {
            steps(DeskRoutesText.steps(for: key, universe: routes.universe))
            Button {
                Task { await store.send(key.key) }
            } label: {
                if store.sending {
                    HStack { ProgressView(); Text("Sending...") }
                } else {
                    Label("Send", systemImage: "dot.radiowaves.left.and.right")
                }
            }
            .disabled(store.sending)
            Button("Titan Has It", systemImage: "checkmark") {
                Task {
                    await store.setTaught(key.key, true)
                    if let keys = store.routes?.keys { current = DeskRoutesText.next(after: key.key, in: keys) }
                }
            }
            .disabled(store.sending)
            if let problem = store.problem {
                Text(problem).font(.callout).foregroundStyle(.orange)
            }
        } header: {
            Text("Key: \(DeskRoutesText.name(key))")
        } footer: {
            Text(DeskRoutesText.progress(routes.keys) + ". Only say Titan has a key when its trigger is in the list on the right of the Triggers window: a line with a key Titan hasn't got is typed instead.")
        }
    }

    private func keyRow(_ key: HostDeskRoutes.Key) -> some View {
        Button {
            current = key.key
        } label: {
            HStack {
                Image(systemName: key.taught ? "checkmark.circle.fill" : "circle")
                    .foregroundStyle(key.taught ? .green : .secondary)
                Text(DeskRoutesText.name(key))
                    .fontWeight(key.key == current ? .semibold : .regular)
                    .foregroundStyle(.primary)
                Spacer()
                Text("Address \(key.address)")
                    .font(.callout.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
        }
        .swipeActions {
            if key.taught {
                Button("Not Taught", role: .destructive) { Task { await store.setTaught(key.key, false) } }
            }
        }
    }

    private func universeSection(_ routes: HostDeskRoutes) -> some View {
        Section {
            LabeledContent("sACN universe") {
                TextField("\(routes.universe)", value: $universe, format: .number.grouping(.never))
                    .keyboardType(.numberPad)
                    .multilineTextAlignment(.trailing)
                    .frame(maxWidth: 120)
            }
            Button("Change Universe", role: .destructive) {
                guard let new = universe else { return }
                Task {
                    await store.setUniverse(new)
                    if let keys = store.routes?.keys { current = DeskRoutesText.nextToTeach(keys)?.key ?? current }
                }
            }
            .disabled(universe.map { !DeskRoutesText.isUniverse($0) || $0 == routes.universe } ?? true)
        } header: {
            Text("Universe")
        } footer: {
            Text("Leave it at \(routes.universe) unless something else uses that universe. It must have no lights on it: TitanDeck Host refuses one in Titan's patch. Changing it means teaching Titan every key again.")
        }
    }

    private func steps(_ steps: [String]) -> some View {
        ForEach(Array(steps.enumerated()), id: \.offset) { number, step in
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text("\(number + 1)")
                    .font(.callout.monospacedDigit().bold())
                    .foregroundStyle(.secondary)
                Text(step)
            }
        }
    }
}
