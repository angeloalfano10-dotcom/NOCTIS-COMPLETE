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
        guard first == .welcome, !holdsStill else {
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

    /// A tap anywhere: everything is there at once.
    func skip() {
        guard begun, !lit else { return }
        withAnimation(.easeOut(duration: 0.22)) { settle() }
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

    func go(_ next: Step) {
        guard next != step else { return }
        begun = true
        if !lit { withAnimation(.easeOut(duration: 0.3)) { settle() } }
        withAnimation(Pace.page) { step = next }
        world.faint.target = 1
        world.arrive(place(next))
        // The link and wake steps say for themselves where the eyes look.
        if next == .welcome || next == .done { mood = .open }
        if next == .done, let alarm { world.show(time: Double(alarm.hour * 60 + alarm.minute)) }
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
        guard !holdsStill else { then(); return }
        withAnimation(.easeIn(duration: 0.22)) { leaving = true }
        Task {
            try? await Task.sleep(for: .milliseconds(230))
            then()
        }
    }
}
