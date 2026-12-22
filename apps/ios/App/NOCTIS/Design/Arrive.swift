import SwiftUI
import NoctisCore

// How things come onto a page, and how numbers move. Every page uses these, so the whole app arrives the same way.

/// A part of a page arriving: it rises a little out of a soft blur, a beat after the part before it. With Reduce Motion it
/// fades in where it stands.
private struct Arrives: ViewModifier {
    let index: Int
    let rise: CGFloat
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var here = false

    func body(content: Content) -> some View {
        content
            .opacity(here ? 1 : 0)
            .blur(radius: here || reduceMotion ? 0 : 6)
            .offset(y: here || reduceMotion ? 0 : rise)
            .onAppear {
                guard !here else { return }
                withAnimation(reduceMotion ? Pace.state : Pace.arrive(index)) { here = true }
            }
    }
}

extension View {
    /// Arrives with the page, `index` beats after its first part.
    func arrives(_ index: Int = 0, rise: CGFloat = 18) -> some View { modifier(Arrives(index: index, rise: rise)) }
}

/// A number that rolls up from nothing when it first shows, and rolls to its new value when it changes. `text` writes it.
struct RollingNumber: View {
    let value: Double
    var delay: Double = 0.15
    let text: (Double) -> String
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var shown = 0.0

    var body: some View {
        Color.clear
            .modifier(Roll(value: shown, text: text))
            .accessibilityElement()
            .accessibilityLabel(text(value))
            .onAppear {
                if reduceMotion { shown = value } else { withAnimation(.easeOut(duration: 1.0).delay(delay)) { shown = value } }
            }
            .onChange(of: value) { _, now in withAnimation(reduceMotion ? nil : Pace.settle) { shown = now } }
    }

    private struct Roll: ViewModifier, Animatable {
        var value: Double
        let text: (Double) -> String
        var animatableData: Double {
            get { value }
            set { value = newValue }
        }

        // The words set the size; the clear content only fills it.
        func body(content: Content) -> some View { Text(text(value)).monospacedDigit().background(content) }
    }
}

/// A tick, drawn from its short arm to the end of the long one. Drive `drawn` from 0 to 1.
struct DrawnTick: Shape {
    var drawn: CGFloat = 1
    var animatableData: CGFloat {
        get { drawn }
        set { drawn = newValue }
    }

    func path(in r: CGRect) -> Path {
        var p = Path()
        p.move(to: CGPoint(x: r.minX, y: r.midY + r.height * 0.05))
        p.addLine(to: CGPoint(x: r.minX + r.width * 0.36, y: r.maxY))
        p.addLine(to: CGPoint(x: r.maxX, y: r.minY))
        return p.trimmedPath(from: 0, to: drawn)
    }
}

/// Rings of lamplight that spread from a point and fade: the moment something is confirmed. Fires each time `trigger` changes.
struct LampRings: View {
    let trigger: Int
    var color: Color = Brand.dawn
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var started: Date?

    var body: some View {
        TimelineView(.animation(paused: started == nil)) { time in
            Canvas { g, size in
                guard let started else { return }
                let t = time.date.timeIntervalSince(started)
                let centre = CGPoint(x: size.width / 2, y: size.height / 2)
                for i in 0..<3 {
                    let p = (t - Double(i) * 0.13) / 0.95
                    guard p > 0, p < 1 else { continue }
                    let out = 1 - pow(1 - p, 3)
                    let r = min(size.width, size.height) / 2 * (0.2 + 0.8 * out)
                    g.stroke(Path(ellipseIn: CGRect(x: centre.x - r, y: centre.y - r, width: r * 2, height: r * 2)),
                             with: .color(color.opacity(0.55 * (1 - p))), lineWidth: 0.6 + 2.4 * (1 - p))
                }
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
        .task(id: trigger) {
            guard trigger > 0, !reduceMotion else { return }
            started = Date()
            try? await Task.sleep(for: .seconds(1.4))
            if !Task.isCancelled { started = nil }
        }
    }
}
