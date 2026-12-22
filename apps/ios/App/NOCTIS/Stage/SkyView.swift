import SwiftUI
import NoctisCore

/// The sky behind every page, drawn live, the way the approved mockup drew it: its colours follow the sun's real height
/// minute by minute, the sun or the moon (in its real phase) walks the dotted arc, and the weather is painted over it with the
/// mockup's own clouds, rain, snow, fog and storm. Three layers: `back` (the sky itself), `fall` (rain and snow behind
/// NOCTIS) and `front` (the few drops, flakes and mist in front of NOCTIS, and the splashes on its sill).
///
/// Everything is placed in the mockup's 402 by 874 point page and scaled to the screen.
struct SkyView: View {
    enum Layer { case back, fall, front }

    let fade: SkyFade
    let place: (lat: Double, lon: Double)?
    var layer: Layer = .back
    /// Draw the sky of another moment (the Sleep page shows last night's) instead of now.
    var fixedTime: Date?
    /// Where the sill's far edge and front edge are, as fractions of the view's height: rain stops there and splashes on it.
    var sill: (top: Double, front: Double) = (470.0 / 874, 540.0 / 874)

    @Environment(\.noctisNow) private var adjustNow
    @Environment(\.accessibilityReduceMotion) private var systemReduceMotion

    /// Still with Reduce Motion, and in the demo: the screenshot tests wait for the app to be idle before each step, and a
    /// sky that never stops moving never is.
    private var reduceMotion: Bool {
        #if DEBUG
        if Demo.scenario != nil && !Demo.live { return true }
        #endif
        return systemReduceMotion
    }

    var body: some View {
        let now = Date()
        let parts = fade.parts(at: fixedTime ?? adjustNow(now), clock: now, lat: place?.lat, lon: place?.lon)
        TimelineView(.animation(minimumInterval: interval(parts, at: now), paused: false)) { context in
            Canvas(rendersAsynchronously: false) { g, size in
                let date = context.date
                let sunDate = fixedTime ?? adjustNow(date)
                let parts = fade.parts(at: sunDate, clock: date, lat: place?.lat, lon: place?.lon)
                let look = fade.look(at: sunDate, clock: date, lat: place?.lat, lon: place?.lon)
                let painter = SkyPainter(g: g, size: size, look: look, parts: parts, sunDate: sunDate,
                                         t: reduceMotion ? 0 : date.timeIntervalSinceReferenceDate,
                                         still: reduceMotion, sill: sill)
                switch layer {
                case .back: painter.paintBack()
                case .fall: painter.paintFall()
                case .front: painter.paintFront()
                }
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    /// Smooth motion for falling rain and snow; a gentle pace for drifting clouds; a slow tick for a still sky.
    private func interval(_ parts: [(look: SkyLook, weight: Double)], at now: Date) -> Double {
        if fade.isFading(at: now) { return 1.0 / 30 }
        if reduceMotion { return 30 }
        let falling = parts.contains { $0.look.rain > 0.01 || $0.look.snow > 0.01 }
        switch layer {
        case .fall, .front:
            if falling { return 1.0 / 30 }
            return parts.contains { $0.look.fog > 0.01 } ? 1.0 / 15 : 30
        case .back:
            if parts.contains(where: { $0.look.lightning }) { return 1.0 / 30 }
            return parts.contains { $0.look.clouds > 0.05 || $0.look.fog > 0.01 } ? 1.0 / 12 : 1.0 / 6
        }
    }
}
