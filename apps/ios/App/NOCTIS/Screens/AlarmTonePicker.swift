import AVFoundation
import Combine
import NoctisCore
import SwiftUI

/// Local previews play quietly on this iPhone; all 13 sounds already on NOCTIS are selectable without extra controls.
@MainActor
struct AlarmTonePicker: View {
    @Binding var tone: Int?
    @Binding var melodyTone: Int?
    @Binding var explicitMelody: Bool
    let canKeepClockTone: Bool

    @Environment(\.scenePhase) private var scenePhase
    @StateObject private var preview = AlarmTonePreview()
    @State private var showMelodies = false

    init(
        tone: Binding<Int?>,
        melodyTone: Binding<Int?> = .constant(nil),
        explicitMelody: Binding<Bool> = .constant(false),
        canKeepClockTone: Bool
    ) {
        _tone = tone
        _melodyTone = melodyTone
        _explicitMelody = explicitMelody
        self.canKeepClockTone = canKeepClockTone
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Tile(padding: 0) {
                VStack(spacing: 0) {
                    if canKeepClockTone && melodyTone == nil {
                        choice(nil, name: "Keep NOCTIS sound", symbol: "deskclock")
                        Divider()
                    }
                    ForEach(DeviceAlarm.tones.indices, id: \.self) { i in
                        if i > 0 { Divider().padding(.leading, 50) }
                        choice(i, name: DeviceAlarm.tones[i], symbol: icon(i))
                    }
                }
            }
            Tile(padding: 0) {
                DisclosureGroup(isExpanded: $showMelodies) {
                    VStack(spacing: 0) {
                        ForEach(DeviceAlarm.tones.count..<DeviceAlarm.allTones.count, id: \.self) { i in
                            Divider().padding(.leading, 50)
                            melodyChoice(i, name: DeviceAlarm.allTones[i])
                        }
                    }
                } label: {
                    HStack(spacing: 12) {
                        Image(systemName: "music.note.list")
                            .frame(width: 24)
                            .foregroundStyle(Brand.dawn)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Morning melodies").noctis(.label)
                            if let m = melodyTone, DeviceAlarm.allTones.indices.contains(m) {
                                Text("Selected: \(DeviceAlarm.allTones[m])").noctis(.footnote, .accent)
                            } else {
                                Text("Nine composed melodies on NOCTIS").noctis(.footnote, .secondary)
                            }
                        }
                    }
                    .frame(minHeight: 46)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 6)
                .tint(Brand.dawn)
            }
            Footnote(preview.failed ? "Preview unavailable. You can still save this alarm." :
                     "Play samples quietly on this iPhone. Tap a name to choose it.")
        }
        .onAppear {
            if melodyTone != nil { showMelodies = true }
        }
        .onChange(of: tone) { _, _ in preview.stop() }
        .onReceive(NotificationCenter.default.publisher(for: AVAudioSession.routeChangeNotification)) { note in
            if let reason = note.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt,
               reason == AVAudioSession.RouteChangeReason.oldDeviceUnavailable.rawValue { preview.stop() }
        }
        .onChange(of: scenePhase) { _, phase in if phase != .active { preview.stop() } }
        .onReceive(NotificationCenter.default.publisher(for: AVAudioSession.interruptionNotification)) { _ in
            preview.stop()
        }
        .onDisappear { preview.stop() }
    }

    private func icon(_ index: Int) -> String {
        switch index {
        case 0: return "bell"
        case 1: return "bird"
        case 2: return "cloud.rain"
        default: return "water.waves"
        }
    }

    private func choice(_ index: Int?, name: String, symbol: String) -> some View {
        let selected = tone == index && melodyTone == nil
        return HStack(spacing: 4) {
            Button {
                Haptics.selection()
                tone = index
                melodyTone = nil
                explicitMelody = false
            } label: {
                HStack(spacing: 12) {
                    Image(systemName: symbol).frame(width: 24).foregroundStyle(Brand.dawn)
                    Text(name).multilineTextAlignment(.leading)
                    Spacer(minLength: 4)
                    if selected { Image(systemName: "checkmark").foregroundStyle(Brand.dawn) }
                }
                .frame(minHeight: 50)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(name)
            .accessibilityAddTraits(selected ? .isSelected : [])
            if let index {
                let playing = preview.playing == index
                Button {
                    Haptics.tap()
                    if playing { preview.stop() } else { preview.play(index) }
                } label: {
                    ZStack {
                        Circle().fill(Brand.dawn.opacity(0.14)).frame(width: 34, height: 34)
                        if playing {
                            TimelineView(.animation(minimumInterval: 1.0 / 15)) { _ in
                                Circle().trim(from: 0, to: preview.progress)
                                    .stroke(Brand.dawn, style: StrokeStyle(lineWidth: 2, lineCap: .round))
                                    .rotationEffect(.degrees(-90)).frame(width: 34, height: 34)
                            }
                        }
                        Image(systemName: playing ? "stop.fill" : "play.fill")
                            .font(.footnote.weight(.semibold)).foregroundStyle(Brand.dawn)
                    }
                    .frame(width: 44, height: 44).contentShape(Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(playing ? "Stop \(name) preview" : "Preview \(name) on iPhone")
                .accessibilityIdentifier(selected ? "alarm.preview" : "alarm.preview.\(index)")
            }
        }
        .padding(.leading, 14).padding(.trailing, 8)
    }

    private func melodyChoice(_ index: Int, name: String) -> some View {
        let selected = melodyTone == index && tone == nil
        return Button {
            Haptics.selection()
            tone = nil
            melodyTone = index
            explicitMelody = true
        } label: {
            HStack(spacing: 12) {
                Image(systemName: "music.note").frame(width: 24).foregroundStyle(Brand.dawn)
                Text(name).multilineTextAlignment(.leading)
                Spacer(minLength: 4)
                if selected { Image(systemName: "checkmark").foregroundStyle(Brand.dawn) }
            }
            .frame(minHeight: 48)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(name)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

@MainActor
private final class AlarmTonePreview: NSObject, ObservableObject, AVAudioPlayerDelegate {
    @Published private(set) var playing: Int?
    var progress: CGFloat {
        guard let player, player.duration > 0 else { return 0 }
        return CGFloat(min(1, max(0, player.currentTime / player.duration)))
    }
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
        sound.volume = 0.32
        sound.delegate = self
        guard sound.play() else {
            failed = true
            return
        }
        player = sound
        playing = index
    }

    func stop() {
        player?.delegate = nil
        player?.stop()
        player = nil
        playing = nil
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
