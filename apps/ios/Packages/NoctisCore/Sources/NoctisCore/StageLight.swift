import Foundation

/// How NOCTIS is lit and what its sill looks like, in the approved mockup's own numbers (the three.js render page that drew
/// it: light strengths are that page's, where 1 is a light of strength one). Each weather and time of day has the preset
/// the mockup was drawn with; the page blends between them as the sun moves, so the light never jumps.
public struct StageLight: Equatable, Sendable {
    public var key: SkyColor
    public var keyIntensity: Double
    public var fill: SkyColor
    public var fillIntensity: Double
    public var rim: SkyColor
    public var rimIntensity: Double
    /// The soft light of the room round NOCTIS (reflections and the shadow side).
    public var environment: Double
    /// The stone: its top, its front face, and the thin worn edge between them.
    public var sillTop: SkyColor
    public var sillFront: SkyColor
    public var sillLip: SkyColor
    public var sillRoughness: Double
    /// How wide the light is, in degrees: a small sun casts a sharp shadow, an overcast sky a soft one.
    public var spread: Double
    /// The soft light the eyes throw on the glass at night, 0 to 1.
    public var glow: Double
    /// How far the light comes from in front of NOCTIS (positive) or behind it (negative), as a share of the direction.
    public var frontness: Double

    public init(key: UInt32, _ keyIntensity: Double, fill: UInt32, _ fillIntensity: Double, rim: UInt32, _ rimIntensity: Double,
                environment: Double, sill: (top: UInt32, front: UInt32, lip: UInt32), roughness: Double, spread: Double,
                glow: Double = 0, frontness: Double) {
        self.key = SkyColor(key); self.keyIntensity = keyIntensity
        self.fill = SkyColor(fill); self.fillIntensity = fillIntensity
        self.rim = SkyColor(rim); self.rimIntensity = rimIntensity
        self.environment = environment
        sillTop = SkyColor(sill.top); sillFront = SkyColor(sill.front); sillLip = SkyColor(sill.lip)
        sillRoughness = roughness
        self.spread = spread
        self.glow = glow
        self.frontness = frontness
    }

    public func mixed(with o: StageLight, _ t: Double) -> StageLight {
        let t = min(max(t, 0), 1)
        func m(_ a: Double, _ b: Double) -> Double { a + (b - a) * t }
        var out = self
        out.key = key.mixed(with: o.key, t); out.keyIntensity = m(keyIntensity, o.keyIntensity)
        out.fill = fill.mixed(with: o.fill, t); out.fillIntensity = m(fillIntensity, o.fillIntensity)
        out.rim = rim.mixed(with: o.rim, t); out.rimIntensity = m(rimIntensity, o.rimIntensity)
        out.environment = m(environment, o.environment)
        out.sillTop = sillTop.mixed(with: o.sillTop, t)
        out.sillFront = sillFront.mixed(with: o.sillFront, t)
        out.sillLip = sillLip.mixed(with: o.sillLip, t)
        out.sillRoughness = m(sillRoughness, o.sillRoughness)
        out.spread = m(spread, o.spread)
        out.glow = m(glow, o.glow)
        out.frontness = m(frontness, o.frontness)
        return out
    }

    // MARK: The mockup's presets (app-sora-weather, 17 Dec 2026)
    // The sill's top and front are the colours measured off the mockup's own pictures (the stone in the light, and the
    // stone below its front edge): the app draws the sill unlit in them.

    static let sunrise = StageLight(key: 0xFFB98A, 6.9, fill: 0xFFD9BD, 0.36, rim: 0xFFCFA0, 1.0, environment: 0.18,
                                    sill: (0xDEBC9E, 0xBE8E72, 0xFFF0E0), roughness: 0.8, spread: 2.5, frontness: 0.18)
    static let golden = StageLight(key: 0xFFC070, 7.1, fill: 0xFFD9A0, 0.36, rim: 0xFFA060, 1.2, environment: 0.18,
                                   sill: (0xE3BC7E, 0xC5985B, 0xFFF0C8), roughness: 0.8, spread: 2.5, frontness: 0.18)
    static let clearDay = StageLight(key: 0xFFF4E4, 6.2, fill: 0xC6DCFF, 0.36, rim: 0xFFFFFF, 1.2, environment: 0.18,
                                     sill: (0xE7E7E6, 0xBDC3CB, 0xFFFFFF), roughness: 0.8, spread: 2.2, frontness: 0.37)
    static let partlyCloudy = StageLight(key: 0xFFF0DC, 5.8, fill: 0xC6DCFF, 0.36, rim: 0xFFFFFF, 1.2, environment: 0.18,
                                         sill: (0xE1E1E0, 0xACB3BC, 0xFFFFFF), roughness: 0.8, spread: 3, frontness: 0.21)
    static let fog = StageLight(key: 0xFFF0E0, 2.4, fill: 0xECEEF2, 0.4, rim: 0xFFFFFF, 1.0, environment: 0.55,
                                sill: (0xE9E7E4, 0xCFCDC9, 0xFFFFFF), roughness: 0.9, spread: 14, frontness: -0.3)
    static let snow = StageLight(key: 0xEEF4FF, 2.6, fill: 0xD4E4FF, 0.4, rim: 0xFFFFFF, 1.2, environment: 0.6,
                                 sill: (0xEBECED, 0xCCD0D7, 0xFFFFFF), roughness: 0.85, spread: 12, frontness: -0.25)
    static let overcast = StageLight(key: 0xE6EDF6, 2.0, fill: 0xCCD8EA, 0.35, rim: 0xDFE8F4, 1.2, environment: 0.5,
                                     sill: (0xD2D7DC, 0x959DAA, 0xE8EEF6), roughness: 0.9, spread: 14, frontness: -0.28)
    static let rain = StageLight(key: 0xC4D6F0, 2.0, fill: 0x8FA8D0, 0.25, rim: 0x9FC0FF, 2.2, environment: 0.3,
                                 sill: (0x6C81A6, 0x24304A, 0xA8C0E8), roughness: 0.35, spread: 10, frontness: -0.29)
    static let night = StageLight(key: 0xCDD8FF, 5.0, fill: 0x8A96D0, 0.3, rim: 0xA8B8FF, 2.2, environment: 0.16,
                                  sill: (0x6D7DC7, 0x111C50, 0xB8C8FF), roughness: 0.55, spread: 3.5, glow: 0.5, frontness: 0.19)
    static let storm = StageLight(key: 0xDDE4FF, 5.0, fill: 0x7080C0, 0.25, rim: 0xEAF2FF, 3.2, environment: 0.14,
                                  sill: (0x6E7AC4, 0x0F153F, 0xC8D4FF), roughness: 0.4, spread: 5, glow: 0.6, frontness: 0.22)

    /// The preset for a weather by day, at a sun this high (degrees) and this far into the evening (0 to 1).
    static func day(_ c: SkyCondition, elevation: Double, evening: Double) -> StageLight {
        switch c {
        case .clear, .partlyCloudy:
            // Warm and low at sunrise and in the golden hour, white from the mid morning on.
            let warm = sunrise.mixed(with: golden, evening)
            let high = c == .clear ? clearDay : partlyCloudy
            return warm.mixed(with: high, Sky.smooth((elevation - 4) / 16))
        case .fog: return fog
        case .snow: return snow
        case .cloudy: return overcast
        case .rain: return rain
        case .storm: return storm
        }
    }

    /// The preset for a weather at night: the mockup's clear night, with the moon's light dimmed by cloud.
    static func night(_ c: SkyCondition) -> StageLight {
        switch c {
        case .clear: return night
        case .partlyCloudy:
            var l = night; l.keyIntensity = 4.0; l.spread = 6; return l
        case .cloudy, .fog, .snow:
            var l = night.mixed(with: day(c, elevation: 30, evening: 0), 0.22)
            l.keyIntensity = 2.2; l.spread = 13; l.frontness = -0.25; l.environment = 0.24
            return l
        case .rain:
            var l = rain
            l.keyIntensity = 1.7; l.environment = 0.2; l.glow = 0.45
            l.sillTop = rain.sillTop.scaled(0.62); l.sillFront = rain.sillFront.scaled(0.55); l.sillLip = rain.sillLip.scaled(0.8)
            return l
        case .storm: return storm
        }
    }

    /// The light for any moment: night and day presets crossfaded through the twilight.
    public static func at(elevation: Double, evening: Double, condition c: SkyCondition) -> StageLight {
        let dayness = Sky.smooth((elevation + 6) / 12)
        return night(c).mixed(with: day(c, elevation: elevation, evening: evening), dayness)
    }
}

/// The cards, pills and tab bar over the sky, as the mockup drew them: frosted white with dark words on a bright sky,
/// smoky navy with light words on a grey or dark one.
public struct StageTone: Equatable, Sendable {
    /// 0 for the dark glass, 1 for the light glass; in between while the sky changes.
    public var light: Double
    /// The words on the glass.
    public var ink: SkyColor
    /// How strong the quieter words are (the second half of a headline, a row's label), and the hairlines.
    public var softAlpha: Double
    public var lineAlpha: Double
    /// The card's button and its words.
    public var button: SkyColor
    public var buttonInk: SkyColor
    /// The line over the big numbers.
    public var caption: SkyColor
    public var captionAlpha: Double

    public init(light: Double, ink: SkyColor, softAlpha: Double, lineAlpha: Double, button: SkyColor, buttonInk: SkyColor,
                caption: SkyColor, captionAlpha: Double) {
        self.light = light
        self.ink = ink
        self.softAlpha = softAlpha
        self.lineAlpha = lineAlpha
        self.button = button
        self.buttonInk = buttonInk
        self.caption = caption
        self.captionAlpha = captionAlpha
    }

    public func mixed(with o: StageTone, _ t: Double) -> StageTone {
        let t = min(max(t, 0), 1)
        func m(_ a: Double, _ b: Double) -> Double { a + (b - a) * t }
        return StageTone(light: m(light, o.light), ink: ink.mixed(with: o.ink, t), softAlpha: m(softAlpha, o.softAlpha),
                         lineAlpha: m(lineAlpha, o.lineAlpha), button: button.mixed(with: o.button, t),
                         buttonInk: buttonInk.mixed(with: o.buttonInk, t), caption: caption.mixed(with: o.caption, t),
                         captionAlpha: m(captionAlpha, o.captionAlpha))
    }

    /// The mockup's colours, scene by scene: dark words on white glass under a bright sky (warm at sunrise and in the golden
    /// hour, navy by day), pale words on dark glass under rain, grey cloud, storm and night.
    public static func at(elevation: Double, evening: Double, condition c: SkyCondition) -> StageTone {
        let bright: Double
        switch c {
        case .clear, .partlyCloudy, .fog, .snow: bright = 1
        case .cloudy, .rain, .storm: bright = 0
        }
        // Light or dark, never the grey in between: the glass turns once, as the sun clears the horizon (the mockup's sunrise
        // is already white glass), and the page animates the change.
        let light = bright * (elevation >= -1.5 ? 1 : 0)
        let dayness = Sky.smooth((elevation + 6) / 12)
        let high = Sky.smooth((elevation - 4) / 16)
        // Dark words for the light glass.
        let warm = SkyColor(0x3A1B28).mixed(with: SkyColor(0x3A2008), evening)
        var dark = warm.mixed(with: SkyColor(0x10223D), high)
        var darkLine = 0.14 + (0.12 - 0.14) * high
        if c == .fog { dark = SkyColor(0x23272B); darkLine = 0.13 }
        if c == .snow { dark = SkyColor(0x1B2638); darkLine = 0.13 }
        // Light words for the dark glass.
        let pale: SkyColor, paleSoft: Double, paleLine: Double, paleButtonInk: SkyColor
        switch c {
        case .rain: pale = SkyColor(0xF2F6FD); paleSoft = 0.72; paleLine = 0.2; paleButtonInk = SkyColor(0x10182A)
        case .cloudy: pale = SkyColor(0xF4F6F9); paleSoft = 0.72; paleLine = 0.2; paleButtonInk = SkyColor(0x14181E)
        case .storm: pale = SkyColor(0xEEF2FF); paleSoft = 0.66; paleLine = 0.18; paleButtonInk = SkyColor(0x10122A)
        default: pale = SkyColor(0xF6EFE6); paleSoft = 0.60; paleLine = 0.16; paleButtonInk = SkyColor(0x140E0B)
        }
        let ink = pale.mixed(with: dark, light)
        // The line over the numbers: white by day, the night's cream after dark, dark grey on a bright fog.
        var caption = pale.mixed(with: SkyColor(0xFFFFFF), max(dayness, light))
        if c == .fog { caption = caption.mixed(with: SkyColor(0x282C30), light) }
        let alpha: Double
        switch c {
        case .rain: alpha = 0.85 - 0.15 * (1 - dayness)
        case .cloudy: alpha = 0.88 - 0.18 * (1 - dayness)
        case .storm: alpha = 0.78 - 0.08 * (1 - dayness)
        case .fog: alpha = light > 0.5 ? 0.78 : 0.7 + 0.25 * light
        default: alpha = 0.70 + 0.25 * max(light, dayness * 0.6)
        }
        return StageTone(light: light, ink: ink, softAlpha: paleSoft + (0.62 - paleSoft) * light,
                         lineAlpha: paleLine + (darkLine - paleLine) * light,
                         button: pale.mixed(with: SkyColor(0x140E0B), light),
                         buttonInk: paleButtonInk.mixed(with: SkyColor(0xF6EFE6), light),
                         caption: caption, captionAlpha: alpha)
    }
}
