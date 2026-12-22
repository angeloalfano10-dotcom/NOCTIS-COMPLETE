import SwiftUI
import NoctisCore

/// Setting a wake time by moving the sun. The ring is the day itself: noon at the top, midnight at the bottom, so the sun stands
/// where the real one will, and the sky inside the ring is the sky you will wake up to. Drag anywhere on the ring. Marks go by
/// every five minutes, hours are heavier; the two small buttons move a minute at a time, and VoiceOver can turn it as a slider.
struct WakeDial: View {
    @Binding var hour: Int
    @Binding var minute: Int
    /// NOCTIS may wake you this many minutes early: drawn as a glow leading up to the sun.
    var window: Int = 0
    /// The words under the time, "in 8 h 20 min" for example.
    var caption: String?
    /// The finger took the sun, or let it go: the page holds its scrolling still in between.
    var onTurning: ((Bool) -> Void)?
    /// Offers another way to enter the time: a tap on the time, and a button between the two small ones.
    var onExact: (() -> Void)?

    @Environment(StageState.self) private var stage: StageState?
    @Environment(\.noctisNow) private var adjustNow
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var turning = false
    /// Falls back by itself when the system takes the touch away, so the dial never stays held.
    @GestureState private var touching = false
    /// What the ring draws, in minutes; runs past 0 and 1440 so the sun always takes the short way round.
    @State private var drawn: Double = 0
    @State private var ready = false

    private var minutes: Int { hour * 60 + minute }

    /// Midnight is the bottom of the ring, 6:00 its left, noon its top.
    private static func angle(_ minutes: Double) -> Double { minutes / 1440 * 2 * .pi + .pi / 2 }

    var body: some View {
        VStack(spacing: 14) {
            GeometryReader { geo in
                let side = min(geo.size.width, geo.size.height)
                let centre = CGPoint(x: geo.size.width / 2, y: geo.size.height / 2)
                ZStack {
                    skyDisc.frame(width: max(0, side - 74), height: max(0, side - 74))
                        .allowsHitTesting(false)
                    ring.frame(width: side, height: side)
                    // Only the ring takes the drag: the page scrolls from the middle and from the corners.
                    Color.clear
                        .contentShape(Ring(inner: side / 2 - 62, outer: side / 2 + 14), eoFill: true)
                        .highPriorityGesture(turn(centre: centre))
                        .accessibilityHidden(true)
                    middle(max(0, side - 128))
                }
                .frame(width: geo.size.width, height: geo.size.height)
            }
            .aspectRatio(1, contentMode: .fit)
            .frame(maxWidth: 340)
            HStack(spacing: 12) {
                nudge("minus", by: -1, label: "One minute earlier")
                if let onExact { exactButton(onExact) }
                nudge("plus", by: 1, label: "One minute later")
            }
        }
        .frame(maxWidth: .infinity)
        .onAppear {
            guard !ready else { return }
            ready = true
            if reduceMotion { drawn = Double(minutes); return }
            // The sun rises into place from an hour and a half before.
            drawn = Double(minutes) - 90
            withAnimation(.spring(duration: 1.1, bounce: 0.16).delay(0.2)) { drawn = Double(minutes) }
            #if DEBUG
            if Demo.play == "dial" { playItself() }
            #endif
        }
        .onChange(of: minutes) { _, now in follow(now) }
        .onChange(of: touching) { _, held in if !held { letGo() } }
        .onDisappear { letGo() }
    }

    private var ring: some View {
        let lat = stage?.place?.lat ?? 34.68, lon = stage?.place?.lon ?? 33.04
        let day = Calendar.current.startOfDay(for: adjustNow(Date()))
        return DialRing(minutes: drawn, window: Double(window), glow: turning ? 1 : 0,
                        day: day, lat: lat, lon: lon, daylight: daylight(day, lat: lat, lon: lon))
            .animation(reduceMotion ? nil : Pace.settle, value: window)
            .animation(reduceMotion ? nil : Pace.touch, value: turning)
    }

    /// Sunrise and sunset in minutes of this day; nil where the sun does neither.
    private func daylight(_ day: Date, lat: Double, lon: Double) -> ClosedRange<Double>? {
        guard let sun = SunClock.riseAndSet(on: day.addingTimeInterval(43_200), lat: lat, lon: lon) else { return nil }
        func wrapped(_ date: Date) -> Double {
            let m = (date.timeIntervalSince(day) / 60).truncatingRemainder(dividingBy: 1440)
            return m < 0 ? m + 1440 : m
        }
        let rise = wrapped(sun.rise), set = wrapped(sun.set)
        return set >= rise ? rise...set : rise...(set + 1440)
    }

    // MARK: The time

    /// The time and its line. Where another way to enter it is offered, the time itself opens it.
    @ViewBuilder private func middle(_ side: CGFloat) -> some View {
        if let onExact {
            Button(action: onExact) {
                readout.frame(width: side, height: side).contentShape(Circle())
            }
            .buttonStyle(PressStyle(scale: 0.96))
            .modifier(DialVoice(value: spoken, up: { set(minutes + 5) }, down: { set(minutes - 5) }))
        } else {
            readout.frame(width: side)
                .allowsHitTesting(false)
                .modifier(DialVoice(value: spoken, up: { set(minutes + 5) }, down: { set(minutes - 5) }))
        }
    }

    private var spoken: String {
        date(Double(minutes)).formatted(date: .omitted, time: .shortened) + (caption.map { ", \($0)" } ?? "")
    }

    private var readout: some View {
        VStack(spacing: 2) {
            HStack(alignment: .firstTextBaseline, spacing: 5) {
                Text(Numerals.clock(date(Double(minutes))))
                    .font(.sora(64, .light, relativeTo: .largeTitle))
                    .monospacedDigit()
                    .contentTransition(.numericText(value: Double(minutes)))
                if let half { Text(half).font(.sora(18, .regular, relativeTo: .title3)) }
            }
            .lineLimit(1).minimumScaleFactor(0.4)
            if let caption {
                Text(caption)
                    .font(.subheadline.weight(.medium))
                    .contentTransition(.numericText())
                    .multilineTextAlignment(.center)
                    .lineLimit(2).minimumScaleFactor(0.8)
            }
        }
        .foregroundStyle(.white)
        .shadow(color: .black.opacity(0.5), radius: 10, y: 2)
        .scaleEffect(turning && !reduceMotion ? 1.05 : 1)
        .animation(reduceMotion ? nil : Pace.touch, value: turning)
        .animation(reduceMotion ? nil : .snappy(duration: 0.18), value: minutes)
    }

    private var half: String? {
        let text = date(Double(minutes)).formatted(date: .omitted, time: .shortened)
        let bits = text.split(whereSeparator: { $0.isWhitespace })
        return bits.count == 2 ? String(bits[1]) : nil
    }

    // MARK: The sky you will wake to

    private var skyDisc: some View {
        let look = look(at: drawn)
        return Circle()
            .fill(LinearGradient(colors: look.gradient.map(\.color), startPoint: .top, endPoint: .bottom))
            .overlay {
                Canvas { g, size in
                    guard look.stars > 0.02 else { return }
                    for i in 0..<46 {
                        let a = Double(i) * 2.39996, r = sqrt(Double(i) / 46) * Double(size.width) / 2
                        let p = CGPoint(x: Double(size.width) / 2 + cos(a) * r, y: Double(size.height) / 2 + sin(a) * r)
                        let d = 0.8 + Double((i * 7) % 5) * 0.28
                        g.fill(Path(ellipseIn: CGRect(x: p.x, y: p.y, width: d, height: d)),
                               with: .color(.white.opacity(look.stars * (0.35 + Double((i * 13) % 6) * 0.1))))
                    }
                }
            }
            // Darker in the middle, so the time always reads.
            .overlay(Circle().fill(RadialGradient(colors: [.black.opacity(0.42), .black.opacity(0.1)], center: .center, startRadius: 20, endRadius: 140)))
            .overlay(Circle().strokeBorder(LinearGradient(colors: [.white.opacity(0.35), .white.opacity(0.04)], startPoint: .top, endPoint: .bottom), lineWidth: 1))
            .shadow(color: (look.gradient.last?.color ?? .clear).opacity(0.45), radius: 34, y: 10)
            .accessibilityHidden(true)
    }

    private func look(at minutes: Double) -> SkyLook {
        // A clear sky on purpose: tomorrow's weather isn't known here, only where the sun will be.
        Sky.look(at: date(minutes), weather: nil, lat: stage?.place?.lat, lon: stage?.place?.lon)
    }

    private func date(_ minutes: Double) -> Date {
        let day = Calendar.current.startOfDay(for: adjustNow(Date()))
        let m = (Int(minutes.rounded()) % 1440 + 1440) % 1440
        return Calendar.current.date(bySettingHour: m / 60, minute: m % 60, second: 0, of: day) ?? day
    }

    // MARK: Turning it

    private func turn(centre: CGPoint) -> some Gesture {
        DragGesture(minimumDistance: 0)
            .updating($touching) { _, held, _ in held = true }
            .onChanged { value in
                if !turning { turning = true; Haptics.bloom(); onTurning?(true) }
                let a = atan2(value.location.y - centre.y, value.location.x - centre.x)
                var m = (Double(a) - .pi / 2) / (2 * .pi) * 1440
                m = (m.truncatingRemainder(dividingBy: 1440) + 1440).truncatingRemainder(dividingBy: 1440)
                set(Int((m / 5).rounded()) * 5)
            }
            .onEnded { _ in letGo() }
    }

    private func letGo() {
        guard turning else { return }
        turning = false
        Haptics.land()
        onTurning?(false)
    }

    private func set(_ raw: Int) {
        let next = (raw % 1440 + 1440) % 1440
        guard next != minutes else { return }
        if next % 60 == 0 { Haptics.hour() } else { Haptics.tick() }
        hour = next / 60
        minute = next % 60
    }

    private func follow(_ now: Int) {
        // The nearest turn of the ring to where the sun is, so crossing midnight never spins it the long way back.
        let target = Double(now) + (drawn / 1440 - Double(now) / 1440).rounded() * 1440
        withAnimation(reduceMotion ? nil : (turning ? Animation.interactiveSpring(duration: 0.16) : Pace.settle)) { drawn = target }
    }

    private func nudge(_ symbol: String, by step: Int, label: String) -> some View {
        Button { set(minutes + step) } label: {
            Image(systemName: symbol)
                .font(.headline)
                .foregroundStyle(.white)
                .frame(width: 64, height: 44)
                .background(Capsule().fill(.white.opacity(0.1)))
                .contentShape(Capsule())
        }
        .buttonStyle(PressStyle(scale: 0.9, haptic: false))
        .buttonRepeatBehavior(.enabled)
        .accessibilityLabel(label)
    }

    private func exactButton(_ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text("Exact time")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.white)
                .padding(.horizontal, 18)
                .frame(minHeight: 44)
                .background(Capsule().fill(.white.opacity(0.1)))
                .contentShape(Capsule())
        }
        .buttonStyle(PressStyle(scale: 0.94))
        .accessibilityHint("Opens a time wheel")
    }

    #if DEBUG
    private func playItself() {
        Task {
            try? await Task.sleep(for: .seconds(2))
            turning = true
            for i in 1...60 { set(405 + i * 5); try? await Task.sleep(for: .milliseconds(35)) }
            for i in 1...72 { set(705 - i * 5); try? await Task.sleep(for: .milliseconds(30)) }
            turning = false
        }
    }
    #endif
}

/// The dial for VoiceOver: one slider that moves five minutes a swipe.
private struct DialVoice: ViewModifier {
    let value: String
    let up: () -> Void
    let down: () -> Void

    func body(content: Content) -> some View {
        content
            .accessibilityElement(children: .ignore)
            .accessibilityIdentifier("alarm.dial")
            .accessibilityLabel("Wake time")
            .accessibilityValue(value)
            .accessibilityHint("Swipe up or down to move five minutes")
            .accessibilityAdjustableAction { direction in
                switch direction {
                case .increment: up()
                case .decrement: down()
                @unknown default: break
                }
            }
    }
}

/// The ring the finger can hold: the middle stays free, so the page scrolls from there.
private struct Ring: Shape {
    let inner: CGFloat
    let outer: CGFloat

    func path(in rect: CGRect) -> Path {
        var p = Path()
        let c = CGPoint(x: rect.midX, y: rect.midY)
        for r in [outer, max(0, inner)] { p.addEllipse(in: CGRect(x: c.x - r, y: c.y - r, width: r * 2, height: r * 2)) }
        return p
    }
}

/// The marks, the horizon, the glow of the wake window and the sun or moon. Animates by itself from one time to another.
private struct DialRing: View, Animatable {
    var minutes: Double
    var window: Double
    var glow: Double
    /// Midnight of the day shown and where the sun is worked out for: the disc turns from moon to sun as it moves.
    let day: Date
    let lat: Double
    let lon: Double
    let daylight: ClosedRange<Double>?

    var animatableData: AnimatablePair<Double, AnimatablePair<Double, Double>> {
        get { AnimatablePair(minutes, AnimatablePair(window, glow)) }
        set { minutes = newValue.first; window = newValue.second.first; glow = newValue.second.second }
    }

    var body: some View {
        Canvas { g, size in
            let c = CGPoint(x: size.width / 2, y: size.height / 2)
            let r = size.width / 2 - 22 - Self.spill
            func point(_ m: Double, _ radius: CGFloat) -> CGPoint {
                let a = m / 1440 * 2 * .pi + .pi / 2
                return CGPoint(x: c.x + cos(a) * radius, y: c.y + sin(a) * radius)
            }
            func arc(_ from: Double, _ to: Double, _ radius: CGFloat) -> Path {
                var p = Path()
                let n = max(2, Int(abs(to - from) / 4))
                for i in 0...n {
                    let q = point(from + (to - from) * Double(i) / Double(n), radius)
                    if i == 0 { p.move(to: q) } else { p.addLine(to: q) }
                }
                return p
            }
            g.stroke(Path(ellipseIn: CGRect(x: c.x - r, y: c.y - r, width: r * 2, height: r * 2)),
                     with: .color(.white.opacity(0.09)), lineWidth: 30)
            // The part of the day the sun is up.
            if let daylight {
                g.stroke(arc(daylight.lowerBound, daylight.upperBound, r), with: .color(Brand.dawn.opacity(0.1)), lineWidth: 30)
            }
            // A mark every quarter of an hour, which brighten as the sun comes near.
            for i in 0..<96 {
                let m = Double(i) * 15, whole = i % 4 == 0
                var away = abs(m - minutes).truncatingRemainder(dividingBy: 1440)
                away = min(away, 1440 - away)
                let near = max(0, 1 - away / 110)
                var p = Path()
                p.move(to: point(m, r - (whole ? 6 : 3) - 3 * near))
                p.addLine(to: point(m, r + (whole ? 6 : 3) + 3 * near))
                g.stroke(p, with: .color(near > 0 ? Brand.dawn.opacity(0.4 + 0.6 * near) : .white.opacity(whole ? 0.5 : 0.22)),
                         style: StrokeStyle(lineWidth: whole ? 1.8 : 1, lineCap: .round))
            }
            if window > 0.5 {
                // The light gathers towards the sun; a thin line outside the ring shows it even when the window is short.
                let from = point(minutes - window, r), to = point(minutes, r)
                let warm = Gradient(colors: [Brand.amber.opacity(0.18), Brand.amber.opacity(0.75)])
                g.stroke(arc(minutes - window, minutes, r), with: .linearGradient(warm, startPoint: from, endPoint: to),
                         style: StrokeStyle(lineWidth: 24, lineCap: .round))
                g.stroke(arc(minutes - window, minutes, r + 20), with: .color(Brand.dawn),
                         style: StrokeStyle(lineWidth: 3, lineCap: .round))
            }
            // The sun, or the moon while it is dark.
            let p = point(minutes, r)
            let height = SunClock.elevation(at: day.addingTimeInterval(minutes * 60), lat: lat, lon: lon)
            let light = min(max((height + 6) / 12, 0), 1)
            let halo = 34 + 14 * glow
            let core = Color(hex: 0xFFF1D6)
            g.fill(Path(ellipseIn: CGRect(x: p.x - halo, y: p.y - halo, width: halo * 2, height: halo * 2)),
                   with: .radialGradient(Gradient(colors: [(light > 0.5 ? Brand.amber : Color(hex: 0xBFD0FF)).opacity(0.6 + 0.2 * glow), .clear]),
                                         center: p, startRadius: 6, endRadius: halo))
            let body = 15 + 2.5 * glow
            let disc = Path(ellipseIn: CGRect(x: p.x - body, y: p.y - body, width: body * 2, height: body * 2))
            g.fill(disc, with: .radialGradient(Gradient(colors: light > 0.5 ? [core, Brand.dawn, Brand.amber] : [.white, Color(hex: 0xC9D3EC)]),
                                               center: CGPoint(x: p.x - 4, y: p.y - 4), startRadius: 1, endRadius: body * 1.5))
            if light < 1 {
                // The shaded side turns the sun into a crescent as it sinks under the horizon.
                g.drawLayer { layer in
                    layer.clip(to: disc)
                    let off = body * (0.62 + 1.6 * light)
                    layer.fill(Path(ellipseIn: CGRect(x: p.x - body + off, y: p.y - body - off * 0.35, width: body * 2, height: body * 2)),
                               with: .color(Color(hex: 0x232B4A).opacity(0.92)))
                }
            }
        }
        .padding(-Self.spill)
        .accessibilityHidden(true)
        .allowsHitTesting(false)
    }

    /// The glow of the sun reaches past the ring: the canvas is this much larger on every side, so it is never cut off.
    private static let spill: CGFloat = 34
}
