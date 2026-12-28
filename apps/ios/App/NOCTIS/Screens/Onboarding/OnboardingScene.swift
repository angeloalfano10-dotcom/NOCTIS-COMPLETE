import SwiftUI
import NoctisCore

/// What happens on the one stage the first screens share. The welcome, the code, the wake time and the moment it is set are places
/// in the same world the app lives in: NOCTIS never leaves, and the camera moves to where each step wants it.
@MainActor @Observable
final class OnboardingScene {
    enum Step { case welcome, link, wake, done }

    private(set) var step: Step = .welcome
    /// What NOCTIS's eyes do.
    var mood: StageMood = .open { didSet { show(mood) } }
    /// The opening is over.
    private(set) var lit = false
    /// The words have arrived.
    private(set) var words = false
    /// On the way into the app: the words go first.
    private(set) var leaving = false
    /// The first alarm, once NOCTIS has confirmed it.
    private(set) var alarm: DeviceAlarm?

    @ObservationIgnored var reduceMotion = false
    @ObservationIgnored private var begun = false
    @ObservationIgnored private var opening: Task<Void, Never>?
    private var world: World { .shared }

    /// Set on the way back from the preview: the welcome has been seen, so it is simply there.
    static var skipOpening = false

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
        world.arrive(place(first))
        let seen = Self.skipOpening
        Self.skipOpening = false
        guard first == .welcome, !holdsStill, !seen else {
            settle()
            return
        }
        opening = Task { await playOpening() }
    }

    /// Two eyes open in the dark, the light comes up on NOCTIS and the first sun behind it, and it says hello.
    private func playOpening() async {
        let light = world.day.target
        world.day.jump(light - 170)
        world.tail.jump(light - 170)
        world.house.jump(0)
        world.face.feeling = .asleep
        guard await pause(420) else { return }
        world.face.feeling = .open
        world.stir()
        Haptics.heartbeat()
        guard await pause(720) else { return }
        Haptics.bloom()
        world.house.target = 1
        world.day.feel(3.4, 3.6)
        world.day.target = light
        guard await pause(780) else { return }
        withAnimation(Pace.settle) { words = true }
        guard await pause(420) else { return }
        lit = true
        world.face.act(.proud)
        world.jump()
    }

    private func pause(_ milliseconds: Int) async -> Bool {
        try? await Task.sleep(for: .milliseconds(milliseconds))
        return !Task.isCancelled
    }

    /// A tap anywhere: skips the opening on welcome, or finishes the night preview on done.
    func skip() {
        if step == .done {
            skipNight()
            return
        }
        guard begun, !lit else { return }
        withAnimation(.easeOut(duration: 0.22)) { settle() }
    }

    /// Jumps straight to the morning end-state of `playNight()` when tapped.
    func skipNight() {
        guard step == .done, opening != nil else { return }
        opening?.cancel()
        opening = nil
        world.star.target = 0
        world.house.target = 1
        world.day.feel(11, 6.6)
        if let alarm {
            let ring = alarm.hour * 60 + alarm.minute
            world.visiting = true
            world.day.target = Double(ring) > world.now ? Double(ring) : Double(ring) + 1440
        }
        mood = .happy
        world.face.act(.proud)
        Haptics.tap()
    }

    private func settle() {
        opening?.cancel()
        opening = nil
        lit = true
        words = true
        world.house.target = 1
        world.day.feel(11, 6.6)
        if step == .welcome { world.day.target = world.dawnNow + 8 }
        show(mood)
    }

    /// One step back during setup.
    func back(to step: Step) {
        world.comeBack()
        go(step)
    }

    func go(_ next: Step) {
        guard next != step else { return }
        begun = true
        opening?.cancel()
        if !lit { withAnimation(.easeOut(duration: 0.3)) { settle() } }
        withAnimation(Pace.page) { step = next }
        Haptics.bloom()
        world.faint.target = 1
        world.arrive(place(next))
        // The link and wake steps say for themselves where the eyes look.
        if next == .welcome || next == .done { mood = .open }
        if next == .done, let alarm { world.show(time: Double(alarm.hour * 60 + alarm.minute)) }
        if next == .done { opening = Task { await playNight() } }
    }

    private func place(_ step: Step) -> World.Place {
        switch step {
        case .welcome: return .welcome
        case .link: return .link
        case .wake: return .wake
        case .done: return .done
        }
    }

    private func show(_ mood: StageMood) {
        switch mood {
        case .happy: world.face.feeling = .happy
        case .sad: world.face.feeling = .sad
        case .sleepy: world.face.feeling = .sleepy
        case .closed: world.face.feeling = .asleep
        case .look(let x, let y):
            world.face.feeling = .open
            world.face.look(x, y, for: 600)
        default: world.face.feeling = .open
        }
        // Anything but a look lets the eyes go where they like again.
        if case .look = mood {} else { world.face.look(0, 0, for: 0.1) }
        world.stir()
    }

    /// The alarm is set, so here is the night it ends: the sun goes, the stars turn, NOCTIS sleeps, and the first light comes up at
    /// the very minute it will ring.
    private func playNight() async {
        guard let alarm, !holdsStill, await pause(3300) else { return }
        let ring = alarm.hour * 60 + alarm.minute
        mood = .sleepy
        world.visiting = true
        world.star.target = 1
        world.house.target = 0.35
        world.day.feel(1.5, 2.45)
        world.day.target = Double(ring) > world.now ? Double(ring) : Double(ring) + 1440
        guard await pause(700) else { return }
        mood = .closed
        for beat in 0..<9 {
            Haptics.room(0.08 + 0.05 * Double(beat % 3))
            world.stir()
            guard await pause(330) else { return }
        }
        world.star.target = 0
        world.house.target = 1
        mood = .happy
        world.face.act(.proud)
        Haptics.heartbeat()
        opening = nil
    }

    /// A digit of the code went in, or came out: NOCTIS looks at it, and the water under it feels it.
    func typed(_ count: Int, of all: Int, more: Bool) {
        guard step == .link, !holdsStill else { return }
        let x = (Double(max(0, count - 1)) / Double(max(1, all - 1)) - 0.5) * 2
        if more {
            world.drop(x * 9, 9, 0.8)
            world.face.act(.blink)
            if count == all { world.jump(0.5) }
        }
    }

    /// NOCTIS has confirmed something. The haptic belongs to whoever learned it.
    func celebrate() {
        world.flash.velocity = 9
        world.jump()
    }

    func set(_ confirmed: DeviceAlarm) {
        alarm = confirmed
        go(.done)
    }

    /// The words go, then does `then`; the camera moves on by itself.
    func leave(_ then: @escaping @MainActor () -> Void) {
        guard !leaving else { return }
        // The night may still be playing: the app opens on the real hour.
        opening?.cancel()
        world.star.target = 0
        world.house.target = 1
        world.comeBack()
        guard !holdsStill else { then(); return }
        withAnimation(.easeIn(duration: 0.22)) { leaving = true }
        Task {
            try? await Task.sleep(for: .milliseconds(230))
            then()
        }
    }
}

/// What NOCTIS's eyes do on a page. The shapes are the device's own (noctis-os `face_set_mood`): upright capsules, happy
/// arcs, sleepy half-open ovals, a closed line.
enum StageMood: Equatable {
    case open
    /// Open, looking that way: x right, y up, each from -1 to 1.
    case look(x: Double, y: Double)
    case happy, sleepy, closed, surprised, sad
    /// Cross, from 0 (a little put out) to 1 (furious): the tops of the eyes slope down towards the middle.
    case cross(Double)
}
