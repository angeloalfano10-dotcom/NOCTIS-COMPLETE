import Foundation

/// One drawing step. Everything an SVG path says is reduced to these four, so the app can turn them into a `Path` and the
/// tests can check them without any drawing framework.
public enum PathCommand: Equatable, Sendable {
    case move(x: Double, y: Double)
    case line(x: Double, y: Double)
    case cubic(c1x: Double, c1y: Double, c2x: Double, c2y: Double, x: Double, y: Double)
    case close
}

/// Reads the `d` attribute of an SVG path (the way Android's vector files and offhours.tech write icons).
/// Handles M L H V C S Q T A Z, absolute and relative, numbers separated by spaces, commas or signs, and arcs, which become
/// cubic curves. Quadratic curves are raised to cubic ones.
public enum SVGPath {
    public static func parse(_ d: String) -> [PathCommand] {
        var scanner = Scanner(Array(d.unicodeScalars))
        var out: [PathCommand] = []
        var cx = 0.0, cy = 0.0                       // current point
        var sx = 0.0, sy = 0.0                       // start of the sub-path
        var lastCubic: (x: Double, y: Double)?       // second control point of the previous C or S
        var lastQuad: (x: Double, y: Double)?        // control point of the previous Q or T
        var command: Character = " "

        while true {
            scanner.skipSeparators()
            if scanner.atEnd { break }
            if let c = scanner.command() {
                command = c
                if c == "Z" || c == "z" {
                    out.append(.close)
                    cx = sx; cy = sy
                    lastCubic = nil; lastQuad = nil
                    continue
                }
            } else if command == " " || command == "Z" || command == "z" {
                break                                 // numbers with no command in front of them
            }
            let relative = command.isLowercase
            let ox = relative ? cx : 0, oy = relative ? cy : 0
            switch command {
            case "M", "m":
                guard let x = scanner.number(), let y = scanner.number() else { return out }
                cx = x + ox; cy = y + oy; sx = cx; sy = cy
                out.append(.move(x: cx, y: cy))
                command = relative ? "l" : "L"        // more pairs after a move are lines
                lastCubic = nil; lastQuad = nil
            case "L", "l":
                guard let x = scanner.number(), let y = scanner.number() else { return out }
                cx = x + ox; cy = y + oy
                out.append(.line(x: cx, y: cy))
                lastCubic = nil; lastQuad = nil
            case "H", "h":
                guard let x = scanner.number() else { return out }
                cx = x + ox
                out.append(.line(x: cx, y: cy))
                lastCubic = nil; lastQuad = nil
            case "V", "v":
                guard let y = scanner.number() else { return out }
                cy = y + oy
                out.append(.line(x: cx, y: cy))
                lastCubic = nil; lastQuad = nil
            case "C", "c":
                guard let x1 = scanner.number(), let y1 = scanner.number(), let x2 = scanner.number(), let y2 = scanner.number(),
                      let x = scanner.number(), let y = scanner.number() else { return out }
                out.append(.cubic(c1x: x1 + ox, c1y: y1 + oy, c2x: x2 + ox, c2y: y2 + oy, x: x + ox, y: y + oy))
                lastCubic = (x2 + ox, y2 + oy); lastQuad = nil
                cx = x + ox; cy = y + oy
            case "S", "s":
                guard let x2 = scanner.number(), let y2 = scanner.number(), let x = scanner.number(), let y = scanner.number() else { return out }
                let c1x = lastCubic.map { 2 * cx - $0.x } ?? cx
                let c1y = lastCubic.map { 2 * cy - $0.y } ?? cy
                out.append(.cubic(c1x: c1x, c1y: c1y, c2x: x2 + ox, c2y: y2 + oy, x: x + ox, y: y + oy))
                lastCubic = (x2 + ox, y2 + oy); lastQuad = nil
                cx = x + ox; cy = y + oy
            case "Q", "q":
                guard let x1 = scanner.number(), let y1 = scanner.number(), let x = scanner.number(), let y = scanner.number() else { return out }
                out.append(quad(from: (cx, cy), control: (x1 + ox, y1 + oy), to: (x + ox, y + oy)))
                lastQuad = (x1 + ox, y1 + oy); lastCubic = nil
                cx = x + ox; cy = y + oy
            case "T", "t":
                guard let x = scanner.number(), let y = scanner.number() else { return out }
                let qx = lastQuad.map { 2 * cx - $0.x } ?? cx
                let qy = lastQuad.map { 2 * cy - $0.y } ?? cy
                out.append(quad(from: (cx, cy), control: (qx, qy), to: (x + ox, y + oy)))
                lastQuad = (qx, qy); lastCubic = nil
                cx = x + ox; cy = y + oy
            case "A", "a":
                guard let rx = scanner.number(), let ry = scanner.number(), let rot = scanner.number(),
                      let large = scanner.flag(), let sweep = scanner.flag(),
                      let x = scanner.number(), let y = scanner.number() else { return out }
                out.append(contentsOf: arc(from: (cx, cy), rx: rx, ry: ry, rotation: rot, large: large, sweep: sweep, to: (x + ox, y + oy)))
                cx = x + ox; cy = y + oy
                lastCubic = nil; lastQuad = nil
            default:
                return out                            // something this reader doesn't know: stop rather than guess
            }
        }
        return out
    }

    // MARK: Curves

    private static func quad(from p0: (Double, Double), control c: (Double, Double), to p: (Double, Double)) -> PathCommand {
        .cubic(c1x: p0.0 + 2.0 / 3.0 * (c.0 - p0.0), c1y: p0.1 + 2.0 / 3.0 * (c.1 - p0.1),
               c2x: p.0 + 2.0 / 3.0 * (c.0 - p.0), c2y: p.1 + 2.0 / 3.0 * (c.1 - p.1), x: p.0, y: p.1)
    }

    /// An SVG elliptical arc as cubic curves (the endpoint-to-centre conversion of the SVG implementation notes,
    /// then at most a quarter turn per curve).
    static func arc(from p0: (Double, Double), rx rxIn: Double, ry ryIn: Double, rotation: Double, large: Bool, sweep: Bool,
                    to p1: (Double, Double)) -> [PathCommand] {
        if p0.0 == p1.0 && p0.1 == p1.1 { return [] }
        var rx = abs(rxIn), ry = abs(ryIn)
        if rx == 0 || ry == 0 { return [.line(x: p1.0, y: p1.1)] }

        let phi = rotation * .pi / 180
        let cosPhi = cos(phi), sinPhi = sin(phi)
        let dx = (p0.0 - p1.0) / 2, dy = (p0.1 - p1.1) / 2
        let x1p = cosPhi * dx + sinPhi * dy
        let y1p = -sinPhi * dx + cosPhi * dy

        let lambda = (x1p * x1p) / (rx * rx) + (y1p * y1p) / (ry * ry)
        if lambda > 1 { let s = lambda.squareRoot(); rx *= s; ry *= s }

        let num = rx * rx * ry * ry - rx * rx * y1p * y1p - ry * ry * x1p * x1p
        let den = rx * rx * y1p * y1p + ry * ry * x1p * x1p
        var coef = den == 0 ? 0 : (max(0, num) / den).squareRoot()
        if large == sweep { coef = -coef }
        let cxp = coef * (rx * y1p / ry)
        let cyp = coef * -(ry * x1p / rx)
        let cx = cosPhi * cxp - sinPhi * cyp + (p0.0 + p1.0) / 2
        let cy = sinPhi * cxp + cosPhi * cyp + (p0.1 + p1.1) / 2

        func angle(_ ux: Double, _ uy: Double, _ vx: Double, _ vy: Double) -> Double {
            let dot = ux * vx + uy * vy
            let len = (ux * ux + uy * uy).squareRoot() * (vx * vx + vy * vy).squareRoot()
            var a = acos(max(-1, min(1, dot / len)))
            if ux * vy - uy * vx < 0 { a = -a }
            return a
        }
        let theta1 = angle(1, 0, (x1p - cxp) / rx, (y1p - cyp) / ry)
        var delta = angle((x1p - cxp) / rx, (y1p - cyp) / ry, (-x1p - cxp) / rx, (-y1p - cyp) / ry)
        if !sweep && delta > 0 { delta -= 2 * .pi }
        if sweep && delta < 0 { delta += 2 * .pi }

        let segments = max(1, Int((abs(delta) / (.pi / 2) - 1e-9).rounded(.up)))
        let step = delta / Double(segments)
        let alpha = 4.0 / 3.0 * tan(step / 4)

        func point(_ x: Double, _ y: Double) -> (Double, Double) {
            let px = rx * x, py = ry * y
            return (cosPhi * px - sinPhi * py + cx, sinPhi * px + cosPhi * py + cy)
        }
        var out: [PathCommand] = []
        var t = theta1
        for i in 0..<segments {
            let t2 = t + step
            let c1 = point(cos(t) - alpha * sin(t), sin(t) + alpha * cos(t))
            let c2 = point(cos(t2) + alpha * sin(t2), sin(t2) - alpha * cos(t2))
            // the last curve ends exactly where the arc was told to end
            let end = i == segments - 1 ? p1 : point(cos(t2), sin(t2))
            out.append(.cubic(c1x: c1.0, c1y: c1.1, c2x: c2.0, c2y: c2.1, x: end.0, y: end.1))
            t = t2
        }
        return out
    }

    // MARK: Reading the text

    private struct Scanner {
        let s: [Unicode.Scalar]
        var i = 0
        init(_ s: [Unicode.Scalar]) { self.s = s }
        var atEnd: Bool { i >= s.count }

        mutating func skipSeparators() {
            while i < s.count, s[i] == " " || s[i] == "," || s[i] == "\n" || s[i] == "\t" || s[i] == "\r" { i += 1 }
        }

        mutating func command() -> Character? {
            guard i < s.count else { return nil }
            let c = Character(s[i])
            if "MmLlHhVvCcSsQqTtAaZz".contains(c) { i += 1; return c }
            return nil
        }

        /// An arc flag is a single 0 or 1, and may be written with nothing after it ("0 011.5 2").
        mutating func flag() -> Bool? {
            skipSeparators()
            guard i < s.count, s[i] == "0" || s[i] == "1" else { return nil }
            defer { i += 1 }
            return s[i] == "1"
        }

        mutating func number() -> Double? {
            skipSeparators()
            let start = i
            if i < s.count, s[i] == "+" || s[i] == "-" { i += 1 }
            var digits = 0
            while i < s.count, s[i].value >= 48, s[i].value <= 57 { i += 1; digits += 1 }
            if i < s.count, s[i] == "." {
                i += 1
                while i < s.count, s[i].value >= 48, s[i].value <= 57 { i += 1; digits += 1 }
            }
            guard digits > 0 else { i = start; return nil }
            if i < s.count, s[i] == "e" || s[i] == "E" {
                var j = i + 1
                if j < s.count, s[j] == "+" || s[j] == "-" { j += 1 }
                if j < s.count, s[j].value >= 48, s[j].value <= 57 {
                    while j < s.count, s[j].value >= 48, s[j].value <= 57 { j += 1 }
                    i = j
                }
            }
            return Double(String(String.UnicodeScalarView(s[start..<i])))
        }
    }
}
