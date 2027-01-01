// Deck/DeckKeyGrid.swift
import SwiftUI

/// The deck's keys as touch buttons, `columns` across at `side` points each:
/// down on touch, up on release, so a Go key behaves like the hardware. Same
/// profile, paging, red failure flash and live-playback lights as the
/// hardware. Shared by the Deck tab and the floating deck on the Remote
/// screen (0.44).
struct DeckKeyGrid: View {
    @ObservedObject var deck: DeckSessionController
    let columns: Int
    let side: Double
    var spacing: Double = OnScreenDeckLayout.spacing
    @State private var pressCount = 0

    var body: some View {
        let items = Array(repeating: GridItem(.fixed(CGFloat(side)), spacing: CGFloat(spacing)), count: max(columns, 1))
        LazyVGrid(columns: items, spacing: CGFloat(spacing)) {
            ForEach(0..<deck.profile.keyCount, id: \.self) { index in
                key(index)
            }
        }
        .sensoryFeedback(.impact(weight: .medium), trigger: pressCount)
    }

    private func key(_ index: Int) -> some View {
        let key = deck.displayedKey(at: index)
        return Image(uiImage: DeckRenderer.image(for: key, size: CGSize(width: 144, height: 144),
                                                 overlay: deck.overlays[index] ?? .none,
                                                 isActive: deck.isActive(key), isLatched: deck.isLatched(key),
                                                 heldHex: deck.heldColorHex))
            .resizable()
            .aspectRatio(1, contentMode: .fit)
            .frame(width: CGFloat(side), height: CGFloat(side))
            .clipShape(RoundedRectangle(cornerRadius: min(12, CGFloat(side) * 0.12), style: .continuous))
            .opacity(key == nil ? 0.25 : 1)
            .modifier(KeyPress(enabled: key?.action != nil) { pressed in
                if pressed { pressCount += 1 }
                deck.pressOnScreenKey(index, pressed: pressed)
            })
            .accessibilityElement()
            .accessibilityLabel(key.map { $0.label.replacingOccurrences(of: "\n", with: " ") } ?? "Empty key")
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { press(index) }
    }

    private func press(_ index: Int) {
        deck.pressOnScreenKey(index, pressed: true)
        deck.pressOnScreenKey(index, pressed: false)
    }
}

/// Down on touch, up on release, so a Go key behaves like the hardware. Each
/// key keeps its own press: a second finger on another key, a touch iOS takes
/// over or a grid that goes away still lets go of the first (0.51.1; a Hold
/// for 0% could miss its release).
private struct KeyPress: ViewModifier {
    let enabled: Bool
    let onPress: (Bool) -> Void
    @State private var isDown = false
    /// Goes back to false when the touch ends or is cancelled (onEnded only says ended).
    @GestureState private var isTouching = false

    func body(content: Content) -> some View {
        content
            .scaleEffect(isDown ? 0.94 : 1)
            .animation(.snappy(duration: 0.12), value: isDown)
            .gesture(DragGesture(minimumDistance: 0).updating($isTouching) { _, touching, _ in touching = true })
            .onChange(of: isTouching) { _, touching in
                if touching { down() } else { up() }
            }
            .onDisappear { up() }
    }

    private func down() {
        guard enabled, !isDown else { return }
        isDown = true
        onPress(true)
    }

    private func up() {
        guard isDown else { return }
        isDown = false
        onPress(false)
    }
}
