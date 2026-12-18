import SwiftUI
import UserNotifications
import NoctisCore

/// Testing mode, for the team on TestFlight: every part of the app on a real phone, without waiting for Christmas, rain
/// or a night's sleep. Opened by a secret knock on the home page (tap the greeting three times, then NOCTIS three times),
/// only in TestFlight and Xcode builds, never in the App Store one. Nothing here is sent to NOCTIS.
@MainActor @Observable
final class TestLab {
    static let shared = TestLab()

    /// What NOCTIS wears, instead of today's.
    var season: NoctisSeason?
    /// The sky's weather, instead of the forecast.
    var sky: SkyCondition?
    /// Hours added to the clock the sky and the pages go by.
    var hourShift: Double = 0

    var clock: @Sendable (Date) -> Date {
        let shift: TimeInterval = hourShift * 3600
        let moved: @Sendable (Date) -> Date = { date in date.addingTimeInterval(shift) }
        return moved
    }

    /// The weather the sky should show: the forecast, or the one picked here.
    func weather(over real: CurrentWeather?) -> CurrentWeather? {
        guard let sky else { return real }
        var w = real ?? CurrentWeather(place: "Test sky", condition: sky, temperature: 14)
        w.condition = sky
        return w
    }

    func reset() {
        season = nil
        sky = nil
        hourShift = 0
    }
}

/// The knock that opens testing mode: three taps on the greeting, then three on NOCTIS, each within 1.5 s of the last.
struct TestKnock {
    private var greeting = 0
    private var noctis = 0
    private var last = Date.distantPast

    mutating func tap(_ what: StageKnock, at now: Date = Date()) -> Bool {
        if now.timeIntervalSince(last) > 1.5 { greeting = 0; noctis = 0 }
        last = now
        switch what {
        case .greeting:
            if noctis > 0 { greeting = 0; noctis = 0 }
            greeting += 1
        case .noctis:
            guard greeting >= 3 else { greeting = 0; noctis = 0; return false }
            noctis += 1
        }
        if greeting >= 3 && noctis >= 3 {
            greeting = 0; noctis = 0
            return true
        }
        return false
    }
}

struct TestLabView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.preview) private var preview
    @Environment(\.noctisActions) private var actions
    @Environment(SleepSession.self) private var sleep
    @State private var lab = TestLab.shared
    @State private var note: String?

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Text("Try every part of the app on this phone. Nothing here is sent to NOCTIS. Close the app to forget it all.")
                        .font(.footnote)
                }
                noctisSection
                skySection
                nightSection
                sleepSection
                feelSection
                Section {
                    Button("Put everything back") {
                        lab.reset()
                        Haptics.tap()
                        note = "Back to normal."
                    }
                }
            }
            .navigationTitle("Testing mode")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
            .overlay(alignment: .bottom) {
                if let note {
                    Text(note).font(.subheadline.weight(.semibold))
                        .padding(.horizontal, 16).padding(.vertical, 10)
                        .background(.thinMaterial, in: Capsule())
                        .padding(.bottom, 20)
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                        .task(id: note) {
                            try? await Task.sleep(for: .seconds(2))
                            withAnimation { self.note = nil }
                        }
                }
            }
            .animation(.snappy, value: note)
        }
    }

    // MARK: NOCTIS

    private var noctisSection: some View {
        Section("NOCTIS") {
            Picker("Outfit", selection: Binding(get: { lab.season }, set: { lab.season = $0 })) {
                Text("Today’s").tag(NoctisSeason?.none)
                Text("Nothing").tag(NoctisSeason?.some(.none))
                Text("Christmas").tag(NoctisSeason?.some(.christmas))
                Text("New Year").tag(NoctisSeason?.some(.newYear))
                Text("Valentine’s").tag(NoctisSeason?.some(.valentine))
                Text("Easter").tag(NoctisSeason?.some(.easter))
                Text("Halloween").tag(NoctisSeason?.some(.halloween))
                Text("Summer").tag(NoctisSeason?.some(.summer))
            }
            Button("Make him laugh") { temper(.giggle) }
            Button("Make him cross") { temper(.annoyed) }
            Button("Make him furious (red, steam)") { temper(.furious) }
            Button("Do one of his quirks") { done("Watch NOCTIS.") { NoctisScene.shared.testQuirk() } }
            Button("Show “alarm set” on his screen") {
                done("Look at NOCTIS’s screen.") { NoctisScene.shared.showAlarmSet(time: "6:45", suffix: "AM") }
            }
            Button("Lift off and land again") {
                done("Watch the sill.") {
                    NoctisScene.shared.liftOff()
                    DispatchQueue.main.asyncAfter(deadline: .now() + 1.6) { NoctisScene.shared.land(animated: true) }
                }
            }
        }
    }

    private func temper(_ level: NoctisScene.Temper) {
        done("Watch NOCTIS.") {
            NoctisScene.shared.testTemper(level)
            Haptics.poke(level)
        }
    }

    /// Closes the sheet, then does `action` once the home page shows again.
    private func done(_ message: String, _ action: @escaping @MainActor () -> Void) {
        dismiss()
        Task {
            try? await Task.sleep(for: .milliseconds(650))
            action()
        }
        note = message
    }

    // MARK: Sky

    private var skySection: some View {
        Section {
            Picker("Weather", selection: Binding(get: { lab.sky }, set: { lab.sky = $0 })) {
                Text("Live").tag(SkyCondition?.none)
                ForEach(SkyCondition.allCases, id: \.self) { c in Text(c.words).tag(SkyCondition?.some(c)) }
            }
            VStack(alignment: .leading) {
                Text("Clock: \(Date().addingTimeInterval(lab.hourShift * 3600).formatted(date: .omitted, time: .shortened))"
                     + (lab.hourShift == 0 ? " (now)" : ""))
                Slider(value: Binding(get: { lab.hourShift }, set: { lab.hourShift = ($0 * 4).rounded() / 4 }), in: -12...12)
            }
        } header: {
            Text("Sky and time")
        } footer: {
            Text("Moves the sky, the sun and the greetings. Alarms on NOCTIS keep the real time.")
        }
    }

    // MARK: Nights

    private var nightSection: some View {
        Section {
            Toggle("Sample data", isOn: Binding(get: { preview.isOn }, set: { on in
                dismiss()
                if on { preview.start() } else { preview.leave() }
            }))
            Button("Start a night (the trip to space)") {
                guard preview.isOn || sleep.state == .idle else { return }
                dismiss()
                Task {
                    try? await Task.sleep(for: .milliseconds(650))
                    NoctisScene.shared.liftOff()
                    SpaceNight.prepare(season: NoctisStageView.season)
                    try? await Task.sleep(for: .milliseconds(650))
                    await sleep.start()
                }
            }
            .disabled(sleep.state != .idle)
            Button("Open the morning with last night") {
                guard let last = sleep.book.latest else { note = "No nights yet. Turn on sample data."; return }
                dismiss()
                Task {
                    try? await Task.sleep(for: .milliseconds(650))
                    sleep.showMorning(for: last)
                }
            }
            .disabled(sleep.state != .idle)
        } header: {
            Text("Nights")
        } footer: {
            Text("Sample data gives a week of nights, so the Sleep page, the streak and the morning have something to show.")
        }
    }

    // MARK: Sleep page

    private var sleepSection: some View {
        Section("Sleep page") {
            Button("Send the bedtime reminder in 5 seconds") {
                Task { note = await Self.testReminder() ? "Lock the phone and wait." : "Notifications are off for NOCTIS." }
            }
            Button("Open a new alarm at 7:25") { dismiss(); actions.newAlarm(7, 25) }
            Button("Forget what I said I’d try") { Trials.shared.forgetAll(); note = "Cleared." }
        }
    }

    static func testReminder() async -> Bool {
        let center = UNUserNotificationCenter.current()
        guard (try? await center.requestAuthorization(options: [.alert, .sound])) == true else { return false }
        let content = UNMutableNotificationContent()
        content.title = "Bed in 30 minutes"
        content.body = "In bed by 10:55 PM keeps your 3-night streak going. Time to put the phone down soon."
        content.sound = .default
        let request = UNNotificationRequest(identifier: "noctis.test.bedtime", content: content,
                                            trigger: UNTimeIntervalNotificationTrigger(timeInterval: 5, repeats: false))
        try? await center.add(request)
        return true
    }

    // MARK: Haptics

    private var feelSection: some View {
        Section("Haptics") {
            Button("Tap") { Haptics.tap() }
            Button("Success") { Haptics.success() }
            Button("Warning") { Haptics.warning() }
            Button("Landing bump") { Haptics.land() }
            Button("Furious") { Haptics.poke(.furious) }
        }
    }
}
