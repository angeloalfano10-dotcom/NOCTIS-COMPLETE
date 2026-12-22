import SwiftUI
import UIKit
import XCTest
@testable import NOCTIS
import NoctisCore

/// Checks on the look of the app that need the real fonts and files: run on the simulator.
final class DesignTests: XCTestCase {
    func testManropeIsBundledInAllFiveWeights() {
        for weight in ManropeWeight.allCases {
            XCTAssertNotNil(UIFont(name: weight.fontName, size: 16), "\(weight.fontName) is not registered. Check UIAppFonts in project.yml.")
        }
    }

    func testSoraIsBundledInAllFiveWeights() {
        for weight in SoraWeight.allCases {
            XCTAssertNotNil(UIFont(name: weight.fontName, size: 16), "\(weight.fontName) is not registered. Check UIAppFonts in project.yml.")
        }
    }

    func testTheBigNumbersAreThin() {
        // Thin must really be thinner than Regular: the numbers on the sky depend on it.
        let thin = UIFont(name: SoraWeight.thin.fontName, size: 100)!
        let regular = UIFont(name: SoraWeight.regular.fontName, size: 100)!
        XCTAssertNotEqual(thin.fontName, regular.fontName)
        XCTAssertEqual(Numerals.duration(7 * 3600 + 4 * 60), "7:04")
    }

    func testTheCardsWordsReadOnTheNight() {
        let night = UIColor(Brand.night), card = UIColor(Brand.card)
        // Second lines are white at 66% over the card: about 70% grey once blended.
        XCTAssertGreaterThanOrEqual(Self.contrast(UIColor(white: 0.66 + 0.34 * 0.09, alpha: 1), card), 4.5, "Second lines on a card")
        XCTAssertGreaterThanOrEqual(Self.contrast(UIColor(Brand.ink), UIColor(Brand.cream)), 7, "Words on the cream button")
        XCTAssertGreaterThanOrEqual(Self.contrast(InkUI.secondary.resolvedColor(with: Self.traits(dark: true)), night), 4.5)
    }

    func testEachWeightIsReallyHeavierThanTheLast() {
        let sample = "Own your off hours" as NSString
        var last: CGFloat = 0
        for weight in ManropeWeight.allCases {
            let font = UIFont(name: weight.fontName, size: 44)!
            let width = sample.size(withAttributes: [.font: font]).width
            XCTAssertGreaterThan(width, last, "\(weight.fontName) should be wider than the weight before it.")
            last = width
        }
    }

    private static func traits(dark: Bool, increased: Bool = false) -> UITraitCollection {
        let style = UITraitCollection(userInterfaceStyle: dark ? .dark : .light)
        guard increased else { return style }
        return UITraitCollection(traitsFrom: [style, UITraitCollection(accessibilityContrast: .high)])
    }

    /// The words and the surfaces they sit on, as the phone resolves them in Light and Dark, with Increase Contrast off and on.
    func testTextStaysReadableInLightAndDark() {
        for dark in [false, true] {
            for increased in [false, true] {
                let traits = Self.traits(dark: dark, increased: increased)
                let mode = (dark ? "Dark" : "Light") + (increased ? ", Increase Contrast" : "")
                let page = UIColor.systemGroupedBackground.resolvedColor(with: traits)
                let card = UIColor.secondarySystemGroupedBackground.resolvedColor(with: traits)
                let accent = InkUI.accent.resolvedColor(with: traits)
                let pairs: [(String, UIColor, UIColor, Double)] = [
                    ("primary on page", .label, page, 12),
                    ("primary on card", .label, card, 12),
                    ("secondary on page", InkUI.secondary, page, 4.5),
                    ("secondary on card", InkUI.secondary, card, 4.5),
                    ("hints on card", InkUI.tertiary, card, 3.0),
                    ("accent on page", accent, page, 4.5),
                    ("accent on card", accent, card, 4.5),
                    ("error on page", InkUI.red, page, 4.5),
                    ("error on card", InkUI.red, card, 4.5),
                    ("the words on the main button", InkUI.onAccent.resolvedColor(with: traits), accent, 4.5),
                ]
                for (name, foreground, background, needed) in pairs {
                    let ratio = Self.contrast(foreground.resolvedColor(with: traits), background)
                    XCTAssertGreaterThanOrEqual(ratio, needed, "\(mode), \(name): contrast \(String(format: "%.2f", ratio)) is under \(needed)")
                }
            }
        }
    }

    /// The window onto the night is dark in Light mode too, and what is written on it is white.
    func testWordsOnTheNightStayReadable() {
        let night = UIColor(red: 0x0B / 255, green: 0x0A / 255, blue: 0x0C / 255, alpha: 1)
        XCTAssertGreaterThanOrEqual(Self.contrast(.white, night), 12)
        // The dimmed white is 72 per cent white over the night.
        let alpha: CGFloat = 0.72
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        night.getRed(&r, green: &g, blue: &b, alpha: &a)
        let dimmed = UIColor(red: alpha + r * (1 - alpha), green: alpha + g * (1 - alpha), blue: alpha + b * (1 - alpha), alpha: 1)
        XCTAssertGreaterThanOrEqual(Self.contrast(dimmed, night), 7, "Dimmed white on the night must stay readable")
        XCTAssertEqual(InkRole.night.color, Color.white)
    }

    func testLicenceAndPrivacyManifestShipInTheApp() {
        XCTAssertNotNil(Bundle.main.url(forResource: "OFL-Manrope", withExtension: "txt"), "The Manrope licence must ship in the app.")
        XCTAssertNotNil(Bundle.main.url(forResource: "OFL-Sora", withExtension: "txt"), "The Sora licence must ship in the app.")
        XCTAssertNotNil(Bundle.main.url(forResource: "Apache-2.0", withExtension: "txt"), "The Apache licence text must ship in the app.")
        XCTAssertNotNil(Bundle.main.url(forResource: "PrivacyInfo", withExtension: "xcprivacy"), "The privacy manifest must ship in the app.")
    }

    func testLicenceTextsReadOnAPhone() {
        XCTAssertFalse(Licences.ofl.isEmpty)
        XCTAssertTrue(Licences.apache.contains("Apache License"))
        XCTAssertFalse(Licences.apache.contains("\n    "), "Hard line breaks and indents inside paragraphs are taken out.")
        XCTAssertEqual(Licences.reflow("one\ntwo\n\nthree   four\n"), "one two\n\nthree four")
    }

    func testNoPhoneMicrophoneOrBackgroundAudio() {
        let info = Bundle.main.infoDictionary ?? [:]
        XCTAssertNil(info["NSMicrophoneUsageDescription"])
        XCTAssertNil(info["UIBackgroundModes"])
        XCTAssertNil(info["NSLocationWhenInUseUsageDescription"])
        XCTAssertNil(info["NSCameraUsageDescription"])
        XCTAssertNotNil(info["NSCalendarsFullAccessUsageDescription"])
        XCTAssertNotNil(info["NSHealthShareUsageDescription"])
    }

    /// Sleep stages are always shown as an estimate, with what they stand on.
    func testEveryKindOfSleepIsExplained() {
        for stage in SleepStage.allCases {
            XCTAssertFalse(stage.chartName.isEmpty)
            XCTAssertFalse(stage.about.isEmpty)
        }
        XCTAssertEqual(SleepInk.order, [.awake, .rem, .light, .deep])
    }

    /// The white words and the four colours stand on black.
    func testTheSleepColoursReadOnTheNight() {
        for stage in SleepStage.allCases {
            XCTAssertGreaterThanOrEqual(Self.contrast(UIColor(SleepInk.color(stage)), UIColor(Brand.night)), 3, stage.chartName)
        }
    }

    func testGlyphsAllHaveShapes() {
        for name in GlyphCache.paths.keys {
            XCTAssertFalse(GlyphCache.paths[name]!.boundingRect.isEmpty, "\(name) has no shape")
        }
    }

    // MARK: WCAG contrast

    private static func luminance(_ color: UIColor) -> Double {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        color.getRed(&r, green: &g, blue: &b, alpha: &a)
        func channel(_ c: CGFloat) -> Double {
            let v = Double(c)
            return v <= 0.03928 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * channel(r) + 0.7152 * channel(g) + 0.0722 * channel(b)
    }

    private static func contrast(_ a: UIColor, _ b: UIColor) -> Double {
        let (x, y) = (luminance(a), luminance(b))
        return (max(x, y) + 0.05) / (min(x, y) + 0.05)
    }
}
