import SwiftUI
import NoctisCore

/// Warm, Calm or Professional: three of NOCTIS's faces side by side. The lit plate glides to the one you tap, its eyes come
/// alive, and it says a sentence the way it would say it.
struct PersonalityPicker: View {
    let selected: Personality
    let name: String
    let onPick: (Personality) -> Void
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Namespace private var space

    // As on NOCTIS's own Personality page.
    static func summary(_ p: Personality) -> String {
        switch p {
        case .warm: return "Friendly and kind, like a friend"
        case .calm: return "Soft and soothing, for bedtime"
        case .professional: return "Clear and to the point, no small talk"
        }
    }

    static func sample(_ p: Personality, name: String) -> String {
        let who = name.trimmingCharacters(in: .whitespaces)
        let nine = AlarmFace.clock(minutes: 9 * 60)
        switch p {
        case .warm: return "Morning" + (who.isEmpty ? "" : ", \(who)") + ". Coffee with Sam at nine, so there’s time for a slow breakfast."
        case .calm: return "Coffee with Sam, at nine. Nothing before that. Take your time."
        case .professional: return "\(nine), coffee with Sam. Nothing before it."
        }
    }

    private var layout: AnyLayout {
        typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(spacing: 4)) : AnyLayout(HStackLayout(alignment: .top, spacing: 4))
    }

    var body: some View {
        Tile(padding: 8) {
            VStack(alignment: .leading, spacing: 0) {
                layout {
                    ForEach(Personality.allCases) { p in choice(p) }
                }
                .background {
                    LitPlate(shape: RoundedRectangle(cornerRadius: 20, style: .continuous))
                        .matchedGeometryEffect(id: selected, in: space, isSource: false)
                }
                said
            }
        }
        .animation(reduceMotion ? nil : Pace.settle, value: selected)
    }

    private func choice(_ p: Personality) -> some View {
        let on = p == selected
        return Button {
            guard !on else { return }
            Haptics.selection()
            onPick(p)
        } label: {
            VStack(spacing: 12) {
                CharacterFace(personality: p, on: on).frame(maxWidth: 84)
                Text(p.rawValue)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(on ? Brand.dawn : Ink.primary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
            }
            .padding(.horizontal, 8)
            .padding(.top, 18)
            .padding(.bottom, 13)
            .frame(maxWidth: .infinity)
            .contentShape(Rectangle())
        }
        .buttonStyle(PressStyle(scale: 0.95, haptic: false))
        .matchedGeometryEffect(id: p, in: space)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(p.rawValue). \(Self.summary(p)). Example: \(Self.sample(p, name: name))")
        .accessibilityAddTraits(on ? [.isButton, .isSelected] : .isButton)
        .accessibilityAction { if !on { onPick(p) } }
    }

    /// How it sounds, as NOCTIS would say it. The three choices already read all of this out, so VoiceOver skips it.
    private var said: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(Self.summary(selected))
                .noctis(.small, .secondary)
                .fixedSize(horizontal: false, vertical: true)
                .contentTransition(.opacity)
            Text("Example").noctis(.eyebrow, .accent)
            HStack(alignment: .top, spacing: 10) {
                Glyph(name: .quote, size: 15, color: Ink.accent).padding(.top, 4)
                ZStack(alignment: .topLeading) {
                    // The tallest of the three keeps the room, so the page below stays still.
                    ForEach(Personality.allCases) { p in
                        Text(Self.sample(p, name: name)).noctis(.body).fixedSize(horizontal: false, vertical: true).hidden()
                    }
                    TypedLine(text: Self.sample(selected, name: name))
                }
            }
        }
        .padding(.horizontal, 10)
        .padding(.top, 18)
        .padding(.bottom, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityHidden(true)
    }
}

/// A female or a male voice. NOCTIS has six, but without hearing them a name says nothing, so the app offers the one choice
/// that means something before you've heard it: female (Emily) or male (Smith). The other voices can be picked by voice on
/// NOCTIS, and show here as the one they are.
struct VoicePicker: View {
    let selected: Voice
    let onPick: (Voice) -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Namespace private var space

    static func isFemale(_ v: Voice) -> Bool { [.emily, .sarah, .skye].contains(v) }
    static func gender(_ v: Voice) -> String { isFemale(v) ? "Female" : "Male" }

    var body: some View {
        Tile(padding: 8) {
            HStack(spacing: 4) {
                option(title: "Female", voice: .emily, on: Self.isFemale(selected))
                option(title: "Male", voice: .smith, on: !Self.isFemale(selected))
            }
            .background {
                LitPlate(shape: RoundedRectangle(cornerRadius: 20, style: .continuous))
                    .matchedGeometryEffect(id: Self.gender(selected), in: space, isSource: false)
            }
        }
        .animation(reduceMotion ? nil : Pace.settle, value: selected)
    }

    private func option(title: String, voice: Voice, on: Bool) -> some View {
        Button {
            guard !on else { return }
            Haptics.selection()
            onPick(voice)
        } label: {
            VStack(spacing: 12) {
                VoiceWave(level: on ? 1 : 0, low: voice == .smith)
                    .frame(height: 38)
                Text(title)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(on ? Brand.dawn : Ink.primary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
            }
            .padding(.horizontal, 16)
            .padding(.top, 18)
            .padding(.bottom, 13)
            .frame(maxWidth: .infinity)
            .contentShape(Rectangle())
        }
        .buttonStyle(PressStyle(scale: 0.96, haptic: false))
        .matchedGeometryEffect(id: title, in: space)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(title) voice")
        .accessibilityAddTraits(on ? [.isButton, .isSelected] : .isButton)
        .accessibilityAction { if !on { onPick(voice) } }
    }
}

/// A voice, drawn: quick and fine for the female one, long and slow for the male one. The chosen one keeps talking, softly;
/// the other lies almost flat.
private struct VoiceWave: View {
    let level: Double
    let low: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var phase

    private var moving: Bool { level > 0 && !reduceMotion && phase == .active }

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30, paused: !moving)) { time in
            let t = moving ? time.date.timeIntervalSinceReferenceDate : 0.8
            VoiceBars(time: t, level: level, low: low)
                .fill(level > 0 ? Brand.dawn : Ink.tertiary)
        }
        .accessibilityHidden(true)
    }
}

/// The bars at one moment. How awake they are (`level`) animates, so a voice rises when it is chosen and settles when it isn't.
private struct VoiceBars: Shape {
    var time: Double
    var level: Double
    let low: Bool
    private static let count = 17

    var animatableData: Double {
        get { level }
        set { level = newValue }
    }

    func path(in r: CGRect) -> Path {
        var p = Path()
        let step = r.width / CGFloat(Self.count)
        let bar = min(step * 0.5, 4)
        for i in 0..<Self.count {
            let high = max(bar, r.height * CGFloat(height(i)))
            let x = r.minX + step * (CGFloat(i) + 0.5)
            p.addRoundedRect(in: CGRect(x: x - bar / 2, y: r.midY - high / 2, width: bar, height: high),
                             cornerSize: CGSize(width: bar / 2, height: bar / 2))
        }
        return p
    }

    /// From 0 to 1, tallest in the middle.
    private func height(_ i: Int) -> Double {
        let place = (Double(i) + 0.5) / Double(Self.count)
        let shape = sin(place * .pi)
        let speed = low ? 2.6 : 4.4, spread = low ? 0.55 : 1.15
        let first = sin(time * speed + Double(i) * spread)
        let second = sin(time * speed * 0.43 - Double(i) * spread * 0.6)
        let voice = 0.28 + 0.72 * abs(first * 0.65 + second * 0.35)
        return shape * (0.16 * (1 - level) + voice * level)
    }
}
