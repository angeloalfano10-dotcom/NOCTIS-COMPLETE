import AVFoundation
import Combine
import NoctisCore
import SwiftUI

/// These are previews on this phone. They never send a command or change the clock's volume.
@MainActor
struct AlarmTonePicker: View {
    @Binding var tone: Int?
    let canKeepClockTone: Bool

    @Environment(\.scenePhase) private var scenePhase
    @StateObject private var preview = AlarmTonePreview()

    @Environment(\.accessibilityReduceMotion) private var reduced

    private func soundRow(_ index: Int?, title: String) -> some View {
        Button {
            tone = index
            Haptics.selection()
        } label: {
            VStack(spacing: 0) {
                HStack {
                    Text(title).noctis(.label)
                    Spacer()
                    if tone == index {
                        Image(systemName: "checkmark")
                            .foregroundStyle(Ink.accent)
                            .transition(.scale.combined(with: .opacity))
                    }
                }
                .frame(minHeight: 44)
                Hairline()
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(RowPressStyle())
        .accessibilityAddTraits(tone == index ? .isSelected : [])
        .animation(reduced ? nil : Pace.state, value: tone)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if canKeepClockTone {
                soundRow(nil, title: "Keep NOCTIS sound")
            }
            ForEach(DeviceAlarm.tones.indices, id: \.self) { i in
                soundRow(i, title: DeviceAlarm.tones[i])
            }

            if let index = tone, DeviceAlarm.tones.indices.contains(index) {
                SmallPill(title: preview.isPlaying ? "Stop preview" : "Preview \(DeviceAlarm.tones[index]) on iPhone") {
                    if preview.isPlaying { preview.stop() } else { preview.play(index) }
                }
                .accessibilityIdentifier("alarm.preview")
                if preview.failed {
                    Footnote("Preview unavailable. You can still save this alarm.")
                }
            } else {
                Footnote("Sound set on NOCTIS. Changing the time keeps that sound. Choose a new sound here to replace it.")
            }
        }
        .onChange(of: tone) { _, _ in preview.stop() }
        .onChange(of: scenePhase) { _, phase in if phase != .active { preview.stop() } }
        .onReceive(NotificationCenter.default.publisher(for: AVAudioSession.interruptionNotification)) { _ in
            preview.stop()
        }
        .onDisappear { preview.stop() }
    }
}

@MainActor
private final class AlarmTonePreview: NSObject, ObservableObject, AVAudioPlayerDelegate {
    @Published private(set) var isPlaying = false
    @Published private(set) var failed = false
    private var player: AVAudioPlayer?

    func play(_ index: Int) {
        stop()
        guard DeviceAlarm.tones.indices.contains(index),
              let url = Bundle.main.url(forResource: "tone\(index)", withExtension: "m4a"),
              let sound = try? AVAudioPlayer(contentsOf: url) else {
            failed = true
            return
        }
        sound.delegate = self
        guard sound.play() else {
            failed = true
            return
        }
        player = sound
        isPlaying = true
    }

    func stop() {
        player?.delegate = nil
        player?.stop()
        player = nil
        isPlaying = false
        failed = false
    }

    nonisolated func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        finished(ObjectIdentifier(player), success: flag)
    }

    nonisolated func audioPlayerDecodeErrorDidOccur(_ player: AVAudioPlayer, error: Error?) {
        finished(ObjectIdentifier(player), success: false)
    }

    private nonisolated func finished(_ id: ObjectIdentifier, success: Bool) {
        Task { @MainActor [weak self] in
            guard let self, let current = self.player, ObjectIdentifier(current) == id else { return }
            self.stop()
            self.failed = !success
        }
    }
}
