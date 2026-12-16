import SwiftUI

/// Manrope, which now sets one thing only: the "offhours" wordmark. Everything else is the system font, so Dynamic Type, Bold
/// Text and the user's language behave the way they do in every other app. Five fixed weights are cut from the variable font
/// (see Tools/fonts) and picked by name.
enum ManropeWeight: CaseIterable {
    case regular, medium, semibold, bold, extrabold

    var fontName: String {
        switch self {
        case .regular: return "Manrope-Regular"
        case .medium: return "Manrope-Medium"
        case .semibold: return "Manrope-SemiBold"
        case .bold: return "Manrope-Bold"
        case .extrabold: return "Manrope-ExtraBold"
        }
    }

    static let fileNames = allCases.map { $0.fontName + ".ttf" }
}

/// One step of the type scale: one of the system's text styles, so it grows and shrinks with the reader's text size. The
/// weights are Regular up to Bold; the thin ones are hard to read at night and never used.
struct TypeSpec {
    let style: Font.TextStyle
    var weight: Font.Weight = .regular
    /// Rounded is SF Pro's friendlier cut, used for the big numerals and greetings, which echo the round eyes.
    var design: Font.Design = .default

    var font: Font { Font.system(style, design: design, weight: weight) }

    /// The first line of a screen that welcomes: 34 pt at the default size.
    static let display = TypeSpec(style: .largeTitle, weight: .bold, design: .rounded)
    /// The greeting inside the night window: 28 pt at the default size.
    static let hero = TypeSpec(style: .title, weight: .bold, design: .rounded)
    /// The heading of a sheet, or of a short explanation.
    static let title = TypeSpec(style: .title2, weight: .bold)
    /// The heading above a group of rows.
    static let section = TypeSpec(style: .title3, weight: .semibold)
    static let headline = TypeSpec(style: .headline, weight: .semibold)
    static let body = TypeSpec(style: .body)
    /// A row's name, or a person's.
    static let label = TypeSpec(style: .body)
    /// The second line of a row, and short explanations.
    static let small = TypeSpec(style: .subheadline)
    /// The small print under a group.
    static let footnote = TypeSpec(style: .footnote)
    static let eyebrow = TypeSpec(style: .subheadline, weight: .semibold)
    static let button = TypeSpec(style: .body, weight: .semibold)
    static let big = TypeSpec(style: .largeTitle, weight: .semibold, design: .rounded)
    /// A digit of the code NOCTIS reads out.
    static let code = TypeSpec(style: .title, weight: .bold, design: .rounded)
}

struct NoctisTextStyle: ViewModifier {
    let spec: TypeSpec
    let role: InkRole
    let tabular: Bool

    func body(content: Content) -> some View {
        content
            .font(tabular ? spec.font.monospacedDigit() : spec.font)
            .foregroundStyle(role.color)
    }
}

extension View {
    /// Sets text in a step of the type scale, in a colour.
    func noctis(_ spec: TypeSpec, _ role: InkRole = .primary, tabular: Bool = false) -> some View {
        modifier(NoctisTextStyle(spec: spec, role: role, tabular: tabular))
    }
}

/// The heading of a sheet or of an explanation: plain text, in the title style. Reads as a heading to VoiceOver.
struct PageHeading: View {
    let text: String
    var spec: TypeSpec = .title
    var role: InkRole = .primary

    init(_ text: String, spec: TypeSpec = .title, role: InkRole = .primary) {
        self.text = text
        self.spec = spec
        self.role = role
    }

    var body: some View {
        Text(text)
            .noctis(spec, role)
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityAddTraits(.isHeader)
    }
}
