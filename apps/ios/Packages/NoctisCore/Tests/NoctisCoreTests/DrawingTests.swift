import Foundation
import XCTest
@testable import NoctisCore

final class SVGPathTests: XCTestCase {
    /// Points along the commands, enough to find the box a drawing fits in.
    private func box(_ commands: [PathCommand]) -> (minX: Double, minY: Double, maxX: Double, maxY: Double) {
        var pts: [(Double, Double)] = []
        var cur = (0.0, 0.0)
        for c in commands {
            switch c {
            case .move(let x, let y), .line(let x, let y):
                cur = (x, y); pts.append(cur)
            case .cubic(let c1x, let c1y, let c2x, let c2y, let x, let y):
                for i in 1...64 {
                    let t = Double(i) / 64, u = 1 - t
                    pts.append((u * u * u * cur.0 + 3 * u * u * t * c1x + 3 * u * t * t * c2x + t * t * t * x,
                                u * u * u * cur.1 + 3 * u * u * t * c1y + 3 * u * t * t * c2y + t * t * t * y))
                }
                cur = (x, y)
            case .close: break
            }
        }
        return (pts.map(\.0).min() ?? 0, pts.map(\.1).min() ?? 0, pts.map(\.0).max() ?? 0, pts.map(\.1).max() ?? 0)
    }

    private func assertBox(_ commands: [PathCommand], _ expected: (Double, Double, Double, Double), _ name: String,
                           file: StaticString = #filePath, line: UInt = #line) {
        let b = box(commands)
        XCTAssertEqual(b.minX, expected.0, accuracy: 0.03, "\(name) left", file: file, line: line)
        XCTAssertEqual(b.minY, expected.1, accuracy: 0.03, "\(name) top", file: file, line: line)
        XCTAssertEqual(b.maxX, expected.2, accuracy: 0.03, "\(name) right", file: file, line: line)
        XCTAssertEqual(b.maxY, expected.3, accuracy: 0.03, "\(name) bottom", file: file, line: line)
    }

    func testLinesAbsoluteRelativeAndImplicit() {
        XCTAssertEqual(SVGPath.parse("M1 2L3 4 5 6z"),
                       [.move(x: 1, y: 2), .line(x: 3, y: 4), .line(x: 5, y: 6), .close])
        XCTAssertEqual(SVGPath.parse("m1 2l3 4 5 6"),
                       [.move(x: 1, y: 2), .line(x: 4, y: 6), .line(x: 9, y: 12)])
        XCTAssertEqual(SVGPath.parse("M0 0H10V5h-4v-2"),
                       [.move(x: 0, y: 0), .line(x: 10, y: 0), .line(x: 10, y: 5), .line(x: 6, y: 5), .line(x: 6, y: 3)])
        XCTAssertEqual(SVGPath.parse("M15 5l-7 7 7 7"),
                       [.move(x: 15, y: 5), .line(x: 8, y: 12), .line(x: 15, y: 19)])
    }

    func testNumbersWithSignsDotsAndCommas() {
        XCTAssertEqual(SVGPath.parse("M1.5.5L-2-3"), [.move(x: 1.5, y: 0.5), .line(x: -2, y: -3)])
        XCTAssertEqual(SVGPath.parse("M1,2,L3,4"), [.move(x: 1, y: 2), .line(x: 3, y: 4)])
        XCTAssertEqual(SVGPath.parse("M1e1 2E-1"), [.move(x: 10, y: 0.2)])
    }

    func testCloseGoesBackToTheStartOfTheSubpath() {
        // after z, a relative move starts from where the subpath began
        XCTAssertEqual(SVGPath.parse("M10 10l5 0 0 5zm1 1l2 0"),
                       [.move(x: 10, y: 10), .line(x: 15, y: 10), .line(x: 15, y: 15), .close, .move(x: 11, y: 11), .line(x: 13, y: 11)])
    }

    func testCubicAndSmoothCubic() {
        let c = SVGPath.parse("M0 0C1 2 3 4 5 6S9 8 10 10")
        XCTAssertEqual(c, [.move(x: 0, y: 0),
                           .cubic(c1x: 1, c1y: 2, c2x: 3, c2y: 4, x: 5, y: 6),
                           .cubic(c1x: 7, c1y: 8, c2x: 9, c2y: 8, x: 10, y: 10)], "S mirrors the last control point")
        XCTAssertEqual(SVGPath.parse("M1 1c1 2 3 4 5 6"),
                       [.move(x: 1, y: 1), .cubic(c1x: 2, c1y: 3, c2x: 4, c2y: 5, x: 6, y: 7)])
    }

    func testQuadraticBecomesCubic() {
        let q = SVGPath.parse("M0 0Q3 3 6 0")
        guard case .cubic(let c1x, let c1y, let c2x, let c2y, let x, let y) = q[1] else { return XCTFail("not a curve") }
        XCTAssertEqual([c1x, c1y, c2x, c2y, x, y], [2, 2, 4, 2, 6, 0])
    }

    func testQuarterArcIsOneCurveThroughTheRightPoints() {
        let a = SVGPath.parse("M10 0A10 10 0 0 1 20 10")
        XCTAssertEqual(a.count, 2)
        guard case .cubic(let c1x, let c1y, let c2x, let c2y, let x, let y) = a[1] else { return XCTFail("not a curve") }
        XCTAssertEqual(c1x, 15.523, accuracy: 0.001)
        XCTAssertEqual(c1y, 0, accuracy: 0.001)
        XCTAssertEqual(c2x, 20, accuracy: 0.001)
        XCTAssertEqual(c2y, 4.477, accuracy: 0.001)
        XCTAssertEqual(x, 20); XCTAssertEqual(y, 10)
        // the middle of the curve sits on the circle
        let mx = (10 + 3 * c1x + 3 * c2x + x) / 8, my = (0 + 3 * c1y + 3 * c2y + y) / 8
        XCTAssertEqual(hypot(mx - 10, my - 10), 10, accuracy: 0.01)
    }

    func testArcSweepFlagPicksTheSide() {
        // from (0,0) to (10,0) with radius 5: sweep 1 bows up (y negative), sweep 0 bows down, in SVG's y-down space
        let up = box(SVGPath.parse("M0 0A5 5 0 0 1 10 0"))
        let down = box(SVGPath.parse("M0 0A5 5 0 0 0 10 0"))
        XCTAssertEqual(up.minY, -5, accuracy: 0.03)
        XCTAssertEqual(down.maxY, 5, accuracy: 0.03)
    }

    func testArcWithTooSmallRadiusIsScaledUp() {
        let b = box(SVGPath.parse("M0 0A1 1 0 0 1 10 0"))
        XCTAssertEqual(b.minY, -5, accuracy: 0.03, "the radius grows to 5 so the arc can reach")
    }

    func testFlagsWrittenWithoutSpaces() {
        // "a1 1 0 011 1" = rx 1, ry 1, rotation 0, large 0, sweep 1, then x 1, y 1
        let a = SVGPath.parse("M0 0a1 1 0 011 1")
        XCTAssertEqual(a.count, 2)
        guard case .cubic(_, _, _, _, let x, let y) = a[1] else { return XCTFail("not a curve") }
        XCTAssertEqual(x, 1); XCTAssertEqual(y, 1)
    }

    func testUnknownCommandStopsInsteadOfGuessing() {
        XCTAssertEqual(SVGPath.parse("M1 2L3 4X5 6"), [.move(x: 1, y: 2), .line(x: 3, y: 4)])
        XCTAssertEqual(SVGPath.parse(""), [])
        XCTAssertEqual(SVGPath.parse("L1 2"), [.line(x: 1, y: 2)])
        XCTAssertEqual(SVGPath.parse("M1"), [], "a move missing its y draws nothing")
    }

    // MARK: Every icon, against a reference reader (svgpathtools): same box, to 0.03

    private let reference: [GlyphData.Name: (Double, Double, Double, Double)] = [
        .back: (8.000, 5.000, 15.000, 19.000),
        .chevron: (9.500, 6.000, 15.500, 18.000),
        .close: (6.500, 6.500, 17.500, 17.500),
        .plus: (5.500, 5.500, 18.500, 18.500),
        .check: (5.500, 8.000, 18.500, 16.700),
        .calendar: (4.000, 3.500, 20.000, 20.000),
        .mail: (3.000, 6.000, 21.000, 18.000),
        .voice: (4.000, 4.500, 20.000, 19.500),
        .moon: (4.432, 4.500, 19.500, 19.568),
        .device: (4.500, 4.500, 19.500, 19.500),
        .person: (4.800, 4.400, 19.200, 19.800),
        .people: (3.000, 4.900, 21.000, 19.000),
        .sun: (2.800, 2.800, 21.200, 21.200),
        .pin: (5.200, 2.400, 18.800, 20.800),
        .trash: (4.500, 4.500, 19.500, 19.500),
        .eye: (2.500, 5.500, 21.500, 18.500),
        .eyeOff: (2.500, 3.500, 21.500, 20.500),
        .link: (4.500, 4.500, 19.500, 19.500),
        .shield: (5.000, 3.200, 19.000, 20.800),
        .info: (3.000, 3.000, 21.000, 21.000),
        .refresh: (4.501, 4.093, 19.800, 19.093),
        .signOut: (5.800, 4.500, 19.000, 19.500),
        .lock: (5.000, 3.000, 19.000, 20.500),
        .quote: (5.000, 7.700, 18.200, 19.800),
        .send: (3.500, 3.500, 20.500, 20.500),
        .wifi: (2.800, 5.466, 21.200, 19.300),
    ]

    func testEveryIconReadsToTheSameBoxAsAReferenceReader() {
        XCTAssertEqual(Set(reference.keys), Set(GlyphData.Name.allCases), "every icon has a reference")
        for name in GlyphData.Name.allCases {
            let commands = GlyphData.paths(name).flatMap { SVGPath.parse($0) }
            XCTAssertFalse(commands.isEmpty, "\(name) draws something")
            assertBox(commands, reference[name]!, "\(name)")
        }
    }

    func testCrescentAndGoogleG() {
        assertBox(SVGPath.parse(GlyphData.crescent), (2.555, 1.989, 21.8, 21.989), "crescent")
        let expected: [(Double, Double, Double, Double)] = [(2.56, 0.0, 40.06, 19.41), (24.0, 20.0, 46.98, 42.2),
                                                           (0.0, 13.22, 10.53, 34.78), (2.55, 28.58, 39.89, 48.0)]
        XCTAssertEqual(GlyphData.googleG.count, 4)
        for (i, part) in GlyphData.googleG.enumerated() {
            assertBox(SVGPath.parse(part.path), expected[i], "google part \(i)")
        }
    }
}

final class EyesTests: XCTestCase {
    private func run(_ a: EyesAnimator, seconds: Double, fps: Double = 60, from t0: Double = 0, each: (Double, EyePose) -> Void = { _, _ in }) -> EyePose {
        var pose = EyePose()
        var t = t0
        let end = t0 + seconds
        while t <= end {
            pose = a.pose(at: t)
            each(t, pose)
            t += 1 / fps
        }
        return pose
    }

    func testLayoutOfTheRestingEyes() {
        let d = EyesLayout.domes(for: EyePose(), width: 160, height: 100)
        XCTAssertEqual(d.count, 2)
        let w = min(160 * 0.27, 100 * 0.75)                       // 43.2
        XCTAssertEqual(d[0].width, w, accuracy: 1e-9)
        XCTAssertEqual(d[0].height, w * 1.16, accuracy: 1e-9)
        XCTAssertEqual(d[0].topRadiusX, w / 2, accuracy: 1e-9)
        XCTAssertEqual(d[0].topRadiusY, w / 2, accuracy: 1e-9, "a full round top when open")
        XCTAssertEqual(d[0].bottomRadius, w * 0.14, accuracy: 1e-9)
        // with a gap of 0.95 of an eye between them
        XCTAssertEqual((d[0].x + d[1].x + d[1].width) / 2, 80, accuracy: 1e-9, "the pair is centred")
        XCTAssertEqual(d[1].x - (d[0].x + d[0].width), w * 0.95, accuracy: 1e-9)
        XCTAssertEqual(d[0].y + d[0].height / 2, 50, accuracy: 1e-9)
    }

    func testShutEyesAreFlatAndLookingMovesThePair() {
        let shut = EyesLayout.domes(for: EyePose(open: 0.06), width: 160, height: 100)
        XCTAssertLessThan(shut[0].height, 4)
        XCTAssertEqual(shut[0].topRadiusY, shut[0].height * 0.62, accuracy: 1e-9)
        let right = EyesLayout.domes(for: EyePose(lookX: 1), width: 160, height: 100)
        let rest = EyesLayout.domes(for: EyePose(), width: 160, height: 100)
        XCTAssertGreaterThan(right[0].x, rest[0].x)
        XCTAssertGreaterThan(right[1].width, right[0].width, "the eye on the side it looks to is a little larger")
    }

    func testStartsAtRestAndStaysInRange() {
        let a = EyesAnimator(seed: 3)
        XCTAssertEqual(a.pose(at: 0), EyePose())
        var blinks = 0, wasShut = false
        var maxLook = 0.0
        _ = run(a, seconds: 180) { _, p in
            XCTAssertGreaterThanOrEqual(p.open, 0.05); XCTAssertLessThanOrEqual(p.open, 1)
            XCTAssertLessThanOrEqual(abs(p.lookX), 1.0); XCTAssertLessThanOrEqual(abs(p.lookY), 1.0)
            XCTAssertGreaterThanOrEqual(p.squash, 0.7); XCTAssertLessThanOrEqual(p.squash, 1.2)
            XCTAssertLessThanOrEqual(p.lift, 0.1); XCTAssertGreaterThanOrEqual(p.lift, -0.05)
            if p.open < 0.2 { if !wasShut { blinks += 1 }; wasShut = true } else { wasShut = false }
            maxLook = max(maxLook, abs(p.lookX))
        }
        XCTAssertGreaterThan(blinks, 20, "about one blink every 4 s")
        XCTAssertLessThan(blinks, 90)
        XCTAssertGreaterThan(maxLook, 0.5, "it glances now and then")
    }

    func testTheSameSeedGivesTheSameBehaviour() {
        func trace(_ seed: UInt64) -> [EyePose] {
            let a = EyesAnimator(seed: seed)
            var out: [EyePose] = []
            _ = run(a, seconds: 30, fps: 30) { _, p in out.append(p) }
            return out
        }
        XCTAssertEqual(trace(9), trace(9))
        XCTAssertNotEqual(trace(9), trace(10))
    }

    func testHopLiftsSquashesAndLandsAgain() {
        let a = EyesAnimator(seed: 5)
        _ = run(a, seconds: 1)
        a.hop()
        var minLift = 0.0, minSquash = 1.0, maxSquash = 1.0, t = 1.0
        var settledAt: Double?
        _ = run(a, seconds: 2.5, from: 1.0 + 1 / 60) { time, p in
            minLift = min(minLift, p.lift); minSquash = min(minSquash, p.squash); maxSquash = max(maxSquash, p.squash)
            if time > 1.6, abs(p.lift) < 0.03, settledAt == nil { settledAt = time }
            t = time
        }
        XCTAssertLessThan(minLift, -0.9, "up to the top of the jump")
        XCTAssertLessThan(minSquash, 0.9, "squashes first")
        XCTAssertGreaterThan(maxSquash, 1.02, "then stretches")
        XCTAssertNotNil(settledAt)
        XCTAssertLessThan(settledAt ?? 99, 2.6, "and is back down well within two seconds")
    }

    func testSleepIsNearlyShutAndBreathesWithoutBlinking() {
        let a = EyesAnimator(mood: .sleep, seed: 2)
        var maxOpen = 0.0, minSquash = 2.0, maxSquash = 0.0
        _ = run(a, seconds: 30) { t, p in
            if t > 3 { maxOpen = max(maxOpen, p.open); minSquash = min(minSquash, p.squash); maxSquash = max(maxSquash, p.squash) }
            XCTAssertEqual(p.lookX, 0, accuracy: 0.05)
        }
        XCTAssertEqual(maxOpen, 0.12, accuracy: 0.02)
        XCTAssertGreaterThan(maxSquash - minSquash, 0.03, "breathing")
        XCTAssertLessThan(maxSquash, 1.05)
    }

    func testChangingMoodWakesTheEyes() {
        let a = EyesAnimator(mood: .sleep, seed: 2)
        _ = run(a, seconds: 3)
        a.mood = .rest
        let p = run(a, seconds: 2, from: 3.02)
        XCTAssertGreaterThan(p.open, 0.9 * 0.06 + 0.5, "open again")
    }

    func testThinkingLooksFromSideToSide() {
        let a = EyesAnimator(mood: .think, seed: 2)
        var left = false, right = false
        _ = run(a, seconds: 6) { _, p in
            if p.lookX < -0.5 { left = true }
            if p.lookX > 0.5 { right = true }
        }
        XCTAssertTrue(left && right)
    }

    func testLookingTowardATouchAndLettingGo() {
        let a = EyesAnimator(seed: 4)
        _ = run(a, seconds: 0.5)
        a.look(x: 1, y: -1)
        let p = run(a, seconds: 1.2, from: 0.52)
        XCTAssertGreaterThan(p.lookX, 0.85)
        XCTAssertLessThan(p.lookY, -0.85)
        a.releaseLook()
        let q = run(a, seconds: 1.5, from: 1.75)
        XCTAssertEqual(q.lookX, 0, accuracy: 0.2, "back near the middle (it may start a glance of its own)")
        a.look(x: 9, y: -9)
        let r = run(a, seconds: 1.5, from: 3.3)
        XCTAssertLessThanOrEqual(r.lookX, 1.05, "a point beyond the edge is held to the edge")
    }

    func testReduceMotionKeepsEyesStillButBlinksInsteadOfHopping() {
        let a = EyesAnimator(seed: 1, reduceMotion: true)
        _ = run(a, seconds: 20) { _, p in
            XCTAssertEqual(p, EyePose(), "no glances, no blinks on their own")
        }
        a.hop()
        var dipped = false
        _ = run(a, seconds: 0.6, from: 20.02) { _, p in
            XCTAssertEqual(p.lift, 0); XCTAssertEqual(p.squash, 1)
            if p.open < 0.3 { dipped = true }
        }
        XCTAssertTrue(dipped, "a hop is one soft blink")
        XCTAssertEqual(EyesAnimator(mood: .sleep, reduceMotion: true).pose(at: 0).open, 0.12, accuracy: 1e-9)
    }

    func testWakeUpStartsShutAndOpens() {
        let a = EyesAnimator(seed: 1, wakeUp: true)
        XCTAssertEqual(a.pose(at: 0).open, 0.06, accuracy: 1e-9)
        let p = run(a, seconds: 1.5, from: 1 / 60)
        XCTAssertGreaterThan(p.open, 0.9)
    }

    func testAJumpInTimeIsHandledCalmly() {
        let a = EyesAnimator(seed: 1)
        _ = run(a, seconds: 5)
        let p = a.pose(at: 600)                                 // the screen was off for ten minutes
        XCTAssertLessThanOrEqual(abs(p.lookX), 1); XCTAssertGreaterThan(p.open, 0.05)
        _ = run(a, seconds: 10, from: 600.02) { _, p in XCTAssertLessThanOrEqual(abs(p.lookX), 1) }
    }
}

final class AtmosphereTests: XCTestCase {
    func testTheGlowIsContinuousAndWrapsAtMidnight() {
        var previous = Atmosphere.glow(minuteOfDay: 0)
        for m in stride(from: 1.0, through: 1440, by: 1) {
            let g = Atmosphere.glow(minuteOfDay: m)
            XCTAssertLessThan(abs(g.amber - previous.amber), 0.01, "no jump at minute \(m)")
            XCTAssertLessThan(abs(g.blue - previous.blue), 0.01)
            XCTAssertGreaterThanOrEqual(g.amber, 0); XCTAssertLessThanOrEqual(g.amber, 0.3)
            XCTAssertGreaterThanOrEqual(g.blue, 0); XCTAssertLessThanOrEqual(g.blue, 0.3)
            previous = g
        }
        XCTAssertEqual(Atmosphere.glow(minuteOfDay: 0), Atmosphere.glow(minuteOfDay: 1440))
        XCTAssertEqual(Atmosphere.glow(minuteOfDay: 1500), Atmosphere.glow(minuteOfDay: 60))
        XCTAssertEqual(Atmosphere.glow(minuteOfDay: -60), Atmosphere.glow(minuteOfDay: 1380))
    }

    func testEveningIsAmberAndTheSmallHoursAreBlue() {
        let evening = Atmosphere.glow(minuteOfDay: 19 * 60 + 30)
        let night = Atmosphere.glow(minuteOfDay: 2 * 60)
        let noon = Atmosphere.glow(minuteOfDay: 13 * 60)
        let dawn = Atmosphere.glow(minuteOfDay: 6 * 60 + 30)
        XCTAssertGreaterThan(evening.amber, night.amber * 2)
        XCTAssertGreaterThan(night.blue, noon.blue)
        XCTAssertGreaterThan(dawn.amber, noon.amber)
    }

    func testMinuteOfDayFollowsTheCalendar() {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "Europe/Chisinau")!
        let date = cal.date(from: DateComponents(year: 2026, month: 12, day: 12, hour: 21, minute: 14))!
        XCTAssertEqual(Atmosphere.minuteOfDay(date, calendar: cal), 21 * 60 + 14)
    }
}

final class CaseSpeckleTests: XCTestCase {
    func testSpecklesAreTheSameEveryTime() {
        let a = CaseSpeckle.points(), b = CaseSpeckle.points()
        XCTAssertEqual(a, b)
        XCTAssertEqual(a.count, 170)
        XCTAssertTrue(a.allSatisfy { (0...1).contains($0.x) && (0...1).contains($0.y) && (0...1).contains($0.k) })
        XCTAssertNotEqual(a, CaseSpeckle.points(seed: 8))
        XCTAssertGreaterThan(Set(a.map(\.x)).count, 160, "spread out, not repeated")
    }
}
