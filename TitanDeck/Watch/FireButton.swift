// Watch/FireButton.swift
import SwiftUI

/// A button that fires: on a tap, or (Hold to GO) once it's been held for
/// half a second, filling up meanwhile. Letting go early or sliding off fires
/// nothing. VoiceOver presses it either way, and double tap (finger pinch) the
/// GO button.
struct FireButton<Label: View>: View {
    let holds: Bool
    /// The round GO button: dims when pressed, and fills round its edge. A
    /// row of a list looks like a list button and fills along the bottom.
    var ring = false
    let action: () -> Void
    @ViewBuilder let label: Label

    @State private var progress: CGFloat = 0
    private static var holdTime: Double { 0.5 }

    var body: some View {
        if holds {
            // Touches are off on the button itself, so a tap can't fire it:
            // fingers only work through the hold.
            button
                .allowsHitTesting(false)
                .overlay { fill.allowsHitTesting(false) }
                .contentShape(.rect)
                .onLongPressGesture(minimumDuration: Self.holdTime, maximumDistance: 20) {
                    progress = 0
                    action()
                } onPressingChanged: { pressing in
                    withAnimation(pressing ? .linear(duration: Self.holdTime) : .easeOut(duration: 0.15)) {
                        progress = pressing ? 1 : 0
                    }
                }
                .accessibilityElement(children: .ignore)
                .accessibilityAddTraits(.isButton)
                .accessibilityAction { action() }
        } else {
            button
        }
    }

    @ViewBuilder
    private var button: some View {
        if ring {
            Button(action: action) { label }
                .buttonStyle(PressStyle())
                .handGestureShortcut(.primaryAction)
        } else if holds {
            // A list row lights up under a finger by itself, touches or not.
            label
        } else {
            Button(action: action) { label }
        }
    }

    @ViewBuilder
    private var fill: some View {
        if ring {
            Circle()
                .trim(from: 0, to: progress)
                .stroke(.white, style: StrokeStyle(lineWidth: 6, lineCap: .round))
                .rotationEffect(.degrees(-90))
                .padding(3)
        } else {
            Capsule()
                .fill(.green)
                .frame(height: 4)
                .scaleEffect(x: progress, anchor: .leading)
                .frame(maxHeight: .infinity, alignment: .bottom)
        }
    }
}

/// Dims and shrinks the GO button while a finger is on it.
private struct PressStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .opacity(configuration.isPressed ? 0.75 : 1)
            .scaleEffect(configuration.isPressed ? 0.94 : 1)
            .animation(.easeOut(duration: 0.1), value: configuration.isPressed)
    }
}
