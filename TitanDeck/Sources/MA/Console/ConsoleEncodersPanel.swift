import SwiftUI

/// The console's encoders: its banks and pages, and a wheel for each
/// attribute on the one showing. The console's own encoder bar follows.
struct ConsoleEncodersPanel: View {
    @ObservedObject var store: ConsoleStore
    @AppStorage("console.encoders.fine") private var fine = false

    var body: some View {
        VStack(spacing: 10) {
            banks
            if let why = store.encoders.why {
                note(why)
            } else if store.encoders.slots.isEmpty {
                note(store.state.isConnected ? "No attributes on this page." : "Connect to the console to see its encoders.")
            } else {
                wheels
            }
        }
        .frame(maxHeight: .infinity, alignment: .top)
    }

    private func note(_ text: String) -> some View {
        Text(text)
            .font(.callout)
            .foregroundStyle(.secondary)
            .multilineTextAlignment(.center)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var current: ConsoleEncoders.Bank? {
        store.encoders.banks.first { $0.n == store.encoders.bank }
    }

    private var banks: some View {
        VStack(spacing: 8) {
            ScrollView(.horizontal) {
                HStack(spacing: 8) {
                    ForEach(store.encoders.banks) { bank in
                        chip(bank.name, on: bank.n == store.encoders.bank) {
                            store.send(.encoderBank(bank: bank.n, page: 1))
                        }
                    }
                }
            }
            .scrollIndicators(.hidden)
            HStack(spacing: 8) {
                if let pages = current?.pages, pages > 1 {
                    ForEach(1 ... pages, id: \.self) { page in
                        chip("\(page)", on: page == store.encoders.page) {
                            store.send(.encoderBank(bank: store.encoders.bank, page: page))
                        }
                        .accessibilityLabel("Page \(page)")
                    }
                }
                Spacer(minLength: 0)
                Toggle("Fine", isOn: $fine)
                    .toggleStyle(.button)
                    .buttonStyle(.glass)
                    .font(.caption.weight(.semibold))
            }
        }
    }

    @ViewBuilder
    private func chip(_ title: String, on: Bool, action: @escaping () -> Void) -> some View {
        let label = Text(title).font(.caption.weight(.semibold))
        if on {
            Button(action: action) { label }.buttonStyle(.glassProminent)
        } else {
            Button(action: action) { label }.buttonStyle(.glass)
        }
    }

    private var wheels: some View {
        GeometryReader { proxy in
            let slots = store.encoders.slots
            let hasPad = has("Pan") && has("Tilt")
            let pad = hasPad ? min(proxy.size.height * 0.42, 240) : 0
            let space = proxy.size.height - pad - (hasPad ? 10 : 0) - Double(slots.count - 1) * 8
            let height = min(max(space / Double(max(slots.count, 1)), 54), 92)
            ScrollView {
                VStack(spacing: 8) {
                    if hasPad {
                        ConsolePositionPad { x, y in
                            if x != 0 { turn("Pan", Double(x)) }
                            if y != 0 { turn("Tilt", Double(y)) }
                        }
                        .frame(height: pad)
                    }
                    ForEach(slots) { slot in
                        if let attribute = slot.attribute {
                            ConsoleWheel(slot: slot) { turn(attribute, Double($0)) }
                                .frame(height: height)
                                .contextMenu {
                                    Button("Default") { store.run(ConsoleCommands.attributeDefault(attribute)) }
                                    Button("Take it out of the programmer") { store.run(ConsoleCommands.attributeOff(attribute)) }
                                }
                        }
                    }
                }
            }
            .scrollBounceBehavior(.basedOnSize)
            .scrollIndicators(.hidden)
        }
    }

    private func has(_ attribute: String) -> Bool {
        store.encoders.slots.contains { $0.attribute == attribute && $0.there == true }
    }

    private func turn(_ attribute: String, _ clicks: Double) {
        store.send(.turn(attribute: attribute, clicks: clicks, fine: fine))
    }
}

/// One encoder: its name and value over a wheel dragged sideways.
private struct ConsoleWheel: View {
    let slot: ConsoleEncoders.Slot
    let onTurn: (Int) -> Void
    @State private var dial = ConsoleDial()
    @State private var turned = 0

    var body: some View {
        VStack(spacing: 4) {
            HStack {
                Circle().fill(colour).frame(width: 8, height: 8)
                Text(slot.label ?? slot.attribute ?? "")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(slot.there == true ? .primary : .secondary)
                if let steps = slot.steps {
                    Label("\(steps) steps", systemImage: "waveform.path")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
                Text(slot.text)
                    .font(.callout.weight(.semibold).monospacedDigit())
                    .contentTransition(.numericText())
            }
            .lineLimit(1)
            ticks
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .background(Color(white: 0.12), in: .rect(cornerRadius: 12))
        .contentShape(.rect(cornerRadius: 12))
        // Sideways only, so the list still scrolls.
        .gesture(DragGesture(minimumDistance: 4)
            .onChanged { drag in
                let clicks = dial.clicks(travel: drag.translation.width)
                guard clicks != 0 else { return }
                turned += clicks
                onTurn(clicks)
            }
            .onEnded { _ in dial = ConsoleDial() })
        .sensoryFeedback(.selection, trigger: turned)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(slot.attribute ?? "Encoder")
        .accessibilityValue(slot.text)
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment: onTurn(1)
            case .decrement: onTurn(-1)
            @unknown default: break
            }
        }
    }

    private var colour: Color { Color(consoleHex: slot.colour) ?? .gray }

    /// A ridged wheel seen side on, moving with the finger.
    private var ticks: some View {
        Canvas { context, size in
            let gap = ConsoleDial.pointsPerClick
            let offset = Double(turned % 5) * gap
            var index = -5
            while Double(index) * gap + offset < size.width {
                let x = Double(index) * gap + offset
                let tall = index % 5 == 0
                let height = size.height * (tall ? 1 : 0.55)
                let line = CGRect(x: x, y: (size.height - height) / 2, width: 1.5, height: height)
                // Fading out at the sides, as a wheel turns away.
                let middle = 1 - abs(x / size.width - 0.5) * 1.6
                context.fill(Path(line), with: .color(.white.opacity(max(0, middle) * (tall ? 0.7 : 0.35))))
                index += 1
            }
        }
        .frame(maxHeight: .infinity)
        .accessibilityHidden(true)
    }
}

/// Pan and tilt together, by dragging anywhere on it.
private struct ConsolePositionPad: View {
    let onMove: (Int, Int) -> Void
    @State private var across = ConsoleDial()
    @State private var upDown = ConsoleDial()

    var body: some View {
        RoundedRectangle(cornerRadius: 14)
            .fill(Color(white: 0.12))
            .overlay {
                Image(systemName: "arrow.up.and.down.and.arrow.left.and.right")
                    .font(.title2)
                    .foregroundStyle(.tertiary)
            }
            .contentShape(.rect(cornerRadius: 14))
            .gesture(DragGesture(minimumDistance: 1)
                .onChanged { drag in
                    let x = across.clicks(travel: drag.translation.width)
                    let y = upDown.clicks(travel: -drag.translation.height)
                    if x != 0 || y != 0 { onMove(x, y) }
                }
                .onEnded { _ in
                    across = ConsoleDial()
                    upDown = ConsoleDial()
                })
            .accessibilityLabel("Position pad")
            .accessibilityHint("Drag to pan and tilt")
    }
}

extension Color {
    /// "RRGGBB" from the console.
    init?(consoleHex: String?) {
        guard let consoleHex, let c = HexColor(consoleHex) else { return nil }
        self.init(red: c.red, green: c.green, blue: c.blue)
    }
}
