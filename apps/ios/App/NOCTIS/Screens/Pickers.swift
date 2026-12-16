import SwiftUI
import NoctisCore

/// A round mark that is filled with a tick when the choice is the one picked.
struct Radio: View {
    let on: Bool

    var body: some View {
        Image(systemName: on ? "checkmark.circle.fill" : "circle")
            .font(.title3)
            .foregroundStyle(on ? Ink.accent : Ink.tertiary)
            .symbolEffect(.bounce, value: on)
            .accessibilityHidden(true)
    }
}

/// Warm, Calm or Professional, each with a line to show how it sounds.
struct PersonalityPicker: View {
    let selected: Personality
    let name: String
    let onPick: (Personality) -> Void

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
        switch p {
        case .warm: return "Morning" + (who.isEmpty ? "" : ", \(who)") + ". Coffee with Sam at nine, so there’s time for a slow breakfast."
        case .calm: return "Coffee with Sam, at nine. Nothing before that. Take your time."
        case .professional: return "09:00, coffee with Sam. Nothing before it."
        }
    }

    var body: some View {
        VStack(spacing: 12) {
            ForEach(Personality.allCases) { p in
                let on = p == selected
                Button {
                    guard !on else { return }
                    Haptics.selection()
                    onPick(p)
                } label: {
                    Tile(selected: on) {
                        VStack(alignment: .leading, spacing: 12) {
                            HStack(alignment: .top, spacing: 12) {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(p.rawValue).noctis(.headline)
                                    Text(Self.summary(p)).noctis(.small, .secondary).fixedSize(horizontal: false, vertical: true)
                                }
                                Spacer(minLength: 8)
                                Radio(on: on)
                            }
                            // How it sounds, as NOCTIS would say it.
                            Text(Self.sample(p, name: name))
                                .noctis(.small, on ? .primary : .secondary)
                                .fixedSize(horizontal: false, vertical: true)
                                .padding(12)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .background(on ? Ink.accent.opacity(0.14) : Ink.fill,
                                            in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                        }
                    }
                }
                .buttonStyle(PressStyle(scale: 0.985))
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("\(p.rawValue). \(Self.summary(p)). Example: \(Self.sample(p, name: name))")
                .accessibilityAddTraits(on ? [.isButton, .isSelected] : .isButton)
            }
        }
        .animation(Pace.state, value: selected)
    }
}

/// A female or a male voice. NOCTIS has six, but without hearing them a name says nothing, so the app offers the one choice
/// that means something before you've heard it: female (Emily) or male (Smith). The other voices can be picked by voice on
/// NOCTIS, and show here as the one they are.
struct VoicePicker: View {
    let selected: Voice
    let onPick: (Voice) -> Void

    static func isFemale(_ v: Voice) -> Bool { [.emily, .sarah, .skye].contains(v) }
    static func gender(_ v: Voice) -> String { isFemale(v) ? "Female" : "Male" }

    var body: some View {
        HStack(spacing: 12) {
            option(title: "Female", voice: .emily, on: Self.isFemale(selected))
            option(title: "Male", voice: .smith, on: !Self.isFemale(selected))
        }
        .animation(Pace.state, value: selected)
    }

    private func option(title: String, voice: Voice, on: Bool) -> some View {
        Button {
            guard !on else { return }
            Haptics.selection()
            onPick(voice)
        } label: {
            Tile(selected: on) {
                VStack(alignment: .leading, spacing: 14) {
                    HStack {
                        VoiceMark(on: on, low: voice == .smith)
                        Spacer(minLength: 8)
                        Radio(on: on)
                    }
                    Text(title).noctis(.headline)
                }
            }
        }
        .buttonStyle(PressStyle(scale: 0.97))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(title) voice")
        .accessibilityAddTraits(on ? [.isButton, .isSelected] : .isButton)
    }
}

/// Five bars like a voice: taller and quicker for the female voice, lower and slower for the male one. They move while the
/// choice is the one picked.
private struct VoiceMark: View {
    let on: Bool
    let low: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 30, paused: !on || reduceMotion)) { timeline in
            let t = timeline.date.timeIntervalSinceReferenceDate * (low ? 3.2 : 4.4)
            HStack(alignment: .center, spacing: 3) {
                ForEach(0..<5, id: \.self) { i in
                    let base: [Double] = low ? [0.35, 0.55, 0.7, 0.5, 0.3] : [0.45, 0.8, 1.0, 0.7, 0.4]
                    let wave = on && !reduceMotion ? 0.75 + 0.25 * sin(t + Double(i) * 1.3) : 1
                    Capsule()
                        .fill(on ? Ink.accent : Ink.tertiary)
                        .frame(width: 4, height: 26 * base[i] * wave)
                }
            }
            .frame(height: 26)
        }
        .accessibilityHidden(true)
    }
}
