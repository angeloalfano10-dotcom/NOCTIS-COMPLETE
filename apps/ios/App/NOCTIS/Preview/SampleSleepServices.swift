import Foundation
import NoctisCore

/// A pretend bedroom for the preview and the demo: a quiet room with a rustle now and then. The microphone is never touched.
@MainActor
final class PretendListener: SleepListening {
    private var timer: Timer?
    private var tick = 0
    private var rng = SplitMix64(seed: 11)

    var access: MicrophoneAccess { .allowed }
    func requestAccess() async -> Bool { true }

    func start(level: @escaping @MainActor (Double) -> Void, sound: @escaping @MainActor (SleepSound) -> Void) throws {
        stop()
        timer = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.tick += 1
                var db = -61 + self.rng.unit() * 3
                if self.tick % 90 < 6 { db = -44 + self.rng.unit() * 6 }      // a rustle every nine seconds or so
                level(db)
            }
        }
    }

    func stop() {
        timer?.invalidate()
        timer = nil
    }
}
