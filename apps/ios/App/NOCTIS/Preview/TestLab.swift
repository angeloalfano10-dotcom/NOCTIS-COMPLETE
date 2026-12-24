import SwiftUI
import UserNotifications
import NoctisCore

/// The clock the sky and the pages go by. It is the phone's own, except in testing mode, which can move it.
@MainActor @Observable
final class TestLab {
    static let shared = TestLab()

    /// Hours added to the clock the sky and the pages go by.
    var hourShift: Double = 0

    var clock: @Sendable (Date) -> Date {
        let shift: TimeInterval = hourShift * 3600
        let moved: @Sendable (Date) -> Date = { date in date.addingTimeInterval(shift) }
        return moved
    }

    func reset() {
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

#if DEBUG
/// Testing mode, for the team: every part of the app on a real phone, without waiting for Christmas, rain or a night's sleep.
/// Opened by a secret knock on the home page (tap the greeting three times, then NOCTIS three times). It is only in Xcode
/// builds: this page isn't in a build that goes to Apple. Nothing here is sent to NOCTIS.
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
            Button("Make it laugh") { temper(.giggle) }
            Button("Make it cross") { temper(.annoyed) }
            Button("Make it furious") { temper(.furious) }
            Button("Make it yawn") { done("Watch NOCTIS.") { World.shared.face.act(.yawn) } }
            Button("Wink") { done("Watch NOCTIS.") { World.shared.face.act(.wink) } }
            Button("Show “alarm set” on its screen") { done("Look at NOCTIS’s screen.") { World.shared.showAlarm("6:45") } }
        }
    }

    private func temper(_ level: FaceLife.Temper) {
        done("Watch NOCTIS.") {
            World.shared.face.act(level == .giggle ? .giggle : .cross(level == .furious ? 1 : 0.4))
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
            Button("Start a night") {
                guard preview.isOn || sleep.state == .idle else { return }
                dismiss()
                Task {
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
            Text("Sample data gives a week of nights, so the Sleep page and the morning have something to show.")
        }
    }

    // MARK: Sleep page

    private var sleepSection: some View {
        Section("Sleep page") {
            Button("Send the bedtime reminder in 5 seconds") {
                Task { note = await Self.testReminder() ? "Lock the phone and wait." : "Notifications are off for NOCTIS." }
            }
            Button("Open a new alarm at 7:25") { dismiss(); actions.newAlarm(7, 25) }
        }
    }

    static func testReminder() async -> Bool {
        let center = UNUserNotificationCenter.current()
        guard (try? await center.requestAuthorization(options: [.alert, .sound])) == true else { return false }
        let content = UNMutableNotificationContent()
        content.title = "Bed in 30 minutes"
        content.body = "You planned to be in bed by 10:55 PM. Time to put the phone down soon."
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
#endif
