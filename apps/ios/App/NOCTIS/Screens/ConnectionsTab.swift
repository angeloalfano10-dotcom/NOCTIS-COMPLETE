import SwiftUI
import NoctisCore

/// Google Calendar and Gmail through NOCTIS, Apple Calendar from this iPhone, the people NOCTIS may email, and the place
/// for tomorrow's forecast.
struct ConnectionsTab: View {
    @Environment(AppModel.self) private var model
    @Environment(SleepSession.self) private var sleep
    @Environment(\.noctisActions) private var actions
    /// Opened from the NOCTIS tab.
    var pushed = false

    var body: some View {
        TabPage(title: "Connections", pushed: pushed) {
            PageIntro("Say “move my dentist to Friday” or “tell Maya I’m late”. NOCTIS uses these to do it. Disconnect any time.")
                .arrives(0)
            if model.linked {
                if model.reach == .offline {
                    Notice(text: "\(model.reachNote ?? "NOCTIS isn’t answering right now.") Connecting waits until it’s back.")
                }
                LabeledSection("Calendar") { calendar }.arrives(1)
                LabeledSection("Email") { email }.arrives(2)
            } else {
                unlinked.arrives(1)
                LabeledSection("Calendar") {
                    VStack(spacing: 12) {
                        AppleCalendarCard()
                        UpcomingTile()
                    }
                }
                .arrives(2)
            }
            LabeledSection("Apple Health") { ExternalHealthCard(referenceNight: sleep.book.latest) }.arrives(3)
            LabeledSection("Weather") { weather }.arrives(4)
        }
    }

    // MARK: Not linked

    private var unlinked: some View {
        Tile {
            VStack(alignment: .leading, spacing: 16) {
                HStack(alignment: .top, spacing: 14) {
                    LitWell(side: 44) { Glyph(name: .link, size: 22, color: Ink.accent) }
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Link your NOCTIS first").noctis(.headline).fixedSize(horizontal: false, vertical: true)
                        Text("Google Calendar and Gmail connect to NOCTIS, not to this phone. Apple Calendar works now, below.")
                            .noctis(.small, .secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                PillButton(title: "Link NOCTIS", kind: .secondary) { actions.tab(.device) }
            }
        }
    }

    // MARK: Calendar

    private var calendar: some View {
        VStack(spacing: 12) {
            AccountCard(toolkit: .calendar,
                        why: "NOCTIS tells you what’s first in the morning, and adds or moves plans when you ask. It reads titles and times.",
                        glyph: .calendar) {
                EmptyView()
            }
            AppleCalendarCard()
            UpcomingTile()
        }
    }

    // MARK: Email

    private var email: some View {
        AccountCard(toolkit: .gmail,
                    why: "So NOCTIS can send a short note for you, only to the people below. It reads each note back and asks before it sends. It doesn’t read your inbox.",
                    glyph: .mail) {
            VStack(alignment: .leading, spacing: 14) {
                peopleRow
                if let notes = model.remote?.notes, !notes.isEmpty, model.remote?.gmail.linked == true {
                    VStack(alignment: .leading, spacing: 10) {
                        Text("Recent notes").noctis(.eyebrow, .secondary)
                        ForEach(Array(notes.prefix(5).enumerated()), id: \.offset) { _, note in
                            NoteRow(note: note)
                        }
                    }
                }
            }
        }
    }

    /// The way to the list of people: a row of this card under a line, not a box inside it.
    private var peopleRow: some View {
        VStack(spacing: 6) {
            Hairline()
            Button(action: actions.people) {
                HStack(spacing: 14) {
                    LitWell { Glyph(name: .people, size: 18, color: Ink.accent) }
                    VStack(alignment: .leading, spacing: 2) {
                        Text("People NOCTIS can email").noctis(.label).fixedSize(horizontal: false, vertical: true)
                        Text(peopleLine).noctis(.small, .secondary)
                            .fixedSize(horizontal: false, vertical: true)
                            .contentTransition(.opacity)
                    }
                    Spacer(minLength: 8)
                    Chevron()
                }
                .frame(minHeight: 56)
                .contentShape(Rectangle())
            }
            .buttonStyle(RowPressStyle())
            .accessibilityElement(children: .combine)
            .accessibilityHint("Opens the list")
        }
        .animation(Pace.state, value: peopleLine)
    }

    private var peopleLine: String {
        let names = model.local.contacts.map(\.name)
        let list: String
        switch names.count {
        case 0: return "Nobody yet. Add the people you message most."
        case 1...3: list = names.joined(separator: ", ")
        default: list = names.prefix(2).joined(separator: ", ") + " and \(names.count - 2) more"
        }
        return model.local.contactsPending ? list + ". Waiting to reach NOCTIS." : list
    }

    // MARK: Weather

    private var weather: some View {
        VStack(alignment: .leading, spacing: 12) {
            Button(action: actions.place) {
                Tile(padding: 0) {
                    RowItem(glyph: .sun, title: model.local.place?.name ?? "Choose a place",
                            detail: model.local.place.map { $0.detail.isEmpty ? "For tomorrow’s forecast in this app" : $0.detail }
                                ?? "For tomorrow’s forecast in this app") { Chevron() }
                }
            }
            .buttonStyle(RowPressStyle())
            .accessibilityElement(children: .combine)
            .accessibilityHint("Choose where the forecast is for")
            Footnote("Forecasts come from Open-Meteo. It gets the town you search for and the coordinates of your place. Until you choose, the app starts with the city in your phone’s time zone. NOCTIS finds its own weather.")
        }
    }
}

// MARK: - The next days on the calendar

/// The next days from every connected calendar, Google's and Apple's together, in a card of its own.
private struct UpcomingTile: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        if model.remote?.calendar.linked == true || model.appleCalendarOn {
            Tile {
                VStack(alignment: .leading, spacing: 12) {
                    Text("Coming up").noctis(.label).accessibilityAddTraits(.isHeader)
                    EventList()
                }
            }
        }
    }
}

/// What's coming up, by day.
private struct EventList: View {
    @Environment(AppModel.self) private var model
    @Environment(\.noctisNow) private var adjustNow
    @ScaledMetric(relativeTo: .footnote) private var timeWidth: CGFloat = 62

    private struct Day: Identifiable {
        let key: String
        let events: [CalendarEvent]
        var id: String { key }
    }

    /// The first six events, grouped by the day they fall on, in the order they come.
    private func days(_ events: [CalendarEvent]) -> [Day] {
        var order: [String] = []
        var byDay: [String: [CalendarEvent]] = [:]
        for event in events.prefix(6) {
            if byDay[event.date] == nil { order.append(event.date) }
            byDay[event.date, default: []].append(event)
        }
        return order.map { Day(key: $0, events: byDay[$0] ?? []) }
    }

    var body: some View {
        content
            .animation(Pace.state, value: model.events?.count)
    }

    @ViewBuilder private var content: some View {
        if let events = model.events {
            if events.isEmpty {
                Text("Nothing in the next week.").noctis(.small, .secondary)
            } else {
                VStack(alignment: .leading, spacing: 16) {
                    ForEach(Array(days(events).enumerated()), id: \.element.id) { index, day in
                        VStack(alignment: .leading, spacing: 8) {
                            Text(Words.dayLabel(day.key, now: adjustNow(Date()))).noctis(.eyebrow, .accent)
                            ForEach(day.events) { event in
                                HStack(alignment: .firstTextBaseline, spacing: 12) {
                                    Text(event.time).noctis(.small, .secondary, tabular: true)
                                        .frame(width: timeWidth, alignment: .leading)
                                    Text(event.title).noctis(.label).fixedSize(horizontal: false, vertical: true)
                                    Spacer(minLength: 0)
                                }
                                .accessibilityElement(children: .combine)
                            }
                        }
                        .arrives(index, rise: 10)
                    }
                }
            }
        } else if model.reach == .offline {
            Text("Can’t reach NOCTIS right now.").noctis(.small, .secondary)
        } else {
            HStack(spacing: 12) {
                EyesLoader(width: 40, color: Ink.secondary)
                Text("Looking at your calendar").noctis(.small, .secondary)
            }
            .accessibilityElement(children: .combine)
        }
    }
}

/// One note NOCTIS sent: who it went to, what it was about, and when.
private struct NoteRow: View {
    let note: Note

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text("To \(note.to): \(note.subject)")
                .noctis(.small)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 4)
            Text(note.at).noctis(.small, .secondary, tabular: true)
        }
        .accessibilityElement(children: .combine)
    }
}
