import AVFoundation
import Combine
import NoctisCore
import SwiftUI

/// The sounds already on NOCTIS. The four with a picture play quietly on this iPhone when tapped; the nine melodies play on
/// NOCTIS only.
@MainActor
struct AlarmTonePicker: View {
    @Binding var tone: Int?
    @Binding var melodyTone: Int?
    @Binding var explicitMelody: Bool
    let canKeepClockTone: Bool

    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @StateObject private var preview = AlarmTonePreview()
    @Namespace private var space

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

    /// One number for what is chosen, so the marks glide when it changes. -1 keeps what NOCTIS has.
    private var chosen: Int { tone ?? melodyTone ?? -1 }
    private var glide: Animation { reduceMotion ? Pace.state : Pace.settle }

    /// A sound set on the clock can be kept, and gone back to after trying another.
    private var offersKeeping: Bool { canKeepClockTone && (melodyTone == nil || explicitMelody) }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            if offersKeeping { keepChip }
            cards
            Footnote(preview.failed ? "Preview unavailable. You can still save this alarm."
                     : "Tap to choose and hear it quietly on this iPhone. Tap again to stop.")
            Text("Melodies").noctis(.headline).accessibilityAddTraits(.isHeader)
            melodies
            Footnote("Melodies play on NOCTIS only, so there is no preview here.")
        }
        .animation(glide, value: chosen)
        // A tap chooses and plays at once: only a choice made some other way stops what is playing.
        .onChange(of: tone) { _, now in if let playing = preview.playing, now != playing { preview.stop() } }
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

    // MARK: The four with a picture

    private var cards: some View {
        let columns = Array(repeating: GridItem(.flexible(), spacing: 12), count: typeSize.isAccessibilitySize ? 1 : 2)
        return LazyVGrid(columns: columns, spacing: 12) {
            ForEach(DeviceAlarm.tones.indices, id: \.self) { i in card(i) }
        }
    }

    private func card(_ i: Int) -> some View {
        let selected = tone == i
        let playing = preview.playing == i
        return Button { touch(i) } label: {
            ToneCard(tone: i, selected: selected, playing: playing, preview: preview)
                .overlay { if selected { cardRim } }
                .contentShape(RoundedRectangle(cornerRadius: ToneCard.radius, style: .continuous))
        }
        .buttonStyle(PressStyle(scale: 0.95, haptic: false))
        .accessibilityElement(children: .ignore)
        .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
        .accessibilityLabel(DeviceAlarm.tones[i])
        .accessibilityValue(playing ? "Playing" : "")
        .accessibilityHint(playing ? "Stops the preview" : "Chooses it and plays it quietly on this iPhone")
        .accessibilityAction { touch(i) }
        .accessibilityIdentifier(selected ? "alarm.preview" : "alarm.preview.\(i)")
    }

    @ViewBuilder private var cardRim: some View {
        let shape = RoundedRectangle(cornerRadius: ToneCard.radius, style: .continuous)
        if reduceMotion {
            shape.strokeBorder(Brand.dawn, lineWidth: 2.5).transition(.opacity)
        } else {
            shape.strokeBorder(Brand.dawn, lineWidth: 2.5).matchedGeometryEffect(id: "card", in: space)
        }
    }

    private func touch(_ i: Int) {
        if preview.playing == i {
            Haptics.tap()
            preview.stop()
            return
        }
        Haptics.selection()
        tone = i
        melodyTone = nil
        explicitMelody = false
        preview.play(i)
    }

    // MARK: The melodies

    private var melodies: some View {
        FlowRows(spacing: 8) {
            ForEach(DeviceAlarm.tones.count..<DeviceAlarm.allTones.count, id: \.self) { i in
                chip(DeviceAlarm.allTones[i], selected: melodyTone == i && tone == nil) {
                    tone = nil
                    melodyTone = i
                    explicitMelody = true
                }
            }
        }
    }

    private var keepChip: some View {
        chip("Keep the sound set on NOCTIS", selected: tone == nil && melodyTone == nil) {
            tone = nil
            melodyTone = nil
            explicitMelody = false
        }
    }

    private func chip(_ name: String, selected: Bool, choose: @escaping () -> Void) -> some View {
        Button {
            Haptics.selection()
            preview.stop()
            choose()
        } label: {
            Text(name)
                .font(.subheadline.weight(.medium))
                .foregroundStyle(selected ? Ink.onAccent : Ink.primary)
                .multilineTextAlignment(.leading)
                .padding(.horizontal, 16)
                .padding(.vertical, 8)
                .frame(minHeight: 44)
                .background { chipBack(selected) }
                .contentShape(Capsule())
        }
        .buttonStyle(PressStyle(scale: 0.93, haptic: false))
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private func chipBack(_ selected: Bool) -> some View {
        ZStack {
            RoundedRectangle(cornerRadius: 22, style: .continuous).fill(Ink.fill)
            if selected { chipLight }
        }
    }

    @ViewBuilder private var chipLight: some View {
        let shape = RoundedRectangle(cornerRadius: 22, style: .continuous)
        if reduceMotion {
            shape.fill(Brand.dawn).transition(.opacity)
        } else {
            shape.fill(Brand.dawn).matchedGeometryEffect(id: "chip", in: space)
        }
    }
}

/// One sound: its picture, its name, and how far the preview has played.
private struct ToneCard: View {
    static let radius: CGFloat = 24

    let tone: Int
    let selected: Bool
    let playing: Bool
    let preview: AlarmTonePreview

    var body: some View {
        TonePicture(tone: tone, playing: playing)
            .frame(maxWidth: .infinity)
            .frame(height: 124)
            .overlay {
                LinearGradient(colors: [.clear, .black.opacity(0.62)], startPoint: .center, endPoint: .bottom)
            }
            .overlay(alignment: .bottomLeading) { name }
            .overlay(alignment: .topTrailing) { mark.padding(10) }
            .clipShape(RoundedRectangle(cornerRadius: Self.radius, style: .continuous))
            .brightness(playing ? 0.05 : 0)
            .animation(Pace.state, value: playing)
    }

    private var name: some View {
        Text(DeviceAlarm.tones[tone])
            .font(.headline)
            .foregroundStyle(.white)
            .lineLimit(1)
            .minimumScaleFactor(0.6)
            .shadow(color: .black.opacity(0.5), radius: 4, y: 1)
            .padding(14)
    }

    private var mark: some View {
        ZStack {
            Circle().fill(.black.opacity(0.42))
            if playing {
                TimelineView(.animation(minimumInterval: 1.0 / 15)) { _ in
                    Circle().trim(from: 0, to: preview.progress)
                        .stroke(Brand.dawn, style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                }
                .padding(2)
            }
            Image(systemName: playing ? "stop.fill" : (selected ? "checkmark" : "play.fill"))
                .font(.system(size: 12, weight: .bold))
                .foregroundStyle(selected ? Brand.dawn : .white)
                .contentTransition(.symbolEffect(.replace))
        }
        .frame(width: 32, height: 32)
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
