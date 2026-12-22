import SwiftUI
import NoctisCore

// MARK: - Press feedback

/// Every button gives a little under the finger and springs back.
struct PressStyle: ButtonStyle {
    var scale: CGFloat = 0.97
    var haptic = true

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .modifier(Give(pressed: configuration.isPressed, scale: scale))
            .onChange(of: configuration.isPressed) { _, pressed in
                if pressed && haptic { Haptics.tap() }
            }
    }
}

/// How anything pressed behaves: it sinks at once and springs back when let go. With Reduce Motion it only dims.
struct Give: ViewModifier {
    let pressed: Bool
    var scale: CGFloat = 0.97
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content
            .scaleEffect(pressed && !reduceMotion ? scale : 1)
            .brightness(pressed ? 0.05 : 0)
            .opacity(pressed ? 0.88 : 1)
            .animation(pressed ? Pace.instant : Pace.touch, value: pressed)
    }
}

/// A row that opens something dims a little under the finger, the way a plain button does.
struct RowPressStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .modifier(Give(pressed: configuration.isPressed, scale: 0.985))
            .onChange(of: configuration.isPressed) { _, pressed in if pressed { Haptics.tap() } }
    }
}

// MARK: - Buttons

enum ButtonIcon {
    case glyph(GlyphData.Name)
    case google
    case apple
}

/// The capsule buttons. One look for the main action, one for the choice beside it, one for a quiet way out.
struct PillButton: View {
    /// `light` is the white button the sign-in providers ask for on a dark screen.
    enum Kind { case primary, secondary, quiet, destructive, light }

    let title: String
    var kind: Kind = .primary
    var icon: ButtonIcon?
    var busy = false
    var fills = true
    let action: () -> Void

    @Environment(\.isEnabled) private var isEnabled

    private var role: InkRole {
        switch kind {
        case .primary: return .onAccent
        case .secondary: return .primary
        case .quiet: return .accent
        case .destructive: return .error
        case .light: return .custom(Color(hex: 0x1F1F1F))
        }
    }

    var body: some View {
        Button(action: action) {
            ZStack {
                HStack(spacing: 8) {
                    if let icon { iconView(icon) }
                    Text(title)
                        .noctis(.button, role)
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .opacity(busy ? 0 : 1)
                if busy { EyesLoader(width: 46, color: role.color).transition(.scale(scale: 0.6).combined(with: .opacity)) }
            }
            .padding(.horizontal, kind == .quiet ? 12 : 22)
            .padding(.vertical, 8)
            .frame(maxWidth: fills ? .infinity : nil, minHeight: kind == .quiet ? 44 : Metric.controlHeight)
            .background { backdrop }
            .contentShape(Capsule())
        }
        .buttonStyle(PressStyle(scale: kind == .quiet ? 0.98 : 0.97))
        .disabled(busy)
        .opacity(isEnabled ? 1 : 0.4)
        .animation(Pace.state, value: busy)
        .animation(Pace.state, value: isEnabled)
        .accessibilityLabel(busy ? "\(title), working" : title)
    }

    @ViewBuilder private var backdrop: some View {
        switch kind {
        case .primary:
            Capsule().fill(Ink.accent).overlay(rim(0.5))
        case .secondary:
            Capsule().fill(Ink.fill).overlay(rim(0.2))
        case .quiet:
            Color.clear
        case .destructive:
            Capsule().fill(Ink.red.opacity(0.12)).overlay(Capsule().strokeBorder(Ink.red.opacity(0.22), lineWidth: 0.75))
        case .light:
            Capsule().fill(Color.white)
        }
    }

    /// Light catching the top edge.
    private func rim(_ strength: Double) -> some View {
        Capsule().strokeBorder(LinearGradient(colors: [.white.opacity(strength), .white.opacity(0.02)], startPoint: .top, endPoint: .bottom),
                               lineWidth: 0.75)
    }

    @ViewBuilder private func iconView(_ icon: ButtonIcon) -> some View {
        switch icon {
        case .glyph(let name): Glyph(name: name, size: 20, color: role.color)
        case .google: GoogleG(size: 19)
        case .apple:
            Image(systemName: "apple.logo")
                .font(.system(size: 19, weight: .semibold))
                .foregroundStyle(role.color)
                .accessibilityHidden(true)
        }
    }
}

/// A smaller capsule, for an action that sits inside a card. It looks 34 points tall and is 44 to touch.
struct SmallPill: View {
    let title: String
    var tone: InkRole = .primary
    var prominent = false
    var busy = false
    let action: () -> Void

    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        Button(action: action) {
            ZStack {
                // One line at every ordinary text size, never broken across lines. At the accessibility sizes the words can
                // be wider than the screen, so there they wrap.
                Text(title)
                    .noctis(.eyebrow, prominent ? .onAccent : tone)
                    .multilineTextAlignment(.center)
                    .lineLimit(typeSize.isAccessibilitySize ? 3 : 1)
                    .fixedSize(horizontal: !typeSize.isAccessibilitySize, vertical: typeSize.isAccessibilitySize)
                    .opacity(busy ? 0 : 1)
                if busy {
                    EyesLoader(width: 34, color: prominent ? Ink.onAccent : Ink.secondary)
                        .transition(.scale(scale: 0.6).combined(with: .opacity))
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, typeSize.isAccessibilitySize ? 8 : 0)
            .frame(minHeight: 34)
            .background(Capsule().fill(prominent ? Ink.accent : Ink.fill))
            .overlay(Capsule().strokeBorder(CardRim.gradient, lineWidth: 0.75))
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(PressStyle(scale: 0.95))
        .disabled(busy)
        .opacity(isEnabled ? 1 : 0.4)
        .animation(Pace.state, value: busy)
        .animation(Pace.state, value: isEnabled)
        .accessibilityLabel(busy ? "\(title), working" : title)
    }
}

// MARK: - Surfaces

/// A card: a pane of dark glass on the night, a little lighter at the top where the light falls on it. It holds rows or one
/// complete thought, never another card.
struct Tile<Content: View>: View {
    var selected = false
    var padding: CGFloat = Metric.cardPadding
    private let content: Content

    init(selected: Bool = false, padding: CGFloat = Metric.cardPadding, @ViewBuilder content: () -> Content) {
        self.selected = selected
        self.padding = padding
        self.content = content()
    }

    private var shape: RoundedRectangle { RoundedRectangle(cornerRadius: Metric.cardRadius, style: .continuous) }

    var body: some View {
        content
            .padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background { pane }
            // Lit from above, like glass: a brighter top edge fading down the sides.
            .overlay(shape.strokeBorder(CardRim.gradient, lineWidth: 0.75).allowsHitTesting(false))
            .overlay(shape.strokeBorder(Ink.accent, lineWidth: 2).opacity(selected ? 1 : 0).allowsHitTesting(false))
            .clipShape(shape)
            .animation(Pace.state, value: selected)
            // Cards settle in as they scroll onto the page, and ease back as they leave it.
            .scrollTransition(.animated(.smooth(duration: 0.35))) { view, phase in
                view.opacity(phase.isIdentity ? 1 : 0.55)
                    .scaleEffect(phase.isIdentity ? 1 : 0.97)
            }
    }

    private var pane: some View {
        shape.fill(Ink.card.opacity(0.66))
            .overlay(shape.fill(LinearGradient(colors: [.white.opacity(0.055), .white.opacity(0)], startPoint: .top, endPoint: .center)))
    }
}

/// The edge of every card and glass panel: light catching the top.
enum CardRim {
    static let gradient = LinearGradient(colors: [.white.opacity(0.26), .white.opacity(0.08), .white.opacity(0.05)],
                                         startPoint: .top, endPoint: .bottom)
}

struct Hairline: View {
    @Environment(\.displayScale) private var displayScale
    var body: some View {
        Rectangle().fill(Ink.separator).frame(height: 1 / displayScale).accessibilityHidden(true)
    }
}

/// The heading above a group of cards.
struct SectionLabel: View {
    let title: String
    var body: some View {
        Text(title).noctis(.section).accessibilityAddTraits(.isHeader)
    }
}

/// A row inside a card: an icon, a title with a line under it, and something at the end.
struct RowItem<Trailing: View>: View {
    let glyph: GlyphData.Name?
    let title: String
    var detail: String?
    var tone: InkRole = .primary
    var glyphTint: Color = Ink.accent
    private let trailing: Trailing
    @ScaledMetric(relativeTo: .body) private var glyphWidth: CGFloat = 30

    init(glyph: GlyphData.Name? = nil, glyphTint: Color = Ink.accent, title: String, detail: String? = nil, tone: InkRole = .primary,
         @ViewBuilder trailing: () -> Trailing) {
        self.glyph = glyph
        self.glyphTint = glyphTint
        self.title = title
        self.detail = detail
        self.tone = tone
        self.trailing = trailing()
    }

    var body: some View {
        HStack(spacing: 14) {
            if let glyph {
                // The words start where the dividers do at the usual text sizes (`Metric.rowInset`).
                LitWell(tint: glyphTint, side: min(glyphWidth, 46)) { Glyph(name: glyph, size: 18, color: glyphTint) }
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(title).noctis(.label, tone).fixedSize(horizontal: false, vertical: true)
                if let detail, !detail.isEmpty {
                    Text(detail).noctis(.small, .secondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .contentTransition(.opacity)
                }
            }
            Spacer(minLength: 8)
            trailing
        }
        .padding(.vertical, 12)
        .padding(.horizontal, Metric.rowPadding)
        .frame(minHeight: 52)
        .contentShape(Rectangle())
    }
}

extension RowItem where Trailing == EmptyView {
    init(glyph: GlyphData.Name? = nil, glyphTint: Color = Ink.accent, title: String, detail: String? = nil, tone: InkRole = .primary) {
        self.init(glyph: glyph, glyphTint: glyphTint, title: title, detail: detail, tone: tone) { EmptyView() }
    }
}

/// The chevron at the end of a row that opens something.
struct Chevron: View {
    var body: some View {
        Image(systemName: "chevron.right")
            .font(.footnote.weight(.semibold))
            .foregroundStyle(Ink.tertiary)
            .accessibilityHidden(true)
    }
}

// MARK: - Notices

struct Notice: View {
    enum Kind { case info, error }
    let text: String
    var kind: Kind = .info
    /// Turns once when it shows, so an error's mark bounces for attention.
    @State private var shown = false

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Image(systemName: kind == .error ? "exclamationmark.circle.fill" : "info.circle")
                .font(.footnote.weight(.semibold))
                .foregroundStyle(kind == .error ? Ink.red : Ink.secondary)
                .symbolEffect(.bounce, value: shown)
                .accessibilityHidden(true)
            Text(text)
                .noctis(.small, kind == .error ? .error : .secondary)
                .fixedSize(horizontal: false, vertical: true)
                .contentTransition(.opacity)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
        .transition(.opacity.combined(with: .move(edge: .top)))
        .onAppear { announce() }
        .onChange(of: text) { _, _ in announce() }
    }
}

extension Notice {
    fileprivate func announce() {
        guard kind == .error else { return }
        shown.toggle()
        AccessibilityNotification.Announcement(text).post()
    }
}

// MARK: - Status

/// A small dot for how NOCTIS is right now: lit when it answers, breathing while the app looks, a ring when it is out of reach.
struct StatusDot: View {
    enum Condition { case online, resting, working, away }
    let condition: Condition
    /// On the night window the ring is white; on a page it is grey.
    var onNight = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var pulse = false

    var body: some View {
        ZStack {
            switch condition {
            case .online:
                Circle().fill(Ink.green)
            case .resting:
                Circle().fill(onNight ? Ink.lamp : Ink.accent)
            case .working:
                Circle().fill(onNight ? Ink.lamp : Ink.accent).opacity(pulse ? 0.35 : 1)
            case .away:
                Circle().strokeBorder(onNight ? Color.white.opacity(0.6) : Ink.secondary, lineWidth: 1.5)
            }
        }
        .frame(width: 9, height: 9)
        .onAppear {
            guard condition == .working, !reduceMotion else { return }
            withAnimation(Pace.ambient(0.9)) { pulse = true }
        }
        .accessibilityHidden(true)
    }
}

// MARK: - Avatar and marks

struct Avatar: View {
    let initial: String
    var size: CGFloat = 38

    var body: some View {
        ZStack {
            Circle()
                .fill(LinearGradient(colors: [Ink.accent.opacity(0.34), Ink.accent.opacity(0.12)], startPoint: .top, endPoint: .bottom))
                .overlay(Circle().strokeBorder(CardRim.gradient, lineWidth: 0.75))
            if initial.isEmpty {
                Image(systemName: "person.fill")
                    .font(.system(size: size * 0.46, weight: .medium))
                    .foregroundStyle(Ink.secondary)
            } else {
                Text(initial.prefix(1).uppercased())
                    .font(.system(size: size * 0.42, weight: .semibold, design: .rounded))
                    .foregroundStyle(Ink.primary)
            }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

/// "offhours": the lowercase wordmark with its amber crescent. The one thing set in Manrope.
struct OffhoursMark: View {
    var body: some View {
        HStack(spacing: 6) {
            CrescentShape().fill(Ink.accent).frame(width: 19, height: 19)
            Text("offhours")
                .font(.custom(ManropeWeight.bold.fontName, size: 19, relativeTo: .title3))
                .tracking(-0.6)
                .foregroundStyle(Ink.primary)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("offhours")
    }
}

// MARK: - Progress through setup

struct StepBar: View {
    let count: Int
    /// Counted from 0.
    let current: Int

    var body: some View {
        HStack(spacing: 6) {
            ForEach(0..<count, id: \.self) { i in
                Capsule()
                    .fill(i <= current ? Ink.accent : Ink.fill)
                    .frame(height: 4)
            }
        }
        .animation(Pace.page, value: current)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Step \(current + 1) of \(count)")
    }
}

// MARK: - Choices

/// A few choices side by side on a strip of glass. The lit plate glides to the one you tap, or follows a finger slid along the
/// strip and stays where it is let go. At the accessibility text sizes, where the words no longer fit beside each other, it is
/// the system's menu.
struct Segmented: View {
    let items: [String]
    @Binding var selection: Int
    var title = "Choose one"
    @Environment(\.dynamicTypeSize) private var size
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Namespace private var space
    /// The choice under the finger while it slides. It becomes the choice only when the finger lifts.
    @State private var over: Int?
    @State private var width: CGFloat = 0
    /// Falls back by itself when the system takes the touch away.
    @GestureState private var sliding = false

    private var shown: Int { over ?? selection }

    var body: some View {
        Group {
            if size.isAccessibilitySize || items.count > 5 {
                Picker(title, selection: $selection) {
                    ForEach(items.indices, id: \.self) { i in Text(items[i]).tag(i) }
                }
                .pickerStyle(.menu)
            } else {
                strip
            }
        }
        .frame(minHeight: 44)
        .onChange(of: shown) { _, _ in Haptics.selection() }
    }

    private var strip: some View {
        HStack(spacing: 0) {
            ForEach(items.indices, id: \.self) { i in cell(i) }
        }
        .background { thumb }
        .padding(4)
        .background(Ink.card.opacity(0.7), in: Capsule())
        .overlay(Capsule().strokeBorder(CardRim.gradient, lineWidth: 0.75).allowsHitTesting(false))
        .contentShape(Capsule())
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
        .simultaneousGesture(slide)
        .onChange(of: sliding) { _, held in if !held { over = nil } }
        .opacity(isEnabled ? 1 : 0.45)
        .animation(reduceMotion ? nil : Pace.settle, value: shown)
        .animation(reduceMotion ? nil : Pace.touch, value: sliding)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(title)
    }

    @ViewBuilder private var thumb: some View {
        if items.indices.contains(shown) {
            LitPlate(shape: Capsule())
                .scaleEffect(sliding && !reduceMotion ? 0.95 : 1)
                .matchedGeometryEffect(id: shown, in: space, isSource: false)
        }
    }

    private func cell(_ i: Int) -> some View {
        let on = i == shown
        return Text(items[i])
            .font(.subheadline.weight(on ? .semibold : .medium))
            .foregroundStyle(on ? Brand.dawn : Ink.secondary)
            .multilineTextAlignment(.center)
            .lineLimit(2)
            .minimumScaleFactor(0.75)
            .padding(.horizontal, 6)
            .padding(.vertical, 4)
            .frame(maxWidth: .infinity, minHeight: 40)
            .contentShape(Rectangle())
            .matchedGeometryEffect(id: i, in: space)
            .onTapGesture { selection = i }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(items[i])
            .accessibilityValue("\(i + 1) of \(items.count)")
            .accessibilityAddTraits(i == selection ? [.isButton, .isSelected] : .isButton)
            .accessibilityAction { selection = i }
            .accessibilityShowsLargeContentViewer { Text(items[i]) }
    }

    private var slide: some Gesture {
        DragGesture(minimumDistance: 8)
            .updating($sliding) { value, held, _ in
                if abs(value.translation.width) > abs(value.translation.height) { held = true }
            }
            .onChanged { value in
                // A finger on its way up or down the page is scrolling, not choosing.
                guard over != nil || abs(value.translation.width) > abs(value.translation.height) else { return }
                over = index(at: value.location.x)
            }
            .onEnded { value in
                let sideways = abs(value.translation.width) > abs(value.translation.height)
                if over != nil || sideways { selection = index(at: value.location.x) }
                over = nil
            }
    }

    private func index(at x: CGFloat) -> Int {
        guard width > 8, !items.isEmpty else { return selection }
        let cell = (width - 8) / CGFloat(items.count)
        return min(max(Int((x - 4) / cell), 0), items.count - 1)
    }
}

// MARK: - Text fields

/// A text field in the app's look. The caller owns the focus state, so a form can move from one field to the next.
struct NoctisField<Tag: Hashable>: View {
    let title: String
    @Binding var text: String
    let tag: Tag
    var focus: FocusState<Tag?>.Binding
    var prompt = ""
    var secure = false
    var keyboard: UIKeyboardType = .default
    var contentType: UITextContentType?
    var capitalization: TextInputAutocapitalization = .never
    var submitLabel: SubmitLabel = .next
    var onSubmit: () -> Void = {}

    @State private var revealed = false

    private var shape: RoundedRectangle { RoundedRectangle(cornerRadius: Metric.fieldRadius, style: .continuous) }

    var body: some View {
        let isFocused = focus.wrappedValue == tag
        VStack(alignment: .leading, spacing: 8) {
            Text(title).noctis(.small, .secondary).accessibilityHidden(true)
            HStack(spacing: 6) {
                entry
                    .noctis(.body)
                    .tint(Ink.accent)
                    .focused(focus, equals: tag)
                    .keyboardType(keyboard)
                    .textContentType(contentType)
                    .textInputAutocapitalization(capitalization)
                    .autocorrectionDisabled()
                    .submitLabel(submitLabel)
                    .onSubmit(onSubmit)
                    .accessibilityLabel(title)
                if secure {
                    Button {
                        let wasFocused = focus.wrappedValue == tag
                        revealed.toggle()
                        if wasFocused { DispatchQueue.main.async { focus.wrappedValue = tag } }
                    } label: {
                        Glyph(name: revealed ? .eyeOff : .eye, size: 21, color: revealed ? Ink.accent : Ink.secondary)
                            .contentTransition(.symbolEffect(.replace))
                            .frame(width: 44, height: 44)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(PressStyle(scale: 0.88))
                    .frame(minWidth: 44, minHeight: 44)
                    .accessibilityLabel(revealed ? "Hide password" : "Show password")
                }
            }
            .padding(.leading, 16)
            .padding(.trailing, secure ? 6 : 16)
            .frame(minHeight: Metric.controlHeight)
            .modifier(LampFocus(shape: shape, on: isFocused))
            .contentShape(shape)
            .onTapGesture { focus.wrappedValue = tag }
        }
    }

    @ViewBuilder private var entry: some View {
        if secure && !revealed {
            SecureField("", text: $text, prompt: Text(prompt).foregroundColor(Ink.tertiary))
        } else {
            TextField("", text: $text, prompt: Text(prompt).foregroundColor(Ink.tertiary))
        }
    }
}

/// A multi-line text box with a count under it.
struct NoctisTextBox: View {
    let title: String
    @Binding var text: String
    let limit: Int
    var prompt = ""
    var minHeight: CGFloat = 120
    @FocusState private var focused: Bool

    private var shape: RoundedRectangle { RoundedRectangle(cornerRadius: Metric.fieldRadius, style: .continuous) }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ZStack(alignment: .topLeading) {
                TextEditor(text: $text)
                    .noctis(.body)
                    .tint(Ink.accent)
                    .scrollContentBackground(.hidden)
                    .focused($focused)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                    .frame(minHeight: minHeight)
                    .accessibilityLabel(title)
                if text.isEmpty {
                    Text(prompt)
                        .noctis(.body, .tertiary)
                        .padding(.horizontal, 17)
                        .padding(.vertical, 16)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                }
            }
            .modifier(LampFocus(shape: shape, on: focused))
            .onChange(of: text) { _, now in
                if now.count > limit { text = String(now.prefix(limit)) }
            }
            HStack {
                Spacer()
                Text("\(text.count) of \(limit)")
                    .noctis(.footnote, text.count >= limit ? .accent : .secondary, tabular: true)
                    .contentTransition(.numericText())
                    .animation(Pace.state, value: text.count)
                    .accessibilityLabel("\(text.count) of \(limit) characters")
            }
        }
    }
}

/// What a field sits in: a dark pane that the lamp shines on while you type in it.
private struct LampFocus: ViewModifier {
    let shape: RoundedRectangle
    let on: Bool

    func body(content: Content) -> some View {
        content
            .background {
                shape.fill(Ink.card)
                    .shadow(color: Brand.amber.opacity(on ? 0.34 : 0), radius: on ? 16 : 4)
            }
            .overlay(shape.strokeBorder(CardRim.gradient, lineWidth: 0.75).opacity(on ? 0 : 1).allowsHitTesting(false))
            .overlay(shape.strokeBorder(Ink.accent, lineWidth: 1.5).opacity(on ? 1 : 0).allowsHitTesting(false))
            .animation(Pace.state, value: on)
    }
}

// MARK: - Shake

/// A short shake from side to side, for a code that wasn't right. Drive `progress` upward by whole numbers.
struct Shake: GeometryEffect {
    var travel: CGFloat = 9
    var shakes: CGFloat = 3
    var progress: CGFloat

    var animatableData: CGFloat {
        get { progress }
        set { progress = newValue }
    }

    func effectValue(size: CGSize) -> ProjectionTransform {
        ProjectionTransform(CGAffineTransform(translationX: travel * sin(progress * .pi * shakes * 2), y: 0))
    }
}
