import SwiftUI

/// The console's command keys. Each one presses the console's own key, so
/// Store then a tap on its screen stores, as it does stood at it.
struct ConsoleKeysPanel: View {
    @ObservedObject var store: ConsoleStore
    private static let spacing = 7.0

    var body: some View {
        GeometryReader { proxy in
            let blocks = ConsoleKeypad.blocks(store.kind, width: proxy.size.width, height: proxy.size.height, spacing: Self.spacing)
            let gap = 16.0
            let width = (proxy.size.width - gap * Double(blocks.count - 1)) / Double(blocks.count)
            let tallest = blocks.map(\.count).max() ?? 1
            let height = ConsoleKeypad.keyHeight(space: proxy.size.height, rows: tallest, spacing: Self.spacing)
            ScrollView {
                HStack(alignment: .bottom, spacing: gap) {
                    ForEach(blocks.indices, id: \.self) { index in
                        block(blocks[index], width: width, height: height)
                    }
                }
                .frame(maxWidth: .infinity, minHeight: proxy.size.height, alignment: .bottom)
            }
            .scrollBounceBehavior(.basedOnSize)
            .defaultScrollAnchor(.bottom)
            .scrollIndicators(.hidden)
        }
    }

    private func block(_ rows: [[ConsoleKeypad.Cell]], width: Double, height: Double) -> some View {
        let column = (width - Self.spacing * Double(ConsoleKeypad.columns - 1)) / Double(ConsoleKeypad.columns)
        return VStack(spacing: Self.spacing) {
            ForEach(rows.indices, id: \.self) { index in
                HStack(spacing: Self.spacing) {
                    ForEach(rows[index], id: \.self) { cell in
                        key(cell)
                            .frame(width: max(0, column * Double(cell.span) + Self.spacing * Double(cell.span - 1)), height: height)
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func key(_ cell: ConsoleKeypad.Cell) -> some View {
        switch cell {
        case .ma:
            ConsoleMAKey(store: store)
        case let .key(key, _):
            ConsolePushButton(tint: tint(key), lit: isLit(key)) {
                Text(key.title)
                    .font(isDigit(key) ? .title3.weight(.semibold) : .caption.weight(.semibold))
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
                    .padding(.horizontal, 3)
            } onChange: { down in
                if down { store.send(.key(key)) }
            }
            .accessibilityLabel(key.title)
        }
    }

    private func isDigit(_ key: ConsoleKey) -> Bool { key.rawValue.hasPrefix("n") && key.rawValue.count == 2 }

    private func isLit(_ key: ConsoleKey) -> Bool {
        switch key {
        case .blind: store.status.blind == true
        case .highlight: store.status.highlight == true
        case .solo: store.status.solo == true
        case .preview: store.status.preview == true
        default: false
        }
    }

    private func tint(_ key: ConsoleKey) -> Color {
        switch key {
        case .store, .update: .red
        case .please: .green
        case .clear, .oops, .esc, .delete: .orange
        case .highlight, .solo, .freeze, .preview, .blind, .menu: .blue
        default: isDigit(key) ? .white : .gray
        }
    }
}

/// The MA key: hold it and press others, or tap it to have it down for the
/// next key only (one hand on a phone).
private struct ConsoleMAKey: View {
    @ObservedObject var store: ConsoleStore
    @State private var downAt: Date?
    @State private var stays = false
    @State private var letGo: Task<Void, Never>?

    var body: some View {
        ConsolePushButton(tint: .yellow, lit: stays || store.status.ma == true) {
            Text("MA").font(.callout.weight(.heavy))
        } onChange: { down in
            down ? press() : release()
        }
        .accessibilityLabel("MA key")
        .accessibilityHint("Hold it, or tap it to hold it for the next key")
        .onChange(of: store.status.last) { _, _ in if stays { end() } }
        .onDisappear { if stays || downAt != nil { end() } }
    }

    private func press() {
        if stays {
            end()
            return
        }
        downAt = Date()
        store.send(.ma(true))
    }

    private func release() {
        guard let downAt else { return }
        self.downAt = nil
        guard Date().timeIntervalSince(downAt) < 0.3 else { return end() }
        stays = true
        letGo = Task {
            // Never left down by accident.
            try? await Task.sleep(for: .seconds(6))
            if !Task.isCancelled { end() }
        }
    }

    private func end() {
        letGo?.cancel()
        letGo = nil
        stays = false
        downAt = nil
        store.send(.ma(false))
    }
}

/// A button that acts on touch, not on let-go, and says both: what a
/// console's key does. Always says it's been let go, even when iOS takes the
/// touch away.
struct ConsolePushButton<Content: View>: View {
    var tint: Color = .gray
    var lit = false
    @ViewBuilder let label: () -> Content
    let onChange: (Bool) -> Void
    @GestureState private var touched = false
    @State private var down = false
    @State private var presses = 0

    init(tint: Color = .gray, lit: Bool = false, @ViewBuilder label: @escaping () -> Content, onChange: @escaping (Bool) -> Void) {
        self.tint = tint
        self.lit = lit
        self.label = label
        self.onChange = onChange
    }

    var body: some View {
        label()
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .foregroundStyle(lit ? Color.black : Color.white)
            .background(background, in: .rect(cornerRadius: 9))
            .overlay {
                RoundedRectangle(cornerRadius: 9).strokeBorder(tint.opacity(lit ? 1 : 0.45), lineWidth: 1)
            }
            .contentShape(.rect(cornerRadius: 9))
            .scaleEffect(down ? 0.95 : 1)
            .animation(.snappy(duration: 0.1), value: down)
            .gesture(DragGesture(minimumDistance: 0).updating($touched) { _, state, _ in state = true })
            .onChange(of: touched) { _, touched in set(touched) }
            .onDisappear { set(false) }
            .sensoryFeedback(.impact(weight: .light), trigger: presses)
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isButton)
            .accessibilityAction {
                onChange(true)
                onChange(false)
            }
    }

    private var background: Color {
        if lit { return tint }
        return tint.opacity(down ? 0.5 : 0.16)
    }

    private func set(_ new: Bool) {
        guard new != down else { return }
        down = new
        if new { presses += 1 }
        onChange(new)
    }
}
