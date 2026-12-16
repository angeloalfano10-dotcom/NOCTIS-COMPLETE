import SwiftUI
import NoctisCore

/// An eye's outline, for shapes that should echo the eyes.
struct DomeShape: Shape {
    func path(in rect: CGRect) -> Path {
        Path(dome: Dome.shaped(x: rect.minX, y: rect.minY, width: rect.width, height: rect.height))
    }
}

/// Where the six-digit code NOCTIS read out is typed. Each digit lands in a dome that lights up like an eye; the digits are
/// typed into one real text field laid over them, so paste, the keyboard's code suggestion and VoiceOver all work.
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

    var body: some View {
        HStack(spacing: 8) {
            ForEach(0..<length, id: \.self) { i in
                cell(i)
            }
        }
        .frame(maxWidth: 380)
        .frame(maxWidth: .infinity)
        .modifier(Shake(progress: shake))
        // The real field is a thin line across the middle of the boxes, so a tap anywhere on them opens the keyboard too.
        .contentShape(Rectangle())
        .onTapGesture { focus.wrappedValue = true }
        .overlay {
            TextField("", text: $code)
                .keyboardType(.numberPad)
                .textContentType(.oneTimeCode)
                .focused(focus)
                .foregroundStyle(.clear)
                .tint(.clear)
                .opacity(0.02)
                .disabled(phase == .working || phase == .success)
                .accessibilityLabel("Code from NOCTIS")
                .accessibilityValue("\(code.count) of \(length) digits")
        }
        .onChange(of: code) { old, new in
            let digits = String(new.filter { $0.isASCII && $0.isNumber }.prefix(length))
            if digits != new { code = digits; return }
            if digits.count > old.count { Haptics.selection() }
            if digits.count == length {
                if submitted != digits { submitted = digits; onComplete(digits) }
            } else {
                submitted = ""
            }
        }
        .onChange(of: phase) { _, now in
            switch now {
            case .failed:
                Haptics.error()
                if !reduceMotion { withAnimation(Pace.page) { shake += 1 } }
            case .success:
                Haptics.success()
                hopTick += 1
            case .working:
                guard !reduceMotion else { return }
                withAnimation(Pace.ambient(0.7)) { breathing = true }
            case .idle:
                withAnimation(Pace.state) { breathing = false }
            }
        }
    }

    private func cell(_ i: Int) -> some View {
        let filled = i < code.count
        let isNext = focus.wrappedValue && i == code.count && phase == .idle
        let digit = filled ? String(code[code.index(code.startIndex, offsetBy: i)]) : ""
        return ZStack {
            DomeShape()
                .fill(filled ? Ink.primary : Ink.card)
            DomeShape()
                .stroke(isNext ? Ink.accent : (phase == .failed ? Ink.red : Ink.separator), lineWidth: isNext ? 2.5 : 1)
            Text(digit)
                .noctis(.code, .custom(Color(uiColor: .systemBackground)), tabular: true)
                .scaleEffect(filled ? 1 : 0.6)
                .opacity(filled ? 1 : 0)
        }
        .aspectRatio(0.82, contentMode: .fit)
        .frame(maxWidth: .infinity)
        .opacity(phase == .working && filled && breathing ? 0.55 : 1)
        .animation(Pace.state, value: filled)
        .animation(Pace.instant, value: isNext)
        .phaseAnimator([0.0, -10.0, 0.0], trigger: hopTick) { view, y in
            view.offset(y: hopTick == 0 ? 0 : y)
        } animation: { _ in
            Pace.state.delay(reduceMotion ? 0 : Double(i) * 0.05)
        }
        .accessibilityHidden(true)
    }
}
