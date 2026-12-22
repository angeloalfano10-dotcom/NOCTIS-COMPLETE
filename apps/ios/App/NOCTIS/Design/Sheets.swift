import SwiftUI

extension String {
    /// Without spaces and line breaks at either end.
    var trimmed: String { trimmingCharacters(in: .whitespacesAndNewlines) }
}

/// What a sheet sits on: the same quiet sky as the pages, or the plain night where there is no sky yet (before the app is set up).
struct SheetBackdrop: View {
    @Environment(StageState.self) private var stage: StageState?

    var body: some View {
        if stage != nil { WeatherCanvas(quiet: true) } else { Ink.page.ignoresSafeArea() }
    }
}

/// The way out of a sheet: a small round of glass, 44 points to touch.
struct CloseButton: View {
    let action: () -> Void

    var body: some View {
        Button {
            Haptics.tap()
            action()
        } label: {
            if #available(iOS 26.0, *) {
                mark                                    // the bar puts its own glass behind it
            } else {
                mark.font(.footnote.weight(.bold))
                    .frame(width: 30, height: 30)
                    .background(Color.white.opacity(0.12), in: Circle())
                    .overlay(Circle().strokeBorder(CardRim.gradient, lineWidth: 0.75))
                    .frame(width: 44, height: 44)
                    .contentShape(Circle())
            }
        }
        .tint(Ink.primary)
    }

    private var mark: some View { Label("Close", systemImage: "xmark").labelStyle(.iconOnly) }
}

/// The frame of a sheet: the night behind it, the system's own navigation bar with a large title and a close button, the
/// content scrolling under it, and an optional bar of actions pinned below.
struct SheetPage<Content: View, Bar: View>: View {
    let title: String
    var detail: String?
    let onClose: () -> Void
    private let content: Content
    private let bar: Bar

    init(title: String, detail: String? = nil, onClose: @escaping () -> Void,
         @ViewBuilder content: () -> Content, @ViewBuilder bar: () -> Bar) {
        self.title = title
        self.detail = detail
        self.onClose = onClose
        self.content = content()
        self.bar = bar()
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 26) {
                    SampleBanner(inline: true)
                    if let detail {
                        Text(detail).noctis(.body, .secondary).fixedSize(horizontal: false, vertical: true).arrives(0, rise: 10)
                    }
                    content
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, Metric.margin)
                .padding(.top, 6)
                .padding(.bottom, 28)
            }
            .scrollDismissesKeyboard(.interactively)
            .scrollBounceBehavior(.basedOnSize)
            .background { SheetBackdrop() }
            .safeAreaInset(edge: .bottom, spacing: 0) { bar }
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.large)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    CloseButton(action: onClose)
                }
            }
        }
        .presentationDetents([.large])
        .presentationDragIndicator(.visible)
        .toasts()
    }
}

extension SheetPage where Bar == EmptyView {
    init(title: String, detail: String? = nil, onClose: @escaping () -> Void, @ViewBuilder content: () -> Content) {
        self.init(title: title, detail: detail, onClose: onClose, content: content) { EmptyView() }
    }
}

/// The strip of actions pinned to the bottom of a sheet.
struct SheetBar<Content: View>: View {
    private let content: Content

    init(@ViewBuilder content: () -> Content) {
        self.content = content()
    }

    var body: some View {
        VStack(spacing: 4) { content }
            .padding(.horizontal, Metric.margin)
            .padding(.vertical, 12)
            .background(.ultraThinMaterial)
            .overlay(alignment: .top) {
                // Lamplight along the edge, fading out to both sides.
                LinearGradient(colors: [Brand.dawn.opacity(0), Brand.dawn.opacity(0.32), Brand.dawn.opacity(0)],
                               startPoint: .leading, endPoint: .trailing)
                    .frame(height: 0.75)
                    .accessibilityHidden(true)
            }
    }
}
