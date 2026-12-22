import SwiftUI
import NoctisCore

// The small parts the NOCTIS tab, Settings and the pages inside them are made of.

// MARK: - Light

/// An icon in a small well with a lamp on it: the start of every row.
struct LitWell<Icon: View>: View {
    let tint: Color
    let side: CGFloat
    private let icon: Icon

    init(tint: Color = Ink.accent, side: CGFloat = 30, @ViewBuilder icon: () -> Icon) {
        self.tint = tint
        self.side = side
        self.icon = icon()
    }

    private var shape: RoundedRectangle { RoundedRectangle(cornerRadius: side * 0.3, style: .continuous) }

    var body: some View {
        icon
            .frame(width: side, height: side)
            .background {
                shape.fill(LinearGradient(colors: [tint.opacity(0.26), tint.opacity(0.10)], startPoint: .top, endPoint: .bottom))
            }
            .overlay(shape.strokeBorder(CardRim.gradient, lineWidth: 0.75))
            .accessibilityHidden(true)
    }
}

/// The lit plate behind whatever is chosen. One plate glides from choice to choice; it never blinks on and off.
struct LitPlate<S: InsettableShape>: View {
    let shape: S

    var body: some View {
        shape
            .fill(LinearGradient(colors: [Brand.dawn.opacity(0.26), Brand.amber.opacity(0.13)], startPoint: .top, endPoint: .bottom))
            .overlay(shape.strokeBorder(LinearGradient(colors: [Brand.dawn.opacity(0.75), Brand.dawn.opacity(0.28)],
                                                       startPoint: .top, endPoint: .bottom), lineWidth: 1))
            .shadow(color: Brand.amber.opacity(0.2), radius: 10, y: 2)
            .accessibilityHidden(true)
    }
}

/// A tick that draws itself when it appears.
struct TickMark: View {
    var size: CGFloat = 15
    var color: Color = Ink.accent
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var drawn: CGFloat = 0

    var body: some View {
        DrawnTick(drawn: drawn)
            .stroke(color, style: StrokeStyle(lineWidth: max(1.8, size * 0.16), lineCap: .round, lineJoin: .round))
            .frame(width: size, height: size * 0.74)
            .accessibilityHidden(true)
            .onAppear {
                withAnimation(reduceMotion ? nil : .easeOut(duration: 0.32).delay(0.06)) { drawn = 1 }
            }
    }
}

/// "Saved", with its tick: what stands where the Save button was.
struct SavedMark: View {
    var body: some View {
        HStack(spacing: 8) {
            TickMark(size: 12)
            Text("Saved").noctis(.small, .secondary)
        }
        .frame(minHeight: 44)
        .accessibilityElement(children: .combine)
        .transition(.opacity)
    }
}

// MARK: - Rows

/// A row of a page of settings, laid out like `RowItem`, with any of the system's symbols. Its second line is the choice as
/// it is now, so the page can be read without opening anything. `lit` sets that line in lamplight: something is waiting there.
struct SettingsRow<Trailing: View>: View {
    let symbol: String
    let title: String
    let detail: String
    let lit: Bool
    private let trailing: Trailing
    @ScaledMetric(relativeTo: .body) private var well: CGFloat = 30

    init(symbol: String, title: String, detail: String = "", lit: Bool = false, @ViewBuilder trailing: () -> Trailing) {
        self.symbol = symbol
        self.title = title
        self.detail = detail
        self.lit = lit
        self.trailing = trailing()
    }

    var body: some View {
        HStack(spacing: 14) {
            LitWell(side: min(well, 46)) {
                Image(systemName: symbol)
                    .font(.system(size: min(well, 46) * 0.5, weight: .medium))
                    .foregroundStyle(Ink.accent)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(title).noctis(.label).fixedSize(horizontal: false, vertical: true)
                if !detail.isEmpty {
                    Text(detail).noctis(.small, lit ? .accent : .secondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .contentTransition(.opacity)
                }
            }
            Spacer(minLength: 8)
            trailing
        }
        .padding(.vertical, 12)
        .padding(.horizontal, Metric.rowPadding)
        .frame(minHeight: 60)
        .contentShape(Rectangle())
        .animation(Pace.state, value: detail)
    }
}

/// The line between two rows with icons.
struct RowDivider: View {
    var body: some View { Hairline().padding(.leading, Metric.rowInset) }
}

/// A fact with its value at the end, for the page that is only read.
struct FactRow: View {
    let title: String
    let value: String

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                Text(title).noctis(.label)
                Spacer(minLength: 12)
                Text(value).noctis(.label, .secondary, tabular: true)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(title).noctis(.label)
                Text(value).noctis(.small, .secondary, tabular: true)
            }
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal, Metric.rowPadding)
        .padding(.vertical, 10)
        .frame(minHeight: 50)
        .accessibilityElement(children: .combine)
    }
}

// MARK: - Connections

/// The top of a connection's card: its icon, its name and how it stands, and the button. When NOCTIS or the phone confirms the
/// connection, rings of lamplight spread from the icon and a tick draws itself on it.
struct ConnectionHeader<Action: View>: View {
    let glyph: GlyphData.Name
    let title: String
    let subtitle: String
    /// Nil while it isn't known yet, so hearing about an old connection isn't celebrated as a new one.
    let linked: Bool?
    private let action: Action
    @State private var rings = 0

    init(glyph: GlyphData.Name, title: String, subtitle: String, linked: Bool?, @ViewBuilder action: () -> Action) {
        self.glyph = glyph
        self.title = title
        self.subtitle = subtitle
        self.linked = linked
        self.action = action()
    }

    var body: some View {
        HStack(alignment: .top, spacing: 14) {
            well
            // Words and button side by side. When they don't fit (a long address, a narrow phone, a large text size) the
            // button goes under the words, lined up with them.
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 0) {
                    words(oneLine: true)
                    Spacer(minLength: 8)
                    action
                }
                .frame(minHeight: 44)
                VStack(alignment: .leading, spacing: 8) {
                    words(oneLine: false)
                    action
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .animation(Pace.settle, value: linked)
        .onChange(of: linked) { old, now in
            guard old == false, now == true else { return }
            rings += 1
            Haptics.success()
        }
    }

    private var well: some View {
        LitWell(side: 44) { Glyph(name: glyph, size: 22, color: Ink.accent) }
            .overlay(alignment: .bottomTrailing) {
                if linked == true {
                    TickMark(size: 9, color: Ink.onAccent)
                        .frame(width: 19, height: 19)
                        .background(Circle().fill(Ink.accent))
                        .overlay(Circle().strokeBorder(Brand.night, lineWidth: 1.5))
                        .offset(x: 5, y: 5)
                        .transition(.scale(scale: 0.3).combined(with: .opacity))
                }
            }
            .overlay { LampRings(trigger: rings).frame(width: 130, height: 130) }
            .accessibilityHidden(true)
    }

    private func words(oneLine: Bool) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            // On one line both stay whole, so they only sit beside the button when they truly fit; otherwise they wrap.
            Text(title).noctis(.label)
                .fixedSize(horizontal: oneLine, vertical: true)
            Text(subtitle).noctis(.small, .secondary)
                .lineLimit(oneLine ? 1 : nil)
                .fixedSize(horizontal: oneLine, vertical: true)
                .contentTransition(.opacity)
        }
        .accessibilityElement(children: .combine)
    }
}

// MARK: - What the rows say

extension AppModel {
    /// "Warm, female".
    var talkingSummary: String {
        "\(local.ai.personality.rawValue), \(VoicePicker.gender(local.ai.voice).lowercased())"
    }

    /// What is connected, by name: "Google Calendar, Gmail, Limassol".
    var connectionSummary: String {
        var parts: [String] = []
        if remote?.calendar.linked == true { parts.append("Google Calendar") }
        if appleCalendarOn { parts.append("Apple Calendar") }
        if remote?.gmail.linked == true { parts.append("Gmail") }
        if let place = local.place { parts.append(place.name) }
        if !parts.isEmpty { return parts.joined(separator: ", ") }
        if linked && remote == nil { return reach == .checking ? "Checking" : "NOCTIS isn’t answering" }
        return "Nothing connected yet"
    }

    /// The software NOCTIS runs, or what is happening to it.
    var softwareSummary: String {
        guard let fw = firmware else { return linked && remote == nil && reach == .checking ? "Checking" : "Not reported yet" }
        if fw.updateReady { return "Update ready" }
        switch fw.phase {
        case .checking: return "Looking for an update"
        case .queued: return "Update waiting"
        case .installing: return "Installing"
        case .trial: return "Checking new software"
        default: return "Version \(fw.version)"
        }
    }

    /// Whether the clock can be reached right now, itself and not only its service.
    var clockAnswers: Bool { reach == .online && remote?.boardOffline != true }
}
