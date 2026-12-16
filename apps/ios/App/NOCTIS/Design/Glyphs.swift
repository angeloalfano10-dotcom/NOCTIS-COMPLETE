import SwiftUI
import UIKit
import NoctisCore

extension Path {
    /// A SwiftUI path from the commands `SVGPath` reads.
    init(commands: [PathCommand]) {
        self.init()
        for c in commands {
            switch c {
            case .move(let x, let y): move(to: CGPoint(x: x, y: y))
            case .line(let x, let y): addLine(to: CGPoint(x: x, y: y))
            case .cubic(let c1x, let c1y, let c2x, let c2y, let x, let y):
                addCurve(to: CGPoint(x: x, y: y), control1: CGPoint(x: c1x, y: c1y), control2: CGPoint(x: c2x, y: c2y))
            case .close: closeSubpath()
            }
        }
    }

    /// One eye: a round top and a tighter rounded base (see `Dome`).
    init(dome d: Dome) {
        self.init()
        let k = 0.5522847498
        let x0 = d.x, y0 = d.y, x1 = d.x + d.width, y1 = d.y + d.height
        let rx = d.topRadiusX, ry = d.topRadiusY, rb = d.bottomRadius
        move(to: CGPoint(x: x0, y: y0 + ry))
        addCurve(to: CGPoint(x: x0 + rx, y: y0), control1: CGPoint(x: x0, y: y0 + ry - k * ry), control2: CGPoint(x: x0 + rx - k * rx, y: y0))
        addLine(to: CGPoint(x: x1 - rx, y: y0))
        addCurve(to: CGPoint(x: x1, y: y0 + ry), control1: CGPoint(x: x1 - rx + k * rx, y: y0), control2: CGPoint(x: x1, y: y0 + ry - k * ry))
        addLine(to: CGPoint(x: x1, y: y1 - rb))
        addCurve(to: CGPoint(x: x1 - rb, y: y1), control1: CGPoint(x: x1, y: y1 - rb + k * rb), control2: CGPoint(x: x1 - rb + k * rb, y: y1))
        addLine(to: CGPoint(x: x0 + rb, y: y1))
        addCurve(to: CGPoint(x: x0, y: y1 - rb), control1: CGPoint(x: x0 + rb - k * rb, y: y1), control2: CGPoint(x: x0, y: y1 - rb + k * rb))
        closeSubpath()
    }
}

/// The icons, read once from their path data.
enum GlyphCache {
    static let paths: [GlyphData.Name: Path] = {
        var out: [GlyphData.Name: Path] = [:]
        for name in GlyphData.Name.allCases {
            var p = Path()
            for d in GlyphData.paths(name) { p.addPath(Path(commands: SVGPath.parse(d))) }
            out[name] = p
        }
        return out
    }()

    static let crescent = Path(commands: SVGPath.parse(GlyphData.crescent))
    static let googleG: [(color: Color, path: Path)] = GlyphData.googleG.map { (Color(hex: $0.hex), Path(commands: SVGPath.parse($0.path))) }
}

/// A line icon, scaled to fit the frame it is given.
struct GlyphShape: Shape {
    let name: GlyphData.Name

    func path(in rect: CGRect) -> Path {
        let side = min(rect.width, rect.height)
        let scale = side / GlyphData.gridSize
        let move = CGAffineTransform(translationX: rect.minX + (rect.width - side) / 2, y: rect.minY + (rect.height - side) / 2)
        return (GlyphCache.paths[name] ?? Path()).applying(move.scaledBy(x: scale, y: scale))
    }
}

extension GlyphData.Name {
    /// The SF Symbol that stands for it. Only the device has none: it is NOCTIS's own shape, drawn with its path.
    var symbol: String? {
        switch self {
        case .back: return "chevron.left"
        case .chevron: return "chevron.right"
        case .close: return "xmark"
        case .plus: return "plus"
        case .check: return "checkmark"
        case .calendar: return "calendar"
        case .mail: return "envelope"
        case .voice: return "waveform"
        case .moon: return "moon.stars"
        case .device: return nil
        case .person: return "person"
        case .people: return "person.2"
        case .sun: return "sun.max"
        case .pin: return "mappin.and.ellipse"
        case .trash: return "trash"
        case .eye: return "eye"
        case .eyeOff: return "eye.slash"
        case .link: return "link"
        case .shield: return "checkmark.shield"
        case .info: return "info.circle"
        case .refresh: return "arrow.clockwise"
        case .signOut: return "rectangle.portrait.and.arrow.right"
        case .lock: return "lock"
        case .quote: return "quote.opening"
        case .send: return "paperplane"
        case .wifi: return "wifi"
        }
    }
}

/// An icon: an SF Symbol, so it sits with the system's own and follows the text size, or for the device NOCTIS's own shape.
/// It is hidden from VoiceOver: whatever it sits beside carries the words.
struct Glyph: View {
    let name: GlyphData.Name
    var size: CGFloat = 22
    var color: Color = Ink.primary
    @ScaledMetric(relativeTo: .body) private var scale: CGFloat = 1

    var body: some View {
        let side = size * min(scale, 1.5)
        Group {
            if let symbol = name.symbol {
                Image(systemName: symbol)
                    .font(.system(size: side * 0.86, weight: .medium))
                    .foregroundStyle(color)
            } else {
                GlyphShape(name: name)
                    .stroke(color, style: StrokeStyle(lineWidth: GlyphData.strokeWidth * side / GlyphData.gridSize * 1.1, lineCap: .round, lineJoin: .round))
            }
        }
        .frame(width: side, height: side)
        .accessibilityHidden(true)
    }
}

/// The offhours crescent.
struct CrescentShape: Shape {
    func path(in rect: CGRect) -> Path {
        let side = min(rect.width, rect.height)
        let scale = side / GlyphData.gridSize
        return GlyphCache.crescent.applying(CGAffineTransform(translationX: rect.minX, y: rect.minY).scaledBy(x: scale, y: scale))
    }
}

/// The Google "G", in Google's colours.
struct GoogleG: View {
    var size: CGFloat = 19

    private struct Part: Shape {
        let index: Int
        func path(in rect: CGRect) -> Path {
            let scale = min(rect.width, rect.height) / GlyphData.googleGridSize
            return GlyphCache.googleG[index].path.applying(CGAffineTransform(scaleX: scale, y: scale))
        }
    }

    var body: some View {
        ZStack {
            ForEach(0..<GlyphCache.googleG.count, id: \.self) { i in
                Part(index: i).fill(GlyphCache.googleG[i].color)
            }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

/// Icons as images for the tab bar, which wants a template image.
enum GlyphImage {
    static func template(_ name: GlyphData.Name, points: CGFloat = 25) -> UIImage {
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: points, height: points))
        let image = renderer.image { ctx in
            let cg = ctx.cgContext
            cg.scaleBy(x: points / GlyphData.gridSize, y: points / GlyphData.gridSize)
            cg.setStrokeColor(UIColor.black.cgColor)
            cg.setLineWidth(GlyphData.strokeWidth * 1.15)
            cg.setLineCap(.round)
            cg.setLineJoin(.round)
            cg.addPath((GlyphCache.paths[name] ?? Path()).cgPath)
            cg.strokePath()
        }
        return image.withRenderingMode(.alwaysTemplate)
    }
}
