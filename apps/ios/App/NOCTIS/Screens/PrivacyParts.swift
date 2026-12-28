import SwiftUI
import NoctisCore

/// The privacy notice in four parts, written once so the consent sheet and Settings > Account & Privacy say the same
/// thing as docs/PRIVACY_POLICY.md. Change the notice and this together.
enum PrivacyPart: String, CaseIterable, Identifiable {
    case shared, receivers, kept, choices

    var id: String { rawValue }

    var title: String {
        switch self {
        case .shared: return "What is shared"
        case .receivers: return "Who receives it"
        case .kept: return "How long it’s kept"
        case .choices: return "Your choices"
        }
    }

    var glyph: GlyphData.Name {
        switch self {
        case .shared: return .send
        case .receivers: return .people
        case .kept: return .lock
        case .choices: return .check
        }
    }

    struct Line: Identifiable {
        let glyph: GlyphData.Name
        let title: String
        let detail: String
        var id: String { title }
    }

    var lines: [Line] {
        switch self {
        case .shared:
            return [
                Line(glyph: .person, title: "About you",
                     detail: "What NOCTIS should call you, how it speaks, and anything you tell it about yourself."),
                Line(glyph: .mail, title: "Your account",
                     detail: "Your name and email address, if you signed in. Nothing if you use the app without an account."),
                Line(glyph: .people, title: "People",
                     detail: "Names and email addresses of the people NOCTIS may write to for you."),
                Line(glyph: .calendar, title: "Calendar and email",
                     detail: "Only if you connect them. From Google Calendar or Apple Calendar on this iPhone, NOCTIS gets event titles and times. With Gmail it sends notes you have approved; it doesn’t read your inbox."),
                Line(glyph: .moon, title: "Alarms and room sound levels",
                     detail: "No wake word: you hold NOCTIS’s face to start a conversation, and it may listen for a follow-up until the conversation ends. Alarms sync both ways. During a tracked night it sends room sound levels and burst counts, never audio."),
            ]
        case .receivers:
            return [
                Line(glyph: .device, title: "NOCTIS’s own online service",
                     detail: "Run by offhours on Cloudflare. Messages are locked on this phone and only this service can open them, to keep your NOCTIS up to date."),
                Line(glyph: .voice, title: Disclosure.assistantHeading,
                     detail: "NOCTIS talks through an online voice and chat service run by another company. Parts of what you share are passed to it so NOCTIS can answer as you asked. Its answers are written by an AI service."),
                Line(glyph: .link, title: Disclosure.googleService,
                     detail: "If you connect Calendar or Gmail, Google asks you first. The connection is held by NOCTIS’s own service, never by another company, and you can disconnect any time."),
                Line(glyph: .calendar, title: "Apple Calendar",
                     detail: "If you connect it, iOS asks you first. This iPhone reads it and sends the next two days’ titles and times to NOCTIS’s own service. Apple isn’t sent anything."),
                Line(glyph: .person, title: "Google Firebase",
                     detail: "If you make an account, it keeps your name, email address and how you signed in."),
                Line(glyph: .sun, title: "Open-Meteo",
                     detail: "Gets the place for your forecast and this phone’s network address. No account is involved."),
            ]
        case .kept:
            return [
                Line(glyph: .lock, title: "On this phone",
                     detail: "Until you delete your account, clear the data or uninstall the app. Up to 90 nights of sleep estimates."),
                Line(glyph: .device, title: "At NOCTIS’s service",
                     detail: "Your settings, people and Google connection, until you turn off sharing or delete your account. Then they are deleted."),
                Line(glyph: .moon, title: "On NOCTIS",
                     detail: "The latest night’s readings, until the next night starts or NOCTIS restarts."),
            ]
        case .choices:
            return [
                Line(glyph: .shield, title: "Turn off sharing",
                     detail: "NOCTIS’s service deletes what you told it and your Google connection, and this phone is unlinked."),
                Line(glyph: .calendar, title: "Disconnect a calendar",
                     detail: "In Calendar and email. Google access is removed at Google too; Apple Calendar events are dropped from NOCTIS."),
                Line(glyph: .trash, title: "Delete everything",
                     detail: "Settings > Account & Privacy > Delete account and data. Your account, this phone’s copy and the service’s copy are deleted. If the service can’t be reached, the app tells you, and we delete its copy when you write to us."),
                Line(glyph: .mail, title: "Ask us",
                     detail: "To see, correct, move or delete what we hold: hello@offhours.tech. We answer within one month."),
            ]
        }
    }
}

/// One part, every line showing. Used where the owner is asked to agree, so nothing that matters is behind a tap.
struct PrivacyPartList: View {
    let part: PrivacyPart

    var body: some View {
        Tile(padding: 0) {
            VStack(spacing: 0) {
                ForEach(Array(part.lines.enumerated()), id: \.element.id) { index, line in
                    if index > 0 { Hairline().padding(.leading, Metric.rowInset) }
                    RowItem(glyph: line.glyph, title: line.title, detail: line.detail)
                }
            }
        }
    }
}

/// A row that opens and closes in place. VoiceOver reads it as a button and says whether it is expanded or collapsed.
struct DropdownRow<Content: View>: View {
    let glyph: GlyphData.Name?
    let title: String
    @Binding var open: Bool
    private let content: Content
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(glyph: GlyphData.Name? = nil, title: String, open: Binding<Bool>, @ViewBuilder content: () -> Content) {
        self.glyph = glyph
        self.title = title
        _open = open
        self.content = content()
    }

    var body: some View {
        VStack(spacing: 0) {
            Button {
                withAnimation(reduceMotion ? Pace.state : Pace.page) { open.toggle() }
            } label: {
                RowItem(glyph: glyph, title: title) {
                    Image(systemName: "chevron.down")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(open ? Ink.accent : Ink.tertiary)
                        .rotationEffect(.degrees(open ? 180 : 0))
                        .accessibilityHidden(true)
                }
            }
            .buttonStyle(RowPressStyle())
            .accessibilityLabel(title)
            .accessibilityValue(open ? "Expanded" : "Collapsed")
            .accessibilityHint(open ? "Double-tap to close." : "Double-tap to read.")
            if open {
                content
                    .padding(.bottom, 8)
                    .transition(.opacity)
            }
        }
    }
}

/// The four parts as dropdowns in one card, for Settings > Account & Privacy.
struct PrivacyDropdowns: View {
    @State private var open: Set<PrivacyPart> = []

    var body: some View {
        Tile(padding: 0) {
            VStack(spacing: 0) {
                ForEach(Array(PrivacyPart.allCases.enumerated()), id: \.element) { index, part in
                    if index > 0 { RowDivider() }
                    DropdownRow(glyph: part.glyph, title: part.title, open: binding(part)) {
                        VStack(alignment: .leading, spacing: 10) {
                            ForEach(part.lines) { line in
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(line.title).noctis(.label)
                                    Text(line.detail).noctis(.small, .secondary).fixedSize(horizontal: false, vertical: true)
                                }
                                .accessibilityElement(children: .combine)
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.leading, Metric.rowInset)
                        .padding(.trailing, Metric.rowPadding)
                    }
                }
            }
        }
    }

    private func binding(_ part: PrivacyPart) -> Binding<Bool> {
        Binding(get: { open.contains(part) },
                set: { if $0 { open.insert(part) } else { open.remove(part) } })
    }
}

/// The full notice, always on screen wherever privacy is: never inside a dropdown.
struct PrivacyNoticeRow: View {
    @Environment(\.openURL) private var openURL

    var body: some View {
        Button { openURL(Legal.privacy) } label: {
            RowItem(glyph: .shield, title: "Privacy notice", detail: "offhours.tech/privacy") { Chevron() }
        }
        .buttonStyle(RowPressStyle())
        .accessibilityLabel("Privacy notice")
        .accessibilityValue("offhours.tech/privacy")
        .accessibilityHint("Opens the full notice in Safari.")
    }
}
