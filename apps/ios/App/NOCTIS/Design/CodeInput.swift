import SwiftUI
import NoctisCore

/// An eye's outline, for shapes that should echo the eyes.
struct DomeShape: Shape {
    func path(in rect: CGRect) -> Path {
        Path(dome: Dome.shaped(x: rect.minX, y: rect.minY, width: rect.width, height: rect.height))
    }
}

/// Where the six-digit code NOCTIS read out is typed. Each digit drops into a box that lights up, and a glow
/// travels ahead of it to the next one. The digits are typed into one real text field laid over them, so paste, the
/// keyboard's code suggestion and VoiceOver all work.
struct CodeInput: View {
    enum Phase: Equatable { case idle, working, success, failed }

    @Binding var code: String
    var phase: Phase = .idle
    var length = 6
    var focus: FocusState<Bool>.Binding
    let onComplete: (String) -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var shake: CGFloat = 0
    @State private var hopTick = 0
    @State private var breathing = false
    @State private var submitted = ""
    /// The last digit each box held, so a digit can be seen leaving.
    @State private var held: [Int: Character] = [:]
    /// How many digits were there before the last change: a pasted code lands one digit after another.
    @State private var before = 0

    private static let gap: CGFloat = 8
    private static let aspect: CGFloat = 0.82

    /// While NOCTIS checks the code, and once it is right, the code stays as it is. The field itself is never switched off:
    /// that would drop the keyboard and bring it straight back after a wrong code.
    private var locked: Bool { phase == .working || phase == .success }

    var body: some View {
        HStack(spacing: Self.gap) {
            ForEach(0..<length, id: \.self) { i in cell(i) }
        }
        .background { caret }
        .frame(maxWidth: 380)
        .frame(maxWidth: .infinity)
        .modifier(Shake(progress: shake))
        .background { LampRings(trigger: hopTick).frame(width: 360, height: 360) }
        // The real field is a thin line across the middle of the boxes, so a tap anywhere on them opens the keyboard too.
        .contentShape(Rectangle())
        .onTapGesture { focus.wrappedValue = true }
        .overlay { field }
        .onChange(of: code) { old, new in changed(from: old, to: new) }
        .onChange(of: phase) { _, now in entered(now) }
    }

    private var field: some View {
        TextField("", text: $code)
            .keyboardType(.numberPad)
            .textContentType(.oneTimeCode)
            .focused(focus)
            .foregroundStyle(.clear)
            .tint(.clear)
            .opacity(0.02)
            .accessibilityLabel("Code from NOCTIS")
            .accessibilityValue("\(code.count) of \(length) digits")
    }

    // MARK: What happens

    private func changed(from old: String, to new: String) {
        if locked {
            // Nothing is typed over a code that is being checked.
            if !submitted.isEmpty, new != submitted { code = submitted }
            return
        }
        let digits = clean(new, after: old)
        if digits != new { code = digits; return }
        guard digits != old else { return }
        let kept = min(old.count, digits.count)
        before = old.count > length ? 0 : kept
        for (i, digit) in digits.enumerated() { held[i] = digit }
        if digits.count == length {
            Haptics.land()
            if submitted != digits { submitted = digits; onComplete(digits) }
        } else {
            submitted = ""
            if digits.count > old.count { Haptics.tick() } else if !digits.isEmpty { Haptics.selection() }
        }
    }

    /// The digits of what was typed or pasted. A whole code or a pairing link pasted in replaces what was there.
    private func clean(_ new: String, after old: String) -> String {
        if new.count > old.count + 1 {
            let added = new.hasPrefix(old) ? String(new.dropFirst(old.count)) : new
            if let whole = Pairing.parseCodeOrLink(added) ?? Pairing.parseCodeOrLink(new) { return whole }
        }
        return String(new.filter { $0.isASCII && $0.isNumber }.prefix(length))
    }

    private func entered(_ now: Phase) {
        if now != .working { breathing = false }
        switch now {
        case .failed:
            Haptics.error()
            if !reduceMotion { withAnimation(.linear(duration: 0.42)) { shake += 1 } }
        case .success:
            Haptics.success()
            hopTick += 1
        case .working:
            // A link that was opened, or a second try, comes without typing.
            submitted = code
            if !reduceMotion { breathing = true }
        case .idle:
            break
        }
    }

    // MARK: What it looks like

    private func cell(_ i: Int) -> some View {
        let filled = i < code.count
        return CodeCell(digit: digit(i), filled: filled, phase: phase, wait: landing(i))
            .aspectRatio(Self.aspect, contentMode: .fit)
            .frame(maxWidth: .infinity)
            .modifier(Breath(on: breathing && filled, index: i))
            .phaseAnimator([0.0, -14.0, 0.0], trigger: hopTick) { view, y in
                view.offset(y: reduceMotion || hopTick == 0 ? 0 : y)
            } animation: { y in
                y < 0 ? Animation.easeOut(duration: 0.17).delay(Double(i) * 0.055) : Animation.spring(duration: 0.38, bounce: 0.5)
            }
            .accessibilityHidden(true)
    }

    private func digit(_ i: Int) -> String {
        if i < code.count { return String(code[code.index(code.startIndex, offsetBy: i)]) }
        return held[i].map { String($0) } ?? ""
    }

    /// Digits that arrive together land one after another; so do the ones that leave.
    private func landing(_ i: Int) -> Double {
        guard !reduceMotion else { return 0 }
        return Double(max(0, i - before)) * 0.045
    }

    /// The glow round the box the next digit goes in. It travels from box to box as the digits land.
    private var caret: some View {
        GeometryReader { geo in
            let width = (geo.size.width - Self.gap * CGFloat(length - 1)) / CGFloat(length)
            let i = min(code.count, length - 1)
            let shows = focus.wrappedValue && phase == .idle && code.count < length
            CaretGlow(alive: shows && !reduceMotion && !OnboardingScene.still)
                .frame(width: max(width, 1), height: geo.size.height)
                .offset(x: CGFloat(i) * (width + Self.gap))
                .animation(reduceMotion ? nil : Pace.settle, value: i)
                .opacity(shows ? 1 : 0)
                .animation(Pace.state, value: shows)
        }
        .accessibilityHidden(true)
    }
}

/// One box of the code: dark until its digit drops in.
private struct CodeCell: View {
    let digit: String
    let filled: Bool
    let phase: CodeInput.Phase
    let wait: Double
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var light: Color { phase == .success ? Color(hex: 0x5FD68B) : .white }

    private var edge: Color {
        switch phase {
        case .failed: return Ink.red
        case .success: return .clear
        default: return Color.white.opacity(filled ? 0 : 0.2)
        }
    }

    var body: some View {
        ZStack {
            CodeShape().fill(Ink.card)
            CodeShape()
                .fill(light)
                .scaleEffect(filled || reduceMotion ? 1 : 0.5)
                .opacity(filled ? 1 : 0)
            CodeShape().stroke(edge, lineWidth: phase == .failed ? 2 : 1)
            Text(digit)
                .noctis(.code, .custom(.black), tabular: true)
                .lineLimit(1)
                .minimumScaleFactor(0.4)
                .padding(.horizontal, 4)
                .scaleEffect(filled || reduceMotion ? 1 : 1.5)
                .offset(y: filled || reduceMotion ? 0 : -20)
                .opacity(filled ? 1 : 0)
        }
        .animation(landing, value: filled)
        .animation(Pace.state, value: phase)
    }

    private var landing: Animation {
        reduceMotion ? Pace.state : Animation.spring(duration: 0.36, bounce: 0.42).delay(wait)
    }
}

/// Lamplight round the box that is waiting, slowly brighter and dimmer.
private struct CaretGlow: View {
    let alive: Bool
    @State private var bright = false

    var body: some View {
        CodeShape()
            .stroke(.white, lineWidth: 3)
            .shadow(color: .white.opacity(0.6), radius: 8)
            .opacity(alive && bright ? 0.5 : 1)
            .animation(alive ? Pace.ambient(0.9) : Pace.state, value: bright)
            .onChange(of: alive, initial: true) { _, now in bright = now }
    }
}

/// The boxs breathe one after another while NOCTIS checks the code: a wave, not a spinner.
private struct Breath: ViewModifier {
    let on: Bool
    let index: Int

    func body(content: Content) -> some View {
        content
            .opacity(on ? 0.5 : 1)
            .scaleEffect(on ? 0.95 : 1)
            .animation(on ? Pace.ambient(0.6).delay(Double(index) * 0.1) : Pace.state, value: on)
    }
}

/// The outline of one box of the code.
private struct CodeShape: Shape {
    func path(in rect: CGRect) -> Path { Path(roundedRect: rect, cornerRadius: min(16, rect.width * 0.32), style: .continuous) }
}
