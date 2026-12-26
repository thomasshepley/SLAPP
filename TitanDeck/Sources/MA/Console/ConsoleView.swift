import SwiftUI

/// The Console tab: a grandMA3 or grandMA2 worked as if you were stood at it.
/// The console's own screen, with real keys, encoders, playbacks, cues and
/// pools round it. How many show at once depends on the space
/// (`ConsoleLayout`): one on a phone, two halves on an open iPhone Duo, the
/// lot on an iPad.
struct ConsoleView: View {
    @ObservedObject var store: ConsoleStore
    /// Asks for Avolites Titan's patch, for the Showfile Starter's Titan sheet. AppState hands it down.
    var titanPatch: TitanPatchReader?
    @AppStorage("console.panel.leading") private var leading = ConsolePanel.screen
    @AppStorage("console.panel.trailing") private var trailing = ConsolePanel.keys
    @AppStorage("console.showSide") private var showSide = true
    @AppStorage("console.showPlaybacks") private var showPlaybacks = true
    @State private var showingSetup = false
    @State private var showingStarter = false

    var body: some View {
        NavigationStack {
            Group {
                if store.setup.isReady {
                    GeometryReader { proxy in
                        VStack(spacing: 10) {
                            ConsoleLineBar(store: store)
                            layout(width: proxy.size.width - 24)
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 8)
                        .environment(\.consoleArrangement, arrangement(proxy.size))
                    }
                } else {
                    notSetUp
                }
            }
            .background(Color.black)
            .navigationTitle(store.status.show ?? store.kind.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { toolbar }
        }
        .onAppear { store.connectIfSetUp() }
        .sheet(isPresented: $showingSetup) {
            NavigationStack {
                Form { ConsoleSetupSection(store: store) }
                    .navigationTitle("Console")
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItem(placement: .confirmationAction) {
                            Button("Done", systemImage: "checkmark") {
                                showingSetup = false
                                store.connect()
                            }
                        }
                    }
            }
        }
        .fullScreenCover(isPresented: $showingStarter) {
            ShowStarterScreen(store: store, titanPatch: titanPatch)
        }
    }

    private func arrangement(_ size: CGSize) -> ConsoleLayout.Arrangement {
        ConsoleLayout.arrangement(width: size.width, height: size.height)
    }

    private func layout(width: Double) -> some View {
        ConsolePanels(store: store, leading: $leading, trailing: $trailing,
                      showSide: showSide, showPlaybacks: showPlaybacks, width: width)
    }

    private var notSetUp: some View {
        ContentUnavailableView {
            Label("No console yet", systemImage: "slider.horizontal.below.square.and.square.filled")
        } description: {
            Text("Add a grandMA3 or grandMA2, and work it from here as if you were stood at it. Or make a list of fixtures first and have a new grandMA3 show built from it.")
        } actions: {
            Button("Set up a console") { showingSetup = true }
                .buttonStyle(.glassProminent)
            Button("Showfile Starter") { showingStarter = true }
                .buttonStyle(.glass)
        }
    }

    @ToolbarContentBuilder
    private var toolbar: some ToolbarContent {
        ToolbarItem(placement: .topBarLeading) {
            ConsoleStateLabel(state: store.state, kind: store.kind)
        }
        .sharedBackgroundVisibility(.hidden)
        ToolbarItem(placement: .topBarTrailing) {
            Menu("Console", systemImage: "ellipsis") {
                if store.state == .off {
                    Button("Connect", systemImage: "play.fill") { store.connect() }
                        .disabled(!store.setup.isReady)
                } else {
                    Button("Disconnect", systemImage: "xmark.circle") { store.disconnect() }
                }
                Button("Console settings", systemImage: "gearshape") { showingSetup = true }
                Divider()
                Button("Showfile Starter", systemImage: "wand.and.stars") { showingStarter = true }
                Divider()
                Toggle("Keys beside the screen", systemImage: "sidebar.right", isOn: $showSide)
                Toggle("Playbacks along the bottom", systemImage: "rectangle.bottomthird.inset.filled", isOn: $showPlaybacks)
            }
        }
    }
}

extension EnvironmentValues {
    @Entry var consoleArrangement = ConsoleLayout.Arrangement.single
}

/// The panels, laid out for the space.
private struct ConsolePanels: View {
    @ObservedObject var store: ConsoleStore
    @Binding var leading: ConsolePanel
    @Binding var trailing: ConsolePanel
    let showSide: Bool
    let showPlaybacks: Bool
    let width: Double
    @Environment(\.consoleArrangement) private var arrangement

    var body: some View {
        switch arrangement {
        case .single:
            let shown = shownPanel(leading, of: ConsoleLayout.leading(.single))
            VStack(spacing: 10) {
                picker($leading, of: ConsoleLayout.leading(.single), shown: shown)
                panel(shown)
            }
        case .halves:
            let half = (width - ConsoleLayout.foldGap) / 2
            HStack(spacing: ConsoleLayout.foldGap) {
                side($leading, of: ConsoleLayout.leading(.halves)).frame(width: half)
                side($trailing, of: ConsoleLayout.trailing(.halves)).frame(width: half)
            }
        case .desk:
            VStack(spacing: 10) {
                HStack(spacing: 12) {
                    panel(.screen)
                    if showSide {
                        side($trailing, of: ConsoleLayout.trailing(.desk)).frame(width: ConsoleLayout.sideWidth)
                    }
                }
                if showPlaybacks {
                    panel(.playbacks).frame(height: ConsoleLayout.stripHeight)
                }
            }
        }
    }

    private func side(_ choice: Binding<ConsolePanel>, of panels: [ConsolePanel]) -> some View {
        let shown = shownPanel(choice.wrappedValue, of: panels)
        return VStack(spacing: 10) {
            picker(choice, of: panels, shown: shown)
            panel(shown)
        }
    }

    /// The panel chosen, or the first when the one chosen isn't offered here
    /// (it was picked with the Duo folded the other way).
    private func shownPanel(_ choice: ConsolePanel, of panels: [ConsolePanel]) -> ConsolePanel {
        panels.contains(choice) ? choice : (panels.first ?? .keys)
    }

    private func picker(_ choice: Binding<ConsolePanel>, of panels: [ConsolePanel], shown: ConsolePanel) -> some View {
        Picker("Panel", selection: Binding(get: { shown }, set: { choice.wrappedValue = $0 })) {
            ForEach(panels) { panel in
                // Six names don't fit across a phone; the symbols do.
                if panels.count > 4 {
                    Image(systemName: panel.symbol).accessibilityLabel(panel.title).tag(panel)
                } else {
                    Text(panel.title).tag(panel)
                }
            }
        }
        .pickerStyle(.segmented)
        .labelsHidden()
    }

    @ViewBuilder
    private func panel(_ panel: ConsolePanel) -> some View {
        Group {
            switch panel {
            case .screen: ConsoleScreenPanel(store: store)
            case .keys: ConsoleKeysPanel(store: store)
            case .encoders: ConsoleEncodersPanel(store: store)
            case .playbacks: ConsolePlaybacksPanel(store: store)
            case .cues: ConsoleCuesPanel(store: store)
            case .pools: ConsolePoolsPanel(store: store)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onAppear { store.show(panel.parts) }
        .onDisappear { store.hide(panel.parts) }
        .id(panel)
    }
}

/// Connected or not, in a word, with a tap for why.
struct ConsoleStateLabel: View {
    let state: ConsoleLinkState
    let kind: ConsoleKind
    @State private var showingWhy = false

    var body: some View {
        Button { showingWhy = true } label: {
            HStack(spacing: 6) {
                switch state {
                case .connecting: ProgressView().controlSize(.mini)
                default: Circle().fill(colour).frame(width: 10, height: 10)
                }
                Text(kind == .ma3 ? "MA3" : "MA2")
                    .font(.caption.weight(.semibold))
            }
            .padding(.horizontal, 6)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(kind.title): \(words)")
        .popover(isPresented: $showingWhy) {
            Text(words)
                .font(.callout)
                .padding(16)
                .frame(idealWidth: 320)
                .presentationCompactAdaptation(.popover)
        }
    }

    private var words: String {
        switch state {
        case .off: "Not connected."
        case let .connecting(what): what
        case .connected: "Connected."
        case let .failed(why): why
        }
    }

    private var colour: Color {
        switch state {
        case .off: .gray
        case .connecting: .yellow
        case .connected: .green
        case .failed: .red
        }
    }
}

/// A question open on the console's screen, with its own buttons. MA's web
/// remote doesn't show these, so without them there'd be no answering it here.
struct ConsoleQuestion: View {
    let question: String
    let answers: [String]
    let answer: (String) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label(question, systemImage: "questionmark.bubble.fill")
                .font(.callout.weight(.semibold))
                .fixedSize(horizontal: false, vertical: true)
            if answers.isEmpty {
                Text("Answer it on the console's screen.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else {
                ScrollView(.horizontal) {
                    HStack(spacing: 8) {
                        ForEach(Array(answers.enumerated()), id: \.offset) { _, text in
                            Button(text) { answer(text) }
                                .buttonStyle(.bordered)
                                .controlSize(.large)
                        }
                    }
                }
                .scrollIndicators(.hidden)
                .scrollBounceBehavior(.basedOnSize, axes: .horizontal)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .background(.yellow.opacity(0.18), in: .rect(cornerRadius: 14))
    }
}

/// The console's command line as it is now, its last answer, and the modes
/// that are on. A tap types a line on the iPad's keyboard.
struct ConsoleLineBar: View {
    @ObservedObject var store: ConsoleStore
    @State private var typing = false
    @State private var text = ""
    @FocusState private var focused: Bool

    var body: some View {
        VStack(spacing: 6) {
            HStack(spacing: 10) {
                Image(systemName: "terminal")
                    .foregroundStyle(.secondary)
                if typing {
                    TextField("Fixture 1 Thru 10 At 50", text: $text)
                        .font(.body.monospaced())
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .submitLabel(.send)
                        .focused($focused)
                        .onSubmit(sendLine)
                    recent
                    Button("Cancel", systemImage: "xmark.circle.fill") { stopTyping() }
                        .labelStyle(.iconOnly)
                        .foregroundStyle(.secondary)
                } else {
                    Button(action: startTyping) { line }
                        .buttonStyle(.plain)
                        .accessibilityHint("Type a command")
                    modes
                }
            }
            .padding(.horizontal, 14)
            .frame(minHeight: 44)
            .glassEffect(.regular, in: .rect(cornerRadius: 14))
            if let question = store.status.ask {
                ConsoleQuestion(question: question, answers: store.status.answers) { store.answer(question, with: $0) }
            }
            if let why = store.problem ?? stateProblem {
                Label(why, systemImage: "exclamationmark.triangle.fill")
                    .font(.caption)
                    .foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .animation(.snappy, value: store.problem)
        .animation(.snappy, value: store.status.ask)
    }

    private var stateProblem: String? {
        if case let .failed(why) = store.state { return why }
        return nil
    }

    private var line: some View {
        HStack(spacing: 8) {
            if !store.status.line.isEmpty {
                Text(store.status.line)
                    .foregroundStyle(.primary)
            } else if !store.status.last.isEmpty {
                let failed = ConsoleFeedback.isError(store.status.last)
                Text(ConsoleFeedback.words(store.status.last))
                    .foregroundStyle(failed ? .red : .secondary)
            } else {
                Text("Type a command")
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
        }
        .font(.body.monospaced())
        .lineLimit(1)
        .truncationMode(.head)
        .contentShape(.rect)
    }

    @ViewBuilder
    private var modes: some View {
        HStack(spacing: 6) {
            if store.status.selected > 0 {
                Label("\(store.status.selected)", systemImage: "scope")
                    .font(.caption.weight(.semibold).monospacedDigit())
                    .foregroundStyle(.secondary)
                    .accessibilityLabel("\(store.status.selected) fixtures selected")
            }
            mode("Blind", store.status.blind, .blue)
            mode("Preview", store.status.preview, .red)
            mode("High", store.status.highlight, .yellow)
            mode("Solo", store.status.solo, .orange)
        }
        .fixedSize()
    }

    @ViewBuilder
    private func mode(_ name: String, _ on: Bool?, _ colour: Color) -> some View {
        if on == true {
            Text(name)
                .font(.caption2.weight(.bold))
                .padding(.horizontal, 6)
                .padding(.vertical, 3)
                .background(colour.opacity(0.3), in: .capsule)
        }
    }

    private var recent: some View {
        Menu {
            ForEach(store.recentLines, id: \.self) { line in
                Button(line) { store.run(line, remember: true); stopTyping() }
            }
        } label: {
            Image(systemName: "clock.arrow.circlepath")
        }
        .disabled(store.recentLines.isEmpty)
        .accessibilityLabel("Recent commands")
    }

    private func startTyping() {
        typing = true
        focused = true
    }

    private func stopTyping() {
        text = ""
        typing = false
        focused = false
    }

    private func sendLine() {
        store.run(text, remember: true)
        stopTyping()
    }
}
