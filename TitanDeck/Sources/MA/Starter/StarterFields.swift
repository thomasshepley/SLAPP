// MA/Starter/StarterFields.swift
import SwiftUI

/// A whole number typed in, kept only while it's in range. Typing takes
/// effect straight away; leaving it blank puts the last one back.
struct WholeField: View {
    let title: String
    @Binding var value: Int
    let range: ClosedRange<Int>
    /// Adds minus and plus keys.
    var steps = false
    @State private var text = ""
    @FocusState private var focused: Bool

    var body: some View {
        LabeledContent(title) {
            HStack(spacing: 12) {
                TextField(title, text: $text)
                    .labelsHidden()
                    .keyboardType(.numberPad)
                    .multilineTextAlignment(.trailing)
                    .monospacedDigit()
                    .focused($focused)
                    .frame(maxWidth: 120)
                if steps {
                    Stepper(title, value: $value, in: range).labelsHidden()
                }
            }
        }
        .onAppear { text = String(value) }
        .onChange(of: text) { _, new in
            if let number = Int(new), range.contains(number), number != value { value = number }
        }
        .onChange(of: value) { _, new in
            if Int(text) != new { text = String(new) }
        }
        .onChange(of: focused) { _, now in
            if !now { text = String(value) }
        }
    }
}

/// The number pad has no return key, so forms with numbers in get a Done.
private struct KeyboardDone: ViewModifier {
    func body(content: Content) -> some View {
        content
            .scrollDismissesKeyboard(.immediately)
            .toolbar {
                ToolbarItemGroup(placement: .keyboard) {
                    Spacer()
                    Button("Done") {
                        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
                    }
                }
            }
    }
}

extension View {
    func keyboardDone() -> some View { modifier(KeyboardDone()) }
}

/// Something wrong (red) or worth knowing (orange).
struct IssueRow: View {
    let issue: RigPlan.Issue

    var body: some View {
        Label {
            Text(issue.text).font(.callout)
        } icon: {
            Image(systemName: issue.kind == .problem ? "xmark.octagon.fill" : "exclamationmark.triangle.fill")
                .foregroundStyle(issue.kind == .problem ? .red : .orange)
        }
    }
}

/// A colour for each row of lights, the same wherever it's drawn.
enum RigColour {
    private static let all: [Color] = [.blue, .orange, .green, .pink, .purple, .teal, .yellow, .red, .indigo, .mint]
    static func row(_ index: Int) -> Color { all[index % all.count] }
}

/// One universe's 512 channels as a strip, with each light's in its row's colour.
struct UniverseStrip: View {
    let number: Int
    let recipe: ShowRecipe
    let plan: RigPlan

    var body: some View {
        Canvas { context, size in
            let step = size.width / 512
            for (index, row) in recipe.rows.enumerated() where index < plan.rows.count {
                for unit in plan.rows[index].units where unit.universe == number {
                    let width = max(1, step * Double(row.channels) - 1)
                    let block = CGRect(x: step * Double(unit.address - 1), y: 0, width: width, height: size.height)
                    context.fill(Path(roundedRect: block, cornerRadius: min(2, width / 2)), with: .color(RigColour.row(index)))
                }
            }
        }
        .frame(height: 12)
        .background(.fill.tertiary)
        .clipShape(.rect(cornerRadius: 3))
        .accessibilityHidden(true)
    }
}

/// The rig from above: upstage at the top, the audience at the bottom.
struct StagePlot: View {
    let plan: RigPlan

    var body: some View {
        let units = plan.rows.flatMap(\.units)
        let halfWidth = max(4, units.map { abs($0.x) }.max() ?? 0) + 1
        let back = max(6, units.map(\.y).max() ?? 0) + 1
        let front = min(0, units.map(\.y).min() ?? 0) - 1
        Canvas { context, size in
            let scale = min(size.width / (halfWidth * 2), size.height / (back - front))
            func point(_ x: Double, _ y: Double) -> CGPoint {
                CGPoint(x: size.width / 2 + x * scale, y: size.height / 2 + ((back + front) / 2 - y) * scale)
            }
            var edge = Path()
            edge.move(to: point(-halfWidth, 0))
            edge.addLine(to: point(halfWidth, 0))
            context.stroke(edge, with: .color(.secondary.opacity(0.5)), style: StrokeStyle(lineWidth: 1, dash: [4, 4]))
            for (index, row) in plan.rows.enumerated() {
                for unit in row.units {
                    let centre = point(unit.x, unit.y)
                    context.fill(Path(ellipseIn: CGRect(x: centre.x - 5, y: centre.y - 5, width: 10, height: 10)), with: .color(RigColour.row(index)))
                }
            }
        }
        .frame(height: 170)
        .accessibilityLabel("The rig from above, \(units.count) lights")
    }
}
