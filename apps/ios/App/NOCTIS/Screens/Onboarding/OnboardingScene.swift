import SceneKit
import SwiftUI
import NoctisCore

/// What happens on the one stage the first screens share. The welcome, the code, the wake time and the moment it is set are
/// the same night: NOCTIS never leaves, the camera moves to where each step wants it and the sky moves on behind it.
@MainActor @Observable
final class OnboardingScene {
    enum Step { case welcome, link, wake, done }

    private(set) var step: Step = .welcome
    /// What NOCTIS's eyes do.
    var mood: StageMood = .closed

    // MARK: The light

    /// Where the sun is, in degrees, and whether it is on its way down: the whole sky, and the light on NOCTIS, follow from these.
    private(set) var elevation = Night.deep
    private(set) var evening = 0.0
    /// How long the light on NOCTIS takes to follow the sky.
    private(set) var lightSeconds = 0.0

    var look: SkyLook { Self.look(elevation: elevation, evening: evening) }

    static func look(elevation: Double, evening: Double) -> SkyLook {
        Sky.look(elevation: elevation, isDay: elevation > 0, arcProgress: 0.3, evening: evening, condition: .clear)
    }

    private enum Night {
        static let deep = -16.0
        /// The first light at the horizon with the night still overhead.
        static let firstLight = -7.0
    }

    // MARK: The opening

    /// The eyes are open in the dark.
    private(set) var eyesShown = false
    /// How far the lamplight has spread from the eyes.
    private(set) var spread: CGFloat = 1
    private(set) var dark = 1.0
    /// The opening is over: nothing covers the stage any more.
    private(set) var lit = false
    /// The words have arrived.
    private(set) var words = false
    /// On the way into the app: NOCTIS steps aside first, because the next page stands it somewhere else.
    private(set) var leaving = false
    /// Counts what NOCTIS has confirmed; each one sends rings of light out from it.
    private(set) var rings = 0

    @ObservationIgnored var reduceMotion = false
    @ObservationIgnored private var begun = false
    @ObservationIgnored private var opening: Task<Void, Never>?

    /// The demo holds still for its pictures, unless it is being filmed.
    static var still: Bool {
        #if DEBUG
        return Demo.scenario != nil && !Demo.live
        #else
        return false
        #endif
    }

    private var holdsStill: Bool { reduceMotion || Self.still }

    /// Starts the stage at `first`. Only the welcome has an opening; everything else is simply there.
    func begin(at first: Step) {
        guard !begun else { return }
        begun = true
        step = first
        guard first == .welcome, !holdsStill else {
            settle()
            return
        }
        opening = Task { await playOpening() }
    }

    /// Two eyes open in the dark, the lamplight spreads from them, first light comes up behind, and NOCTIS says hello.
    private func playOpening() async {
        guard await pause(220) else { return }
        withAnimation(.easeOut(duration: 0.22)) { eyesShown = true }
        mood = .open
        Haptics.heartbeat()
        guard await pause(620) else { return }
        Haptics.bloom()
        lightSeconds = 1.1
        withAnimation(.easeOut(duration: 1.1)) { elevation = Night.firstLight }
        withAnimation(.easeIn(duration: 0.8)) { spread = 15 }
        withAnimation(.easeOut(duration: 0.5).delay(0.35)) { dark = 0 }
        guard await pause(520) else { return }
        withAnimation(Pace.settle) { words = true }
        guard await pause(400) else { return }
        lit = true
        mood = .happy
        NoctisScene.shared.hop()
        guard await pause(370) else { return }
        Haptics.land()
        guard await pause(650) else { return }
        if step == .welcome { mood = .open }
    }

    private func pause(_ milliseconds: Int) async -> Bool {
        try? await Task.sleep(for: .milliseconds(milliseconds))
        return !Task.isCancelled
    }

    /// A tap anywhere: everything is there at once.
    func skip() {
        guard begun, !lit else { return }
        withAnimation(.easeOut(duration: 0.22)) { settle() }
    }

    private func settle() {
        opening?.cancel()
        opening = nil
        lightSeconds = 0.2
        let sky = Self.sky(for: step)
        elevation = sky.elevation
        evening = sky.evening
        eyesShown = true
        dark = 0
        lit = true
        words = true
        if mood == .closed { mood = .open }
    }

    // MARK: From step to step

    func go(_ next: Step) {
        guard next != step else { return }
        begun = true
        if !lit { withAnimation(.easeOut(duration: 0.3)) { settle() } }
        opening?.cancel()
        opening = nil
        withAnimation(Pace.page) { step = next }
        // The link and wake steps say for themselves where the eyes look.
        if next == .welcome || next == .done { mood = .open }
        let sky = Self.sky(for: next)
        lightSeconds = holdsStill ? 0 : 1.4
        withAnimation(holdsStill ? nil : .easeInOut(duration: 1.4)) {
            elevation = sky.elevation
            evening = sky.evening
        }
        reframe()
    }

    /// First light to say hello, night for the quiet part, the sky of the wake time while it is picked, and night again
    /// once it is set.
    private static func sky(for step: Step) -> (elevation: Double, evening: Double) {
        switch step {
        case .welcome: return (Night.firstLight, 0)
        case .link: return (-11, 0)
        case .wake: return (-3, 0)
        case .done: return (-13, 1)
        }
    }

    /// The sky at the wake time being picked. Never brighter than the first sun, so the page stays a bedroom at night.
    func follow(_ time: Date, place: Place?) {
        guard step == .wake else { return }
        let sun = Sky.look(at: time, weather: nil, lat: place?.lat, lon: place?.lon).sunElevation
        let late = Calendar.current.component(.hour, from: time) >= 13
        lightSeconds = holdsStill ? 0 : 0.4
        withAnimation(holdsStill ? nil : .smooth(duration: 0.4)) {
            elevation = min(max(sun, -14), 3)
            evening = late ? 1 : 0
        }
    }

    /// NOCTIS has confirmed something. The haptic belongs to whoever learned it.
    func celebrate(hop: Bool) {
        rings += 1
        if hop && !reduceMotion { NoctisScene.shared.hop() }
    }

    /// The first alarm, once NOCTIS has confirmed it.
    private(set) var alarm: DeviceAlarm?

    func set(_ confirmed: DeviceAlarm) {
        alarm = confirmed
        go(.done)
    }

    /// Steps aside, then does `then`.
    func leave(_ then: @escaping @MainActor () -> Void) {
        guard !leaving else { return }
        guard !holdsStill else { then(); return }
        withAnimation(.easeIn(duration: 0.22)) { leaving = true }
        Task {
            try? await Task.sleep(for: .milliseconds(230))
            then()
        }
    }

    // MARK: Touch

    @ObservationIgnored private var turning = false

    func tapped() {
        guard lit else { skip(); return }
        if !reduceMotion { Haptics.poke(NoctisScene.shared.poke()) }
    }

    func turn(by translation: CGSize) {
        guard lit, !reduceMotion, turning || abs(translation.width) > abs(translation.height) else { return }
        if !turning { Haptics.selection() }
        turning = true
        NoctisScene.shared.drag(by: translation.width)
    }

    func letGo() {
        guard turning else { return }
        turning = false
        NoctisScene.shared.endDrag()
    }

    // MARK: Where NOCTIS stands

    /// The whole screen, which the stage fills.
    private(set) var size: CGSize = .zero
    private(set) var framing: NoctisScene.Framing?
    /// The space each step leaves for NOCTIS, on the screen.
    @ObservationIgnored private var slots: [Step: CGRect] = [:]

    func resize(_ now: CGSize) {
        guard now != size else { return }
        size = now
        reframe()
    }

    func place(_ slot: CGRect, for owner: Step) {
        slots[owner] = slot
        if owner == step { reframe() }
    }

    /// How tall that space is. NOCTIS is big where it is the point of the page and steps back where something else is.
    func slotHeight(_ which: Step) -> CGFloat {
        let h = size.height > 100 ? size.height : 780, w = size.width > 100 ? size.width : 390
        switch which {
        case .welcome, .done: return min(h * 0.48, w)
        case .link: return min(h * 0.215, 196)
        case .wake: return min(h * 0.165, 146)
        }
    }

    /// Moves the camera so NOCTIS stands in the step's space: a glide from step to step, and in step with a scrolling page.
    private func reframe() {
        guard let slot = slots[step], slot.height > 40, size.height > 100 else { return }
        let scale = Double(min(slot.width / 13.5, slot.height / 12.5))
        let x = Double(slot.midX) + scale * 0.4, y = Double(slot.maxY) - scale * 6.75
        let next = NoctisScene.Framing(screenHeight: Double(size.height), centre: (x: x, y: y),
                                       pointsPerCentimetre: scale, width: Double(size.width))
        guard next != framing else { return }
        var glides = false
        if let now = framing, !holdsStill {
            glides = abs(now.centre.y - next.centre.y) > 24 || abs(now.pointsPerCentimetre - scale) > 0.4
        }
        NoctisScene.shared.frame(next, animated: glides)
        // The same curve and time as the camera's, so the horizon stays on the sill.
        withAnimation(glides ? .easeInOut(duration: 0.45) : nil) { framing = next }
    }

    /// The sill's far edge, where the sky ends, and its front edge, where the page's own dark begins.
    var sill: (back: CGFloat, front: CGFloat) {
        guard let framing else { return (size.height * 0.5, size.height * 0.56) }
        let edges = NoctisScene.sillEdges(framing)
        return (CGFloat(edges.top), CGFloat(edges.front))
    }

    /// Between NOCTIS's eyes, on the screen: on the glass, with NOCTIS turned the way it rests.
    var face: CGPoint {
        guard let framing else { return CGPoint(x: size.width / 2, y: size.height * 0.3) }
        let p = NoctisScene.project(SCNVector3(-1.58, 4.86, 2.9), framing)
        return CGPoint(x: p.x, y: p.y)
    }

    /// Points to one centimetre of NOCTIS.
    var scale: CGFloat { CGFloat(framing?.pointsPerCentimetre ?? 20) }
}

// MARK: - The stage

/// The sky, NOCTIS on its sill, and the dark the page's words stand on. It fills the screen and stays put from the first
/// frame to the last.
struct OnboardingStage: View {
    let scene: OnboardingScene
    @Environment(\.scenePhase) private var phase

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .topLeading) {
                Brand.night
                NightToDawn(elevation: scene.elevation, evening: scene.evening)
                    .frame(width: geo.size.width, height: max(scene.sill.back + 6, 1))
                noctis
                StageFloor()
                    .frame(width: geo.size.width, height: geo.size.height)
                    .offset(y: scene.sill.front - 8)
                LampRings(trigger: scene.rings)
                    .frame(width: scene.scale * 17, height: scene.scale * 17)
                    .position(scene.face)
                if !scene.lit { cover }
            }
            .frame(width: geo.size.width, height: geo.size.height, alignment: .topLeading)
            .clipped()
            .onChange(of: geo.size, initial: true) { _, size in scene.resize(size) }
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private var noctis: some View {
        // No framing here: the scene moves the camera itself, so it can glide.
        NoctisStageView(look: scene.look, duration: scene.lightSeconds, mood: scene.mood, active: phase != .background)
            .opacity(scene.leaving ? 0 : 1)
    }

    /// The dark before the lamp is lit, with a soft hole where the eyes are. The hole grows until the dark is gone.
    private var cover: some View {
        let across = scene.scale * 4.8
        return ZStack {
            Color.black
            Circle()
                .fill(RadialGradient(stops: [.init(color: .black, location: 0.6), .init(color: .clear, location: 1)],
                                     center: .center, startRadius: 0, endRadius: across / 2))
                .frame(width: across, height: across)
                .scaleEffect(scene.spread)
                .opacity(scene.eyesShown ? 1 : 0)
                .position(scene.face)
                .blendMode(.destinationOut)
        }
        .compositingGroup()
        .opacity(scene.dark)
    }
}

/// From the sill's front edge down, the night the words stand on. It stands in for the stone's front, so every word reads.
private struct StageFloor: View {
    var body: some View {
        VStack(spacing: 0) {
            LinearGradient(colors: [Brand.night.opacity(0), Brand.night], startPoint: .top, endPoint: .bottom).frame(height: 36)
            Brand.night
        }
    }
}

/// The sky from deep night to first light, moving smoothly between any two moments, with a few stars that shimmer.
private struct NightToDawn: View, Animatable {
    var elevation: Double
    var evening: Double

    var animatableData: AnimatablePair<Double, Double> {
        get { AnimatablePair(elevation, evening) }
        set { elevation = newValue.first; evening = newValue.second }
    }

    var body: some View {
        let look = OnboardingScene.look(elevation: elevation, evening: evening)
        ZStack {
            LinearGradient(colors: look.gradient.map(\.color), startPoint: .top, endPoint: .bottom)
            // The status bar and the wordmark always stand on the night overhead.
            LinearGradient(colors: [.black.opacity(0.4), .clear], startPoint: .top, endPoint: .center)
            StageStars().opacity(max(look.stars, 0.55))
        }
    }
}

private struct StageStars: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var phase

    var body: some View {
        let still = reduceMotion || OnboardingScene.still
        TimelineView(.animation(minimumInterval: 1.0 / 12, paused: still || phase != .active)) { time in
            Canvas { g, size in
                let t = still ? 0 : time.date.timeIntervalSinceReferenceDate
                let w = Double(size.width), h = Double(size.height)
                for i in 0..<64 {
                    let k = Double(i)
                    // Spread evenly without a pattern, thinning out towards the horizon.
                    let x = (k * 0.618034).truncatingRemainder(dividingBy: 1)
                    let y = pow((k * 0.754878).truncatingRemainder(dividingBy: 1), 1.4) * 0.8
                    let r = 0.5 + Double((i * 7) % 5) * 0.16
                    let shimmer = i % 3 == 0 ? 0.65 + 0.35 * sin(t * (0.7 + Double(i % 7) * 0.2) + k) : 1
                    let light = (0.3 + Double((i * 13) % 6) * 0.11) * shimmer * (1 - y)
                    let box = CGRect(x: x * w - r, y: y * h - r, width: r * 2, height: r * 2)
                    g.fill(Path(ellipseIn: box), with: .color(.white.opacity(light)))
                }
            }
        }
    }
}
