import Foundation

/// Shared visual identity tokens mapped across iOS (`Ink`, `TypeSpec`, `Metric`, `Pace`, `EyesLayout`),
/// the website (`offhours-website/public/css/site.css`), and the 480×480 RGB565 bedside panel.
public enum VisualIdentity {
    // MARK: - RGB565 panel conversion & limits

    public struct RGB24: Equatable, Sendable {
        public let hex: UInt32
        public var r: UInt8 { UInt8((hex >> 16) & 0xFF) }
        public var g: UInt8 { UInt8((hex >> 8) & 0xFF) }
        public var b: UInt8 { UInt8(hex & 0xFF) }

        public init(hex: UInt32) { self.hex = hex & 0xFFFFFF }

        /// Standard 16-bit RGB565 packing (5 red, 6 green, 5 blue bits).
        public var rgb565: UInt16 {
            let r5 = UInt16((Int(r) * 31 + 127) / 255)
            let g6 = UInt16((Int(g) * 63 + 127) / 255)
            let b5 = UInt16((Int(b) * 31 + 127) / 255)
            return (r5 << 11) | (g6 << 5) | b5
        }

        public var rgb565Literal: String { String(format: "0x%04X", rgb565) }
        public var hexString: String { String(format: "#%06X", hex) }

        /// Rounded 24-bit colour actually shown on an RGB565 panel.
        public var quantizedToRGB565: RGB24 {
            let c = rgb565
            let r5 = Int((c >> 11) & 0x1F)
            let g6 = Int((c >> 5) & 0x3F)
            let b5 = Int(c & 0x1F)
            let rr = UInt32((r5 * 255 + 15) / 31)
            let gg = UInt32((g6 * 255 + 31) / 63)
            let bb = UInt32((b5 * 255 + 15) / 31)
            return RGB24(hex: (rr << 16) | (gg << 8) | bb)
        }

        /// Relative WCAG luminance in [0, 1].
        public var luminance: Double {
            func ch(_ v: UInt8) -> Double {
                let s = Double(v) / 255.0
                return s <= 0.03928 ? s / 12.92 : pow((s + 0.055) / 1.055, 2.4)
            }
            return 0.2126 * ch(r) + 0.7152 * ch(g) + 0.0722 * ch(b)
        }

        public func contrast(against other: RGB24) -> Double {
            let a = luminance, b = other.luminance
            return (max(a, b) + 0.05) / (min(a, b) + 0.05)
        }
    }

    public struct ColorReference: Equatable, Sendable {
        public let name: String
        public let iosRole: String
        public let webToken: String
        public let lightHex: UInt32?
        public let darkHex: UInt32
        public let lightContrastHex: UInt32?
        public let darkContrastHex: UInt32?
        public let rgb565Note: String

        public var darkRGB565: UInt16 { RGB24(hex: darkHex).rgb565 }
    }

    /// Documented RGB565 limitations on the 480×480 bedside TFT panel.
    public static let rgb565Limitations: [String] = [
        "16-bit RGB565 has 5-bit red/blue (32 steps) and 6-bit green (64 steps), so near-blacks like #0B0A0C can round unevenly toward green unless snapped to neutral #080808 (0x0841) or pure black #000000 (0x0000).",
        "Smooth sky and sunrise gradients band across dark regions in RGB565; space stops by at least one 5-bit step per 10 px or apply ordered dithering.",
        "Semi-transparent overlays (such as 10% hairline borders or 72% dimmed labels) must be pre-composited against the night background into opaque RGB565 values.",
    ]

    public enum Colors {
        public static let nightCanvas: UInt32 = 0x0B0A0C
        public static let nightSkyTop: UInt32 = 0x070812
        public static let nightSkyBottom: UInt32 = 0x141018
        public static let moonlight: UInt32 = 0xF5F2EC
        public static let lampAmber: UInt32 = 0xFFB36B
        public static let lightAccent: UInt32 = 0xB34A00
        public static let lightAccentContrast: UInt32 = 0x8F3A00
        public static let darkAccentContrast: UInt32 = 0xFFC58F
        public static let blueHour: UInt32 = 0x6F8CFF
        public static let blueHourMid: UInt32 = 0x9FB1FF
        public static let dawnPeach: UInt32 = 0xFFD2A2
        public static let sunriseEdge: UInt32 = 0xFF9D48
        public static let redLight: UInt32 = 0xC4261D
        public static let redDark: UInt32 = 0xFF7A6E

        /// Night palette for 3 AM bedside comfort (#17 handoff): warm amber numerals on true black / near-black.
        public static let night3AMBackground: UInt32 = 0x000000
        public static let night3AMNumeral: UInt32 = 0xFFB36B
        public static let night3AMNumeralDim: UInt32 = 0x9E6B3B
        public static let night3AMSecondary: UInt32 = 0xB5B3B5

        /// Sunrise gradient shared across Tonight's dawn window and the website's `.sun` / `.al-bars` gradient.
        public static let sunriseGradientStops: [UInt32] = [0x6F8CFF, 0x9FB1FF, 0xFFD2A2, 0xFFB36B, 0xFF9D48]

        /// Dawn sky gradient shared by MorningView and sunrise banners.
        public static let dawnSkyStops: [UInt32] = [0x10122A, 0x3B2A4A, 0xC8794A, 0xFFC27A]

        public static let references: [ColorReference] = [
            ColorReference(name: "Night canvas", iosRole: "Ink.night", webToken: "--bg (#0b0a0c)",
                           lightHex: nil, darkHex: nightCanvas, lightContrastHex: nil, darkContrastHex: nil,
                           rgb565Note: "Quantizes to 0x0841 (#080808); use 0x0000 at 3 AM."),
            ColorReference(name: "Moonlight ink", iosRole: "Ink.moonlight / InkRole.night", webToken: "--fg (#f5f2ec)",
                           lightHex: nil, darkHex: moonlight, lightContrastHex: nil, darkContrastHex: nil,
                           rgb565Note: "Quantizes to 0xF79E (#F7F3EF)."),
            ColorReference(name: "Lamp amber", iosRole: "Ink.accent / Ink.lamp", webToken: "--amber (#ffb36b)",
                           lightHex: lightAccent, darkHex: lampAmber, lightContrastHex: lightAccentContrast,
                           darkContrastHex: darkAccentContrast,
                           rgb565Note: "Quantizes to 0xFD8D (#FFB26B); 0xB34A00 keeps >=4.5:1 on light cards."),
            ColorReference(name: "Blue hour", iosRole: "Ink.sky", webToken: "--sun-g stop 0 (#6f8cff)",
                           lightHex: nil, darkHex: blueHour, lightContrastHex: nil, darkContrastHex: nil,
                           rgb565Note: "Quantizes to 0x6C7F (#6B8EFF); dither transitions into #9FB1FF."),
            ColorReference(name: "Dawn peach", iosRole: "DawnWindow stop 2", webToken: "--dawn (#ffd2a2)",
                           lightHex: nil, darkHex: dawnPeach, lightContrastHex: nil, darkContrastHex: nil,
                           rgb565Note: "Quantizes to 0xFE94 (#FFD2A4)."),
            ColorReference(name: "Night secondary (72%)", iosRole: "InkRole.nightSecondary", webToken: "--muted",
                           lightHex: nil, darkHex: night3AMSecondary, lightContrastHex: nil, darkContrastHex: nil,
                           rgb565Note: "Pre-composited white @ 72% over #0B0A0C -> 0xB596 (#B5B3B5)."),
        ]
    }

    // MARK: - Eye geometry & 480×480 comparison

    public struct EyeGeometrySpec: Equatable, Sendable {
        public let containerWidth: Double
        public let containerHeight: Double
        public let eyeWidth: Double
        public let eyeHeight: Double
        public let gap: Double
        public let topRadiusX: Double
        public let topRadiusY: Double
        public let bottomRadius: Double
        public let centerY: Double

        public var totalSpanWidth: Double { eyeWidth * 2 + gap }
        public var heightToWidthRatio: Double { eyeHeight / eyeWidth }
        public var gapToWidthRatio: Double { gap / eyeWidth }
    }

    public enum Eyes {
        public static let widthFraction = 0.27
        public static let maxHeightFraction = 0.75
        public static let heightToWidth = 1.16
        public static let gapToWidth = 0.95
        public static let bottomRadiusToWidth = 0.14

        /// Web `.eyes` CSS proportions (`site.css`: width 0.81s, height 1.0s, gap 0.53s).
        public static let webHeightToWidth = 1.0 / 0.81
        public static let webGapToWidth = 0.53 / 0.81

        /// Full-panel 480×480 reference for firmware (#5) using `EyesLayout.domes(for:width:height:)`.
        public static func panel480Reference() -> EyeGeometrySpec {
            let domes = EyesLayout.domes(for: EyePose(), width: 480, height: 480)
            let left = domes[0], right = domes[1]
            return EyeGeometrySpec(
                containerWidth: 480,
                containerHeight: 480,
                eyeWidth: left.width,
                eyeHeight: left.height,
                gap: right.x - (left.x + left.width),
                topRadiusX: left.topRadiusX,
                topRadiusY: left.topRadiusY,
                bottomRadius: left.bottomRadius,
                centerY: left.y + left.height / 2
            )
        }

        /// Equivalent web `.eyes` proportions scaled to the same 480×480 eye width for comparison.
        public static func webScaledTo480Comparison() -> EyeGeometrySpec {
            let ios = panel480Reference()
            let ew = ios.eyeWidth
            let eh = ew * webHeightToWidth
            let gap = ew * webGapToWidth
            return EyeGeometrySpec(
                containerWidth: 480,
                containerHeight: 480,
                eyeWidth: ew,
                eyeHeight: eh,
                gap: gap,
                topRadiusX: ew / 2,
                topRadiusY: eh / 2,
                bottomRadius: ew / 2,
                centerY: 240
            )
        }
    }

    // MARK: - Typography, spacing, and motion

    public struct TypeRoleSpec: Equatable, Sendable {
        public let name: String
        public let iosStyle: String
        public let defaultPt: Double
        public let weight: String
        public let rounded: Bool
        public let webEquivalent: String
    }

    public static let typeHierarchy: [TypeRoleSpec] = [
        TypeRoleSpec(name: "display", iosStyle: ".largeTitle", defaultPt: 34, weight: "bold", rounded: true, webEquivalent: ".display (Manrope 700)"),
        TypeRoleSpec(name: "hero", iosStyle: ".title", defaultPt: 28, weight: "bold", rounded: true, webEquivalent: ".headline (Manrope 700)"),
        TypeRoleSpec(name: "title", iosStyle: ".title2", defaultPt: 22, weight: "bold", rounded: false, webEquivalent: ".h2 (Manrope 700)"),
        TypeRoleSpec(name: "section", iosStyle: ".title3", defaultPt: 20, weight: "semibold", rounded: false, webEquivalent: ".h3 (Manrope 600)"),
        TypeRoleSpec(name: "headline", iosStyle: ".headline", defaultPt: 17, weight: "semibold", rounded: false, webEquivalent: "17px semibold"),
        TypeRoleSpec(name: "body", iosStyle: ".body", defaultPt: 17, weight: "regular", rounded: false, webEquivalent: ".body (17px regular)"),
        TypeRoleSpec(name: "small", iosStyle: ".subheadline", defaultPt: 15, weight: "regular", rounded: false, webEquivalent: "14–15px muted"),
        TypeRoleSpec(name: "footnote", iosStyle: ".footnote", defaultPt: 13, weight: "regular", rounded: false, webEquivalent: ".fine (12px)"),
        TypeRoleSpec(name: "button", iosStyle: ".body", defaultPt: 17, weight: "semibold", rounded: false, webEquivalent: ".btn (17px 600)"),
    ]

    public enum Spacing {
        public static let pageMargin = 20.0
        public static let cardRadius = 22.0
        public static let cardPadding = 18.0
        public static let rowPadding = 16.0
        public static let rowInset = 60.0
        public static let fieldRadius = 14.0
        public static let controlHeight = 52.0
        public static let minTapTarget = 44.0
    }

    public enum Motion {
        public static let instantSeconds = 0.12
        public static let stateSeconds = 0.20
        public static let pageSeconds = 0.32
        public static let sunriseSeconds = 2.40
        public static let holdSeconds = 1.00
    }
}
