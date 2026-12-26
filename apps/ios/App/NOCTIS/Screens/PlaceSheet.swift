import SwiftUI
import NoctisCore

/// Where tomorrow's forecast is for: search for a town or city and tap it.
struct PlaceSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @Environment(\.preview) private var preview

    private enum Phase: Equatable { case idle, searching, found, failed }
    private enum Tag: Hashable { case query }

    @State private var query = ""
    @State private var results: [Place] = []
    @State private var phase = Phase.idle
    @State private var attempt = 0
    /// The place just tapped: its tick is seen before the sheet goes.
    @State private var chosen: Place?
    @FocusState private var focus: Tag?

    /// Which place the owner picked themselves, so a guessed one can say it is a guess.
    static let chosenKey = "noctis.place.chosen"

    private var trimmedQuery: String { query.trimmed }

    var body: some View {
        SheetPage(title: "Weather in this app", detail: "Search for the town or city you wake up in. This sets the forecast in this app, not on the clock.",
                  onClose: { dismiss() }) {
            VStack(alignment: .leading, spacing: 22) {
                if let place = model.local.place { CurrentPlace(name: place.name) }
                NoctisField(title: "Place", text: $query, tag: Tag.query, focus: $focus, prompt: "Search for a town or city",
                            capitalization: .words, submitLabel: .search, onSubmit: { attempt += 1 })
                outcome.animation(Pace.state, value: phase)
            }
            .arrives(1)
        }
        .task(id: "\(trimmedQuery)#\(attempt)") { await search() }
        .onAppear {
            #if DEBUG
            if Demo.scenario != nil { return }
            #endif
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { focus = .query }
        }
    }

    // MARK: Looking

    private func search() async {
        let q = trimmedQuery
        guard q.count >= 2 else {
            results = []
            phase = .idle
            return
        }
        phase = .searching
        do {
            try await Task.sleep(for: .milliseconds(350))           // wait for the typing to pause
            let found = try await model.searchPlaces(q)
            try Task.checkCancellation()
            results = found
            phase = .found
        } catch is CancellationError {
            return
        } catch {
            guard !Task.isCancelled else { return }
            results = []
            phase = .failed
        }
    }

    // MARK: What came back

    @ViewBuilder private var outcome: some View {
        switch phase {
        case .idle:
            Text("Type at least two letters, then tap the place.").noctis(.small, .secondary).transition(.opacity)
        case .searching:
            HStack(spacing: 12) {
                EyesLoader(width: 40, color: Ink.secondary)
                Text("Searching").noctis(.small, .secondary)
            }
            .accessibilityElement(children: .combine)
            .transition(.opacity)
        case .failed:
            VStack(alignment: .leading, spacing: 12) {
                Notice(text: "The search didn’t work. Check this phone is online, then try again.", kind: .error)
                SmallPill(title: "Try again") { attempt += 1 }
            }
        case .found:
            if results.isEmpty {
                HStack(spacing: 16) {
                    DeviceView(mood: .think, interactive: false, seed: 9)
                        .frame(width: 72)
                        .accessibilityHidden(true)
                    Text("No places match “\(trimmedQuery)”. Try the nearest city, or check the spelling.")
                        .noctis(.small, .secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .transition(.opacity)
            } else {
                Tile(padding: 0) {
                    VStack(spacing: 0) {
                        ForEach(Array(results.enumerated()), id: \.element.id) { index, place in
                            if index > 0 { Hairline().padding(.leading, Metric.rowInset) }
                            row(place).arrives(index, rise: 12)
                        }
                    }
                }
            }
        }
    }

    private func row(_ place: Place) -> some View {
        let on = place == (chosen ?? model.local.place)
        return Button { choose(place) } label: {
            RowItem(glyph: .pin, title: place.name, detail: place.detail) {
                if on { TickMark().transition(.opacity) }
            }
        }
        .buttonStyle(RowPressStyle())
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(on ? [.isButton, .isSelected] : .isButton)
    }

    private func choose(_ place: Place) {
        guard chosen == nil else { return }
        focus = nil
        withAnimation(Pace.state) { chosen = place }
        model.setPlace(place)
        if !preview.isOn { UserDefaults.standard.set(place.id, forKey: Self.chosenKey) }
        Haptics.success()
        Task {
            try? await Task.sleep(for: .milliseconds(520))
            dismiss()
        }
    }
}

/// "Now: Limassol", above the search.
private struct CurrentPlace: View {
    let name: String

    var body: some View {
        HStack(spacing: 8) {
            Glyph(name: .pin, size: 17, color: Ink.accent)
            Text("Now: \(name)").noctis(.label).contentTransition(.opacity)
        }
        .padding(.horizontal, 14)
        .frame(minHeight: 36)
        .background(Capsule().fill(Ink.fill))
        .overlay(Capsule().strokeBorder(CardRim.gradient, lineWidth: 0.75))
        .animation(Pace.state, value: name)
        .accessibilityElement(children: .combine)
    }
}
