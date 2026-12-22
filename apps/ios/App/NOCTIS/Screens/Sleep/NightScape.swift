import SwiftUI
import NoctisCore

/// Last night as a place: room sound as a ridge under a band of night sky, from bedtime to getting up. Calm stretches lie low
/// and blue, louder moments rise into the lamplight, and where no reading came through the ground is simply missing. Slide a
/// finger along it and a light walks through the night: the time, what the room was doing, and the room itself in your hand.
struct NightScape: View {
    let night: SleepNight
    var height: CGFloat = 236

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ScaledMetric(relativeTo: .caption2) private var axis: CGFloat = 20
    /// How much of the night has been drawn, and whether the light is still walking along drawing it.
    @State private var drawn: CGFloat = 0
    @State private var arrived = false
    /// Where the light is, and whether it is lit.
    @State private var light: Double?
    @State private var lit = false
    /// The quarter of an hour VoiceOver stands on; nil for the whole night.
    @State private var quarter: Int?
    @State private var hand = NightHand()
    @AppStorage("noctis.nightscape.felt") private var felt = false

    private let pane = RoundedRectangle(cornerRadius: 24, style: .continuous)

    var body: some View {
        let shape = NightShape.of(night)
        GeometryReader { geo in
            picture(shape, width: geo.size.width)
        }
        .frame(height: height + axis - 20)
        .clipShape(pane)
        .overlay(pane.strokeBorder(CardRim.gradient, lineWidth: 0.75))
        .overlay {
            ScrubPad(onMove: { slide($0, shape) },
                     onEnd: { _ in
                         withAnimation(Pace.page) { felt = true }
                         rest(after: 0.5)
                     },
                     onTap: { spot in
                         slide(spot, shape)
                         rest(after: 1.8)
                     },
                     onCancel: { rest(after: 0) })
        }
        .whenFirstSeen { draw() }
        .onDisappear {
            hand.rest?.cancel()
            lit = false
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Room sound through the night")
        .accessibilityValue(quarter.map { shape.spoken(quarter: $0) } ?? RoomSoundChart.spoken(night))
        .accessibilityHint("Adjust to step through the night, a quarter of an hour at a time.")
        .accessibilityAdjustableAction { direction in step(direction, shape) }
    }

    // MARK: The picture

    private func picture(_ shape: NightShape, width: CGFloat) -> some View {
        ZStack(alignment: .topLeading) {
            ScapeSky(shape: shape)
            ScapeGround(shape: shape, axis: axis)
                .mask(alignment: .leading) { Rectangle().frame(width: max(0, width * drawn)) }
            lantern(shape, width: width)
            if shape.observed == 0 {
                Text("No readings came through")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.white.opacity(0.85))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            readout(shape, width: width)
            if arrived && !felt && !lit && shape.observed > 0 { hint.transition(.opacity) }
        }
        .allowsHitTesting(false)
    }

    /// The light that draws the night, and later follows the finger.
    private func lantern(_ shape: NightShape, width: CGFloat) -> some View {
        let x = light ?? Double(drawn)
        let px = width * CGFloat(x)
        let ridge = lit ? shape.ridge(at: x) : nil
        let y = ScapeGround.y(ridge ?? 0, in: height + axis - 20, axis: axis)
        return ZStack {
            Circle()
                .fill(RadialGradient(colors: [Brand.dawn.opacity(0.5), Brand.amber.opacity(0.16), .clear],
                                     center: .center, startRadius: 0, endRadius: 86))
                .frame(width: 172, height: 172)
                .position(x: px, y: y)
                .blendMode(.plusLighter)
            Rectangle()
                .fill(LinearGradient(colors: [.white.opacity(0), Brand.dawn.opacity(0.75)], startPoint: .top, endPoint: .bottom))
                .frame(width: 1.5, height: max(0, y - 44))
                .position(x: px, y: 44 + max(0, y - 44) / 2)
            Circle()
                .strokeBorder(Color.white, lineWidth: ridge == nil ? 1.5 : 6)
                .frame(width: 12, height: 12)
                .shadow(color: Brand.amber.opacity(0.9), radius: 8)
                .position(x: px, y: y)
                .opacity(lit ? 1 : 0)
        }
        .opacity(lit ? 1 : (drawn > 0 && !arrived && !reduceMotion ? 0.8 : 0))
    }

    private func readout(_ shape: NightShape, width: CGFloat) -> some View {
        let x = light ?? 0
        let px = width * CGFloat(x)
        let slot = shape.slot(at: x)
        let words = shape.words(forSlot: slot)
        let time = shape.date(ofSlot: slot).formatted(date: .omitted, time: .shortened)
        let ink: Color = words == "calm" ? Color(hex: 0xA9CCFF) : words == "no reading" ? .white : Brand.dawn
        return (Text(time + ", ").foregroundStyle(.white) + Text(words).foregroundStyle(ink))
            .font(.subheadline.weight(.semibold).monospacedDigit())
            .lineLimit(1)
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .background(Brand.night.opacity(0.62), in: Capsule())
            .fixedSize()
            // Over the finger, but never past the edge of the picture.
            .alignmentGuide(.leading) { d in -min(max(px - d.width / 2, 8), max(8, width - d.width - 8)) }
            .padding(.top, 10)
            .opacity(lit ? 1 : 0)
    }

    private var hint: some View {
        Label("Slide to feel the night", systemImage: "hand.draw.fill")
            .font(.footnote.weight(.semibold))
            .foregroundStyle(.white)
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .background(Brand.night.opacity(0.62), in: Capsule())
            .frame(maxWidth: .infinity)
            .padding(.top, 10)
    }

    // MARK: Drawing itself

    private func draw() {
        guard !reduceMotion else {
            drawn = 1
            arrived = true
            return
        }
        withAnimation(.easeInOut(duration: 1.7).delay(0.2)) { drawn = 1 }
        Task {
            try? await Task.sleep(for: .seconds(1.9))
            withAnimation(Pace.page) { arrived = true }
        }
    }

    // MARK: Feeling it

    private func slide(_ spot: ScrubPad.Spot, _ shape: NightShape) {
        guard spot.size.width > 0, shape.count > 0 else { return }
        hand.rest?.cancel()
        quarter = nil
        let x = min(max(Double(spot.point.x / spot.size.width), 0), 1)
        light = x
        if !lit { withAnimation(Pace.instant) { lit = true } }
        hand.pass(x, over: shape)
    }

    private func rest(after seconds: Double) {
        hand.lift()
        hand.rest?.cancel()
        hand.rest = Task {
            try? await Task.sleep(for: .seconds(seconds))
            guard !Task.isCancelled else { return }
            withAnimation(Pace.page) { lit = false }
        }
    }

    private func step(_ direction: AccessibilityAdjustmentDirection, _ shape: NightShape) {
        guard shape.quarters > 0 else { return }
        switch direction {
        case .increment: quarter = min((quarter ?? -1) + 1, shape.quarters - 1)
        case .decrement: quarter = quarter.flatMap { $0 > 0 ? $0 - 1 : nil }
        @unknown default: return
        }
        hand.rest?.cancel()
        withAnimation(reduceMotion ? nil : Pace.state) {
            lit = quarter != nil
            if let quarter { light = shape.centre(ofQuarter: quarter) }
        }
        if let quarter, let level = shape.loudest(ofQuarter: quarter) { Haptics.room(level) }
    }
}

/// What the hand has felt so far on its way along the night, so every reading it passes counts and none is played twice.
@MainActor
private final class NightHand {
    var rest: Task<Void, Never>?
    private var slot: Int?
    private var hour = 0
    /// The loudest reading passed since the last one that was felt; below zero when there was none.
    private var loudest = -1.0
    private var last = 0.0

    func pass(_ x: Double, over shape: NightShape) {
        let now = shape.slot(at: x)
        guard now != slot else { return }
        let before = slot ?? now
        let passed: ClosedRange<Int> = now > before ? (before + 1)...now : now < before ? now...(before - 1) : now...now
        loudest = max(loudest, shape.heights[passed].max() ?? -1)
        let hourNow = shape.hours.filter { $0.x <= x }.count
        let crossed = slot != nil && hourNow != hour
        slot = now
        hour = hourNow

        let time = ProcessInfo.processInfo.systemUptime
        // Twenty-five a second at most: more than that and the hand feels a buzz, not a night.
        guard time - last >= 0.04 || crossed else { return }
        if crossed {
            Haptics.hour()
        } else if loudest >= 0 {
            Haptics.room(loudest)
        }
        // A gap has nothing to feel.
        loudest = -1
        last = time
    }

    func lift() {
        slot = nil
        loudest = -1
    }
}

// MARK: - The sky

private struct ScapeSky: View {
    let shape: NightShape

    var body: some View {
        Canvas { g, size in
            let all = Path(CGRect(origin: .zero, size: size))
            g.fill(all, with: .linearGradient(Gradient(stops: shape.sky), startPoint: .zero, endPoint: CGPoint(x: size.width, y: 0)))
            g.fill(all, with: .linearGradient(Gradient(colors: [.black.opacity(0.5), .clear]),
                                              startPoint: .zero, endPoint: CGPoint(x: 0, y: size.height * 0.75)))
            for star in shape.stars {
                let c = CGPoint(x: CGFloat(star.x) * size.width, y: 6 + CGFloat(star.y) * size.height * 0.55)
                let r = CGFloat(star.size)
                g.fill(Path(ellipseIn: CGRect(x: c.x - r, y: c.y - r, width: r * 2, height: r * 2)), with: .color(.white.opacity(star.light)))
            }
        }
        .accessibilityHidden(true)
    }
}

// MARK: - The ground

private struct ScapeGround: View {
    let shape: NightShape
    let axis: CGFloat

    /// Where a height sits in a picture this tall. Silence still has some ground under it, and the top leaves room for words.
    static func y(_ h: Double, in height: CGFloat, axis: CGFloat) -> CGFloat {
        let base = height - axis - 20, top: CGFloat = 50
        return base - (base - top) * CGFloat(min(max(h, 0), 1))
    }

    var body: some View {
        Canvas { g, size in
            hills(g, size)
            glows(g, size)
            ridge(g, size)
            gaps(g, size)
            hours(g, size)
        }
        .accessibilityHidden(true)
    }

    private func foot(_ size: CGSize) -> CGFloat { size.height - axis }

    private func line(_ dots: [NightShape.Dot], _ size: CGSize) -> Path {
        Path { p in
            let points = dots.map { CGPoint(x: CGFloat($0.x) * size.width, y: Self.y($0.y, in: size.height, axis: axis)) }
            guard let first = points.first, let last = points.last else { return }
            p.move(to: first)
            for i in points.indices.dropFirst().dropLast() {
                let a = points[i], b = points[i + 1]
                p.addQuadCurve(to: CGPoint(x: (a.x + b.x) / 2, y: (a.y + b.y) / 2), control: a)
            }
            p.addLine(to: last)
        }
    }

    private func land(under dots: [NightShape.Dot], _ size: CGSize) -> Path {
        guard let first = dots.first, let last = dots.last else { return Path() }
        var p = line(dots, size)
        p.addLine(to: CGPoint(x: CGFloat(last.x) * size.width, y: foot(size)))
        p.addLine(to: CGPoint(x: CGFloat(first.x) * size.width, y: foot(size)))
        p.closeSubpath()
        return p
    }

    /// The same night further off: averaged, so the hills behind are its long swells.
    private func hills(_ g: GraphicsContext, _ size: CGSize) {
        let top = CGPoint(x: 0, y: size.height * 0.3), bottom = CGPoint(x: 0, y: foot(size))
        for run in shape.far {
            g.fill(land(under: run, size), with: .linearGradient(Gradient(colors: [Color(hex: 0x2C3670), Color(hex: 0x141A3C)]),
                                                               startPoint: top, endPoint: bottom))
        }
        for run in shape.middle {
            g.fill(land(under: run, size), with: .linearGradient(Gradient(colors: [Color(hex: 0x36468F), Color(hex: 0x182150)]),
                                                               startPoint: top, endPoint: bottom))
        }
    }

    /// Lamplight in the air over the loudest moments.
    private func glows(_ g: GraphicsContext, _ size: CGSize) {
        var light = g
        light.blendMode = .plusLighter
        for peak in shape.peaks {
            let c = CGPoint(x: CGFloat(peak.x) * size.width, y: Self.y(peak.y, in: size.height, axis: axis))
            let r = CGFloat(16 + 22 * peak.y)
            light.fill(Path(ellipseIn: CGRect(x: c.x - r, y: c.y - r, width: r * 2, height: r * 2)),
                       with: .radialGradient(Gradient(colors: [Brand.amber.opacity(0.2 * peak.y), .clear]), center: c, startRadius: 0, endRadius: r))
        }
    }

    private func ridge(_ g: GraphicsContext, _ size: CGSize) {
        let low = CGPoint(x: 0, y: Self.y(0, in: size.height, axis: axis))
        let high = CGPoint(x: 0, y: Self.y(1, in: size.height, axis: axis))
        for run in shape.near {
            g.fill(land(under: run, size), with: .linearGradient(SleepInk.heat, startPoint: low, endPoint: high))
            g.stroke(line(run, size), with: .linearGradient(SleepInk.heatEdge, startPoint: low, endPoint: high),
                     style: StrokeStyle(lineWidth: 1.6, lineCap: .round, lineJoin: .round))
        }
        // The ground darkens toward your feet, only where there is ground.
        for run in shape.near {
            guard let a = run.first, let b = run.last else { continue }
            let rect = CGRect(x: CGFloat(a.x) * size.width, y: low.y, width: CGFloat(b.x - a.x) * size.width,
                              height: foot(size) - low.y)
            g.fill(Path(rect), with: .linearGradient(Gradient(colors: [Brand.night.opacity(0), Brand.night.opacity(0.55)]),
                                                     startPoint: CGPoint(x: 0, y: rect.minY), endPoint: CGPoint(x: 0, y: rect.maxY)))
        }
    }

    /// Where no reading came through there is no ground: a dashed line across open sky, hatched below.
    private func gaps(_ g: GraphicsContext, _ size: CGSize) {
        guard !shape.gaps.isEmpty else { return }
        let top = Self.y(0.14, in: size.height, axis: axis), bottom = foot(size)
        var holes = Path(), edge = Path()
        var widest = CGRect.zero
        for gap in shape.gaps {
            let x = CGFloat(gap.lowerBound) * size.width
            let rect = CGRect(x: x, y: top, width: max(1.5, CGFloat(gap.upperBound - gap.lowerBound) * size.width), height: bottom - top)
            holes.addRect(rect)
            edge.move(to: CGPoint(x: rect.minX, y: top))
            edge.addLine(to: CGPoint(x: rect.maxX, y: top))
            if rect.width > widest.width { widest = rect }
        }
        g.drawLayer { layer in
            layer.clip(to: holes)
            var hatch = Path()
            let tall = bottom - top
            var x = -tall
            while x < size.width {
                hatch.move(to: CGPoint(x: x, y: bottom))
                hatch.addLine(to: CGPoint(x: x + tall, y: top))
                x += 7
            }
            layer.stroke(hatch, with: .color(.white.opacity(0.16)), lineWidth: 1)
        }
        g.stroke(edge, with: .color(.white.opacity(0.5)), style: StrokeStyle(lineWidth: 1, dash: [3, 4]))
        if widest.width > 84, shape.observed > 0 {
            g.draw(Text("No readings").font(.caption2.weight(.semibold)).foregroundStyle(.white.opacity(0.8)),
                   at: CGPoint(x: widest.midX, y: top - 10), anchor: .center)
        }
    }

    private func hours(_ g: GraphicsContext, _ size: CGSize) {
        g.fill(Path(CGRect(x: 0, y: foot(size), width: size.width, height: axis)), with: .color(Brand.night.opacity(0.72)))
        let label = axis * 2.6
        let fits = max(1, Int(size.width / label))
        let every = [1, 2, 3, 4, 6].first { shape.hours.count / $0 < fits } ?? 8
        for (i, hour) in shape.hours.enumerated() {
            let x = CGFloat(hour.x) * size.width
            var tick = Path()
            tick.move(to: CGPoint(x: x, y: foot(size)))
            tick.addLine(to: CGPoint(x: x, y: foot(size) + 3))
            g.stroke(tick, with: .color(.white.opacity(0.45)), lineWidth: 1)
            guard i % every == 0, x > label / 2, x < size.width - label / 2 else { continue }
            g.draw(Text(hour.date.formatted(.dateTime.hour())).font(.caption2.weight(.semibold)).foregroundStyle(.white.opacity(0.8)),
                   at: CGPoint(x: x, y: foot(size) + axis / 2 + 1), anchor: .center)
        }
    }
}

/// The same night, very small: for a row or a card. The ground is missing where the readings are.
struct RoomActivityStrip: View {
    let night: SleepNight
    var onNight = false

    var body: some View {
        let shape = NightShape.of(night)
        let missing = SleepInk.room(.missing, onNight: onNight)
        Canvas { g, size in
            for run in shape.near {
                guard let first = run.first, let last = run.last else { continue }
                var p = Path()
                p.move(to: CGPoint(x: CGFloat(first.x) * size.width, y: size.height))
                for dot in run {
                    p.addLine(to: CGPoint(x: CGFloat(dot.x) * size.width, y: size.height * CGFloat(0.9 - 0.9 * dot.y)))
                }
                p.addLine(to: CGPoint(x: CGFloat(last.x) * size.width, y: size.height))
                p.closeSubpath()
                g.fill(p, with: .linearGradient(SleepInk.heat, startPoint: CGPoint(x: 0, y: size.height * 0.9), endPoint: .zero))
            }
            for gap in shape.gaps {
                let y = size.height - 1
                var p = Path()
                p.move(to: CGPoint(x: CGFloat(gap.lowerBound) * size.width, y: y))
                p.addLine(to: CGPoint(x: CGFloat(gap.upperBound) * size.width, y: y))
                g.stroke(p, with: .color(missing), style: StrokeStyle(lineWidth: 1.5, dash: [2, 3]))
            }
        }
        .accessibilityHidden(true)
    }
}
