import SwiftUI
import UIKit
import NoctisCore

// The things a finger moves in the alarm pages: choices that glide, the wake window, the switch.

// MARK: - A choice that glides

/// A few choices side by side in one track. The lit one glides to where you tap; when none fits, none is lit.
struct GlideChoice: View {
    let items: [String]
    let selected: Int?
    let choose: (Int) -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var typeSize
    @Namespace private var space

    private var layout: AnyLayout {
        typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(spacing: 2)) : AnyLayout(HStackLayout(spacing: 2))
    }

    var body: some View {
        layout {
            ForEach(items.indices, id: \.self) { i in item(i) }
        }
        .padding(3)
        .background(RoundedRectangle(cornerRadius: 25, style: .continuous).fill(Ink.fill))
        .animation(reduceMotion ? Pace.state : Pace.settle, value: selected)
    }

    private func item(_ i: Int) -> some View {
        let on = selected == i
        return Button {
            Haptics.selection()
            choose(i)
        } label: {
            Text(items[i])
                .font(.footnote.weight(.semibold))
                .foregroundStyle(on ? Ink.onAccent : Ink.primary)
                .lineLimit(typeSize.isAccessibilitySize ? 2 : 1)
                .minimumScaleFactor(0.75)
                .padding(.horizontal, 4)
                .frame(maxWidth: .infinity, minHeight: 44)
                .background { if on { thumb } }
                .contentShape(Rectangle())
        }
        .buttonStyle(PressStyle(scale: 0.94, haptic: false))
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    @ViewBuilder private var thumb: some View {
        let shape = RoundedRectangle(cornerRadius: 22, style: .continuous)
        if reduceMotion {
            shape.fill(Brand.dawn).transition(.opacity)
        } else {
            shape.fill(Brand.dawn).matchedGeometryEffect(id: "thumb", in: space)
        }
    }
}

// MARK: - The seven days

/// The seven days as round buttons, Monday first. Each fills from its middle with a small spring; a preset fills them in a wave.
struct DayCircles: View {
    @Binding var days: [Int]

    var body: some View {
        HStack(spacing: 0) {
            ForEach(1...7, id: \.self) { d in
                DayCircle(day: d, on: days.contains(d)) { toggle(d) }
                    .frame(maxWidth: .infinity)
            }
        }
    }

    private func toggle(_ d: Int) {
        Haptics.selection()
        if days.contains(d) { days.removeAll { $0 == d } } else { days = (days + [d]).sorted() }
    }
}

private struct DayCircle: View {
    let day: Int
    let on: Bool
    let tap: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var spring: Animation { reduceMotion ? Pace.state : Pace.touch.delay(Double(day - 1) * 0.018) }

    var body: some View {
        Button(action: tap) {
            Text(String(DeviceAlarm.shortDay(day).prefix(1)))
                .font(.headline)
                .lineLimit(1)
                .minimumScaleFactor(0.4)
                .foregroundStyle(on ? Ink.onAccent : Ink.primary)
                .frame(width: 44, height: 44)
                .background { fill }
                .contentShape(Circle())
        }
        .buttonStyle(PressStyle(scale: 0.86, haptic: false))
        .animation(spring, value: on)
        .accessibilityLabel(Calendar.current.weekdaySymbols[day % 7])
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    private var fill: some View {
        ZStack {
            Circle().fill(Ink.fill)
            Circle().fill(Brand.dawn)
                .scaleEffect(on || reduceMotion ? 1 : 0.3)
                .opacity(on ? 1 : 0)
        }
    }
}

// MARK: - The wake window

/// How early NOCTIS may ring, as light that grows from the left. Tap a stop or slide along; it clicks from one to the next.
struct WakeWindowTrack: View {
    @Binding var window: Int
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var held = false

    private var stops: [Int] { DeviceAlarm.windows }
    private var index: Int { stops.firstIndex(of: window) ?? 0 }

    var body: some View {
        GeometryReader { geo in
            let cell = geo.size.width / CGFloat(stops.count)
            ZStack(alignment: .leading) {
                Capsule().fill(Ink.fill)
                Capsule()
                    .fill(LinearGradient(colors: [Brand.amber.opacity(0.08), Brand.amber.opacity(0.42)],
                                         startPoint: .leading, endPoint: .trailing))
                    .frame(width: cell * CGFloat(index + 1))
                    .opacity(index == 0 ? 0 : 1)
                thumb
                    .frame(width: max(0, cell - 6), height: 46)
                    .offset(x: cell * CGFloat(index) + 3)
                labels
            }
            .animation(reduceMotion ? nil : Pace.settle, value: index)
            .animation(reduceMotion ? nil : Pace.touch, value: held)
            .overlay {
                SidewaysPan(onMove: { x in held = true; go(to: Int((x / max(cell, 1)).rounded(.down))) },
                            onTap: { x in go(to: Int((x / max(cell, 1)).rounded(.down))) },
                            onEnd: { held = false; Haptics.land() })
            }
        }
        .frame(height: 52)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Wake window")
        .accessibilityValue(window == 0 ? "Off" : "\(window) minutes")
        .accessibilityHint("Swipe up or down to change")
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment: go(to: index + 1)
            case .decrement: go(to: index - 1)
            @unknown default: break
            }
        }
    }

    private var thumb: some View {
        Capsule()
            .fill(index == 0 ? Color.white.opacity(0.16) : Brand.dawn)
            .shadow(color: Brand.amber.opacity(index == 0 ? 0 : 0.5), radius: held ? 18 : 10)
            .scaleEffect(held && !reduceMotion ? 1.08 : 1)
    }

    private var labels: some View {
        HStack(spacing: 0) {
            ForEach(stops.indices, id: \.self) { i in
                Text(stops[i] == 0 ? "Off" : "\(stops[i])")
                    .font(.subheadline.weight(.semibold))
                    .monospacedDigit()
                    .lineLimit(1)
                    .minimumScaleFactor(0.5)
                    .foregroundStyle(i == index && i > 0 ? Ink.onAccent : Ink.primary)
                    .frame(maxWidth: .infinity)
            }
        }
    }

    private func go(to raw: Int) {
        let next = min(max(raw, 0), stops.count - 1)
        guard stops[next] != window else { return }
        if next == 0 || next == stops.count - 1 { Haptics.hour() } else { Haptics.tick() }
        window = stops[next]
    }
}

/// A tap, or a slide that starts sideways. A finger that starts up or down is left to the page, which scrolls as usual; a
/// SwiftUI drag here would hold the page still.
struct SidewaysPan: UIViewRepresentable {
    var onMove: (CGFloat) -> Void
    var onTap: (CGFloat) -> Void
    var onEnd: () -> Void

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> UIView {
        let view = UIView()
        view.backgroundColor = .clear
        view.isAccessibilityElement = false
        let pan = UIPanGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.pan(_:)))
        pan.delegate = context.coordinator
        view.addGestureRecognizer(pan)
        view.addGestureRecognizer(UITapGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.tap(_:))))
        hand(to: context.coordinator)
        return view
    }

    func updateUIView(_ uiView: UIView, context: Context) { hand(to: context.coordinator) }

    private func hand(to coordinator: Coordinator) {
        coordinator.onMove = onMove
        coordinator.onTap = onTap
        coordinator.onEnd = onEnd
    }

    @MainActor
    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        var onMove: (CGFloat) -> Void = { _ in }
        var onTap: (CGFloat) -> Void = { _ in }
        var onEnd: () -> Void = {}

        func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
            guard let pan = gestureRecognizer as? UIPanGestureRecognizer else { return true }
            let speed = pan.velocity(in: pan.view)
            return abs(speed.x) > abs(speed.y)
        }

        @objc func pan(_ pan: UIPanGestureRecognizer) {
            switch pan.state {
            case .began, .changed: onMove(pan.location(in: pan.view).x)
            case .ended, .cancelled, .failed: onEnd()
            default: break
            }
        }

        @objc func tap(_ tap: UITapGestureRecognizer) {
            if tap.state == .ended { onTap(tap.location(in: tap.view).x) }
        }
    }
}

// MARK: - The switch

/// An alarm's switch. The knob is NOCTIS's own face: awake with the light on, eyes closed when the alarm rests. It widens under
/// the finger and springs across.
struct LampToggle: ToggleStyle {
    func makeBody(configuration: Configuration) -> some View {
        Button {
            Haptics.selection()
            configuration.isOn.toggle()
        } label: {
            EmptyView()
        }
        .buttonStyle(LampSwitch(on: configuration.isOn))
        .accessibilityRepresentation {
            Toggle(isOn: configuration.$isOn) { configuration.label }
                .toggleStyle(.switch)
        }
    }
}

private struct LampSwitch: ButtonStyle {
    let on: Bool

    func makeBody(configuration: Configuration) -> some View { Face(on: on, pressed: configuration.isPressed) }

    private struct Face: View {
        let on: Bool
        let pressed: Bool
        @Environment(\.accessibilityReduceMotion) private var reduceMotion
        @Environment(\.isEnabled) private var enabled

        var body: some View {
            ZStack(alignment: on ? .trailing : .leading) {
                Capsule().fill(Color.white.opacity(0.16))
                Capsule()
                    .fill(LinearGradient(colors: [Brand.dawn, Brand.amber], startPoint: .top, endPoint: .bottom))
                    .shadow(color: Brand.amber.opacity(0.45), radius: 9)
                    .opacity(on ? 1 : 0)
                knob.padding(3)
            }
            .frame(width: 58, height: 34)
            .frame(minWidth: 62, minHeight: 48)
            .contentShape(Rectangle())
            .opacity(enabled ? 1 : 0.55)
            .animation(reduceMotion ? Pace.state : Pace.touch, value: on)
            .animation(Pace.touch, value: pressed)
            .animation(Pace.state, value: enabled)
        }

        private var knob: some View {
            Capsule()
                .fill(on ? Brand.ink : Color(hex: 0x4A4852))
                .overlay {
                    HStack(spacing: 5) { eye; eye }
                }
                .frame(width: pressed && !reduceMotion ? 34 : 28, height: 28)
        }

        private var eye: some View {
            Capsule().fill(Brand.cream).frame(width: 4.5, height: on ? 10 : 2)
        }
    }
}
