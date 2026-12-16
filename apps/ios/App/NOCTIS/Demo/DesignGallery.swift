#if DEBUG
import SwiftUI
import NoctisCore

/// Every piece of the design on one page, for looking at them side by side. Debug builds only: `-NOCTIS_DEMO design`.
struct DesignGallery: View {
    private enum Tag: Hashable { case plain, secret }

    @State private var text = "Maya"
    @State private var secret = "correct horse"
    @State private var choice = 1
    @FocusState private var focus: Tag?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 32) {
                OffhoursMark().padding(.top, 8)
                group("Type") {
                    Text("Own your off hours.").noctis(.display)
                    Text("A title looks like this").noctis(.title)
                    Text("A section heading").noctis(.section)
                    Text("A headline, for a card").noctis(.headline)
                    Text("Body text is the system’s own, at seventeen points, with room to breathe between its lines.").noctis(.body, .secondary)
                    Text("Small text for the second line of a row").noctis(.small, .secondary)
                    Text("The small print under a group of rows").noctis(.footnote, .secondary)
                    Text("9:14 PM · 2 of 5 · 0123456789").noctis(.label, .secondary, tabular: true)
                }
                group("Colour") { swatches }
                group("NOCTIS") {
                    NightWindow {
                        HStack(spacing: 12) {
                            DeviceView(mood: .rest, interactive: false, bloom: 0.5).frame(maxWidth: .infinity)
                            DeviceView(mood: .think, interactive: false, bloom: 0.5, seed: 3).frame(maxWidth: .infinity)
                            DeviceView(mood: .sleep, interactive: false, bloom: 0.3, seed: 5).frame(maxWidth: .infinity)
                        }
                        .padding(20)
                    }
                    HStack(spacing: 24) {
                        EyesLoader(width: 56, color: Ink.primary)
                        EyeDots(color: Ink.accent, dot: 10)
                        Glyph(name: .moon, size: 28, color: Ink.accent)
                        Glyph(name: .voice, size: 28, color: Ink.accent)
                        Glyph(name: .link, size: 28, color: Ink.accent)
                        Glyph(name: .device, size: 28, color: Ink.accent)
                    }
                }
                group("Buttons") {
                    PillButton(title: "Continue") {}
                    GoogleSignInButton {}
                    PillButton(title: "Continue with email", kind: .secondary, icon: .glyph(.mail)) {}
                    PillButton(title: "Unlink NOCTIS", kind: .destructive) {}
                    PillButton(title: "Working", busy: true) {}
                    PillButton(title: "Not now", kind: .quiet) {}
                    HStack(spacing: 10) {
                        SmallPill(title: "Connect", prominent: true) {}
                        SmallPill(title: "Disconnect") {}
                        SmallPill(title: "Busy", busy: true) {}
                    }
                }
                group("Fields") {
                    NoctisField(title: "First name", text: $text, tag: Tag.plain, focus: $focus, prompt: "What NOCTIS calls you")
                    NoctisField(title: "Password", text: $secret, tag: Tag.secret, focus: $focus, prompt: "Your password", secure: true)
                    Segmented(items: ["One sentence", "Short", "More detail"], selection: $choice, title: "Answer length")
                }
                group("Code") { CodeStates() }
                group("State") {
                    HStack(spacing: 20) {
                        label("Online") { StatusDot(condition: .online) }
                        label("Resting") { StatusDot(condition: .resting) }
                        label("Checking") { StatusDot(condition: .working) }
                        label("Away") { StatusDot(condition: .away) }
                    }
                    Notice(text: "NOCTIS isn’t answering right now.")
                    Notice(text: "That email doesn’t look complete.", kind: .error)
                    StepBar(count: 4, current: 1)
                }
                group("Cards") {
                    Tile(padding: 0) {
                        VStack(spacing: 0) {
                            RowItem(glyph: .calendar, title: "Google Calendar", detail: "sam@example.com") { Chevron() }
                            Hairline().padding(.leading, Metric.rowInset)
                            RowItem(glyph: .mail, title: "Gmail", detail: "Not connected") { Chevron() }
                            Hairline().padding(.leading, Metric.rowInset)
                            RowItem(glyph: .trash, glyphTint: Ink.red, title: "Delete account and data", tone: .error)
                        }
                    }
                    Tile(selected: true) {
                        Text("A chosen card has an amber edge.").noctis(.label)
                    }
                    HStack {
                        Avatar(initial: "Sam", size: 44)
                        Avatar(initial: "", size: 44)
                        Island(text: "NOCTIS linked")
                    }
                }
                group("Day, Night, Wake (#11)") {
                    Tile {
                        VStack(alignment: .leading, spacing: 10) {
                            Text("Sunrise glow gradient (RGB24 -> RGB565 documented)")
                                .noctis(.small, .secondary)
                            Capsule()
                                .fill(Ink.sunriseGradient)
                                .frame(height: 14)
                            Text(VisualIdentity.rgb565Limitations.joined(separator: " "))
                                .noctis(.footnote, .tertiary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    LinearGradient(colors: Ink.dawnSkyColors, startPoint: .top, endPoint: .bottom)
                        .frame(height: 72)
                        .clipShape(RoundedRectangle(cornerRadius: Metric.cardRadius, style: .continuous))
                        .overlay(alignment: .bottomLeading) {
                            Text("Wake / Dawn Sky").noctis(.headline, .night).padding(14)
                        }
                }
            }
            .padding(.horizontal, Metric.margin)
            .padding(.bottom, 40)
        }
        .background(Ink.page)
    }

    private func group<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        LabeledSection(title) {
            VStack(alignment: .leading, spacing: 14) { content() }
        }
    }

    private func label<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        HStack(spacing: 8) {
            content()
            Text(title).noctis(.small, .secondary)
        }
    }

    private var swatches: some View {
        let colours: [(String, Color)] = [
            ("Page", Ink.page), ("Card", Ink.card), ("Fill", Ink.fill), ("Accent", Ink.accent),
            ("Night", Ink.night), ("Sky", Ink.sky), ("Lamp", Ink.lamp), ("Red", Ink.red),
        ]
        return LazyVGrid(columns: [GridItem(.adaptive(minimum: 72), spacing: 10)], alignment: .leading, spacing: 10) {
            ForEach(colours, id: \.0) { item in
                VStack(alignment: .leading, spacing: 6) {
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(item.1)
                        .frame(height: 44)
                        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Ink.separator, lineWidth: 1))
                    Text(item.0).noctis(.small, .secondary)
                }
            }
        }
    }
}

/// The code field in each of its states.
private struct CodeStates: View {
    @State private var empty = ""
    @State private var partial = "482"
    @State private var done = "123456"
    @State private var wrong = "123456"
    @FocusState private var focus: Bool

    var body: some View {
        VStack(spacing: 18) {
            CodeInput(code: $empty, phase: .idle, focus: $focus) { _ in }
            CodeInput(code: $partial, phase: .idle, focus: $focus) { _ in }
            CodeInput(code: $done, phase: .success, focus: $focus) { _ in }
            CodeInput(code: $wrong, phase: .failed, focus: $focus) { _ in }
        }
    }
}
#endif
