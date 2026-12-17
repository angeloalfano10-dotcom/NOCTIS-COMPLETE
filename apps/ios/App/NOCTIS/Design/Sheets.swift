import SwiftUI

extension String {
    /// Without spaces and line breaks at either end.
    var trimmed: String { trimmingCharacters(in: .whitespacesAndNewlines) }
}

/// The frame of a sheet: the system's own navigation bar with a large title and a close button, the content scrolling
/// under it, and an optional bar of actions pinned below. It follows Light and Dark like everything else.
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
                        Text(detail).noctis(.body, .secondary).fixedSize(horizontal: false, vertical: true)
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
            .background(Ink.page)
            .safeAreaInset(edge: .bottom, spacing: 0) { bar }
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.large)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(action: onClose) {
                        Label("Close", systemImage: "xmark").labelStyle(.iconOnly)
                    }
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
            .background(.bar)
            .overlay(alignment: .top) { Hairline() }
    }
}
