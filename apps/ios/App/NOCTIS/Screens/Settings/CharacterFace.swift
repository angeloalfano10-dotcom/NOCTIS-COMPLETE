import SwiftUI
import NoctisCore

/// One of the three characters as NOCTIS's own face. Warm smiles with its eyes, Calm keeps them half shut and breathes, and
/// Professional looks straight at you. Only the chosen one moves.
struct CharacterFace: View {
    let personality: Personality
    let on: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var phase

    private var moving: Bool { on && !reduceMotion && phase == .active }

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30, paused: !moving)) { time in
            let seconds = moving ? time.date.timeIntervalSinceReferenceDate : nil
            let who = personality
            Canvas { g, size in CharacterEyes.draw(who, at: seconds, in: size, on: &g) }
        }
        .aspectRatio(1.16, contentMode: .fit)
        .opacity(on ? 1 : 0.62)
        .shadow(color: Brand.dawn.opacity(on ? 0.34 : 0), radius: 14)
        .scaleEffect(on && !reduceMotion ? 1.06 : 1)
        .accessibilityHidden(true)
    }
}

/// Draws the faces. Everything follows from the time, so a face holds no state; without a time it holds still, eyes open.
enum CharacterEyes {
    struct Pose {
        var look = 0.0
        var open = 1.0
        var lift = 0.0
    }

    static func pose(_ who: Personality, at time: Double?) -> Pose {
        guard let t = time else { return Pose() }
        switch who {
        case .warm:
            return Pose(look: glance(t, every: 7.3) * 0.7, open: blink(t, every: 4.1), lift: sin(t * 2.4) * 0.05)
        case .calm:
            return Pose(look: sin(t * 0.55) * 0.35, open: (0.9 + 0.1 * sin(t * 1.1)) * blink(t, every: 6.7), lift: sin(t * 1.1) * 0.03)
        case .professional:
            return Pose(look: glance(t, every: 5.6), open: blink(t, every: 3.3), lift: 0)
        }
    }

    /// Mostly ahead, now and then to one side and then the other, holding there a moment.
    private static func glance(_ t: Double, every period: Double) -> Double {
        let s = sin(t * 2 * .pi / period)
        let k = min(max((abs(s) - 0.72) / 0.16, 0), 1)
        return (s < 0 ? -1 : 1) * k * k * (3 - 2 * k)
    }

    private static func blink(_ t: Double, every period: Double) -> Double {
        let into = t.truncatingRemainder(dividingBy: period)
        return into < 0.2 ? 1 - 0.94 * sin(into / 0.2 * .pi) : 1
    }

    static func draw(_ who: Personality, at time: Double?, in size: CGSize, on g: inout GraphicsContext) {
        let w = Double(size.width), h = Double(size.height)
        let frame = CGRect(x: 1.25, y: 1.25, width: max(0, w - 2.5), height: max(0, h - 2.5))
        let glass = Path(roundedRect: frame, cornerRadius: w * 0.24, style: .continuous)
        g.fill(glass, with: .color(.black))

        let p = pose(who, at: time)
        let eye = w * (who == .professional ? 0.155 : 0.18)
        let tall = eye * (who == .professional ? 1.5 : 1.3)
        for side in [-1.0, 1.0] {
            let x = w / 2 + side * w * 0.155 + p.look * w * 0.07
            let y = h / 2 + p.lift * h
            let high = max(2, tall * p.open)
            let left = x - eye / 2, top = y - high / 2
            let box = CGRect(x: left, y: top, width: eye, height: high)
            g.fill(Path(ellipseIn: box), with: .color(Brand.cream))
            switch who {
            case .warm:
                // The cheek comes up under the eye.
                let cheek = CGRect(x: left - eye * 0.2, y: top + high * 0.52, width: eye * 1.4, height: high)
                g.fill(Path(ellipseIn: cheek), with: .color(.black))
            case .calm:
                // The lid rests halfway.
                let lid = CGRect(x: left - 1, y: top - 1, width: eye + 2, height: high * 0.46 + 1)
                g.fill(Path(lid), with: .color(.black))
            case .professional:
                break
            }
        }
        g.stroke(glass, with: .color(Brand.cream.opacity(0.85)), lineWidth: 2)
    }
}

/// A line NOCTIS says, writing itself out when it changes. The whole line keeps its place from the start, so words never jump
/// to the next line as they appear.
struct TypedLine: View {
    let text: String
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var shown = Int.max
    @State private var written: String?

    var body: some View {
        let count = min(visible, text.count)
        (Text(String(text.prefix(count))).foregroundStyle(Ink.primary)
            + Text(String(text.dropFirst(count))).foregroundStyle(Color.clear))
            .font(TypeSpec.body.font)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(text)
            .task(id: text) { await write() }
    }

    /// A line that has only just arrived shows nothing until its writing starts.
    private var visible: Int {
        if reduceMotion || written == nil || written == text { return shown }
        return 0
    }

    private func write() async {
        // What is there when the page opens is simply there; only a new line is written out.
        guard let before = written, before != text, !reduceMotion else {
            written = text
            shown = .max
            return
        }
        shown = 0
        written = text
        try? await Task.sleep(for: .milliseconds(180))
        for (i, letter) in text.enumerated() {
            if Task.isCancelled { return }
            shown = i + 1
            // A breath at a comma or a full stop.
            let pause = ".,".contains(letter) ? 150 : 24
            try? await Task.sleep(for: .milliseconds(pause))
        }
        if !Task.isCancelled { shown = .max }
    }
}
