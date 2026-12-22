import SwiftUI

/// Which console, where it is, and what to switch on there.
struct ConsoleSetupSection: View {
    @ObservedObject var store: ConsoleStore
    @State private var password = ""

    var body: some View {
        Section {
            Picker("Console", selection: $store.kind) {
                ForEach(ConsoleKind.allCases) { Text($0.title).tag($0) }
            }
            .pickerStyle(.segmented)
            field("Address", "e.g. 192.168.0.4", text: $store.setup.host, keyboard: .numbersAndPunctuation)
            field("User", store.kind == .ma3 ? "Remote" : "remote", text: $store.setup.user)
            LabeledContent("Password") {
                SecureField(store.password.isEmpty ? "None" : "Saved in the Keychain", text: $password)
                    .multilineTextAlignment(.trailing)
                    .onSubmit(savePassword)
            }
            HStack {
                Button("Connect") {
                    savePassword()
                    store.connect()
                }
                .disabled(!store.setup.isReady)
                Spacer()
                ConsoleStateLabel(state: store.state, kind: store.kind)
            }
            if case let .failed(why) = store.state {
                Label(why, systemImage: "exclamationmark.triangle.fill")
                    .font(.callout)
                    .foregroundStyle(.orange)
            }
        } header: {
            Text("Console")
        } footer: {
            Text(store.kind == .ma3
                 ? "The user is for the console's own screen (its web remote). Leave it empty for the Remote user every new show has. Admin and Guest can't log in to it."
                 : "A user on the console with the rights you need. New shows have one called remote, password remote.")
        }
        .onDisappear(perform: savePassword)

        switch store.kind {
        case .ma3: ma3Help
        case .ma2: ma2Help
        }
    }

    private var ma3Help: some View {
        Group {
            Section {
                step(1, "**Menu > In & Out > OSC**: turn on **Enable Input**, then add a line (New OSC Data) with **Port 8000**, and both **Receive** and **Receive Command** set to **Yes**.")
                step(2, "**Menu > Network > Web Remote**: turn it on. This is the console's screen in the app.")
                step(3, "On a computer running onPC, let grandMA3 through its firewall when it asks.")
            } header: {
                Text("On the grandMA3, once per show")
            } footer: {
                Text("The OSC line is saved in the show file, so a new show needs it again. While it's connected, TitanDeck keeps a Quickey in the show to press the console's keys with, and a second one on a page of its own for the MA key. They use the first free numbers from 9001.")
            }
            Section {
                LabeledContent("OSC port") {
                    TextField("8000", value: $store.setup.oscPort, format: .number.grouping(.never))
                        .keyboardType(.numberPad)
                        .multilineTextAlignment(.trailing)
                }
                field("OSC prefix", "Automatic", text: $store.setup.oscPrefix)
            } header: {
                Text("Only if yours is different")
            } footer: {
                Text("Left automatic, TitanDeck tries gma3 and no prefix.")
            }
        }
    }

    private var ma2Help: some View {
        Section {
            step(1, "**Setup > Console > Global Settings > Remotes**: set to **Login Enabled**.")
            step(2, "**Telnet** there set to **Login Enabled** too. It's the fallback for commands if the web remote is busy.")
        } header: {
            Text("On the grandMA2")
        }
    }

    private func step(_ number: Int, _ text: LocalizedStringKey) -> some View {
        Label { Text(text).font(.callout) } icon: { Image(systemName: "\(number).circle.fill") }
    }

    private func field(_ title: String, _ prompt: String, text: Binding<String>, keyboard: UIKeyboardType = .default) -> some View {
        LabeledContent(title) {
            TextField(prompt, text: text)
                .keyboardType(keyboard)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .multilineTextAlignment(.trailing)
        }
    }

    private func savePassword() {
        guard !password.isEmpty else { return }
        store.password = password
        password = ""
    }
}
