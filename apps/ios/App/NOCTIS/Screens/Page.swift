import SwiftUI
import NoctisCore

/// The page of a tab: the system's navigation bar with a large title and the way to the profile, the content scrolling under
/// it. Pull down to ask NOCTIS again. A page opened from another (`pushed`) is the same page inside its parent's navigation.
struct TabPage<Content: View>: View {
    @Environment(AppModel.self) private var model
    @Environment(\.noctisActions) private var actions
    let title: String
    var pushed = false
    var path: Binding<[MainTab]>?
    private let content: Content

    init(title: String, pushed: Bool = false, path: Binding<[MainTab]>? = nil, @ViewBuilder content: () -> Content) {
        self.title = title
        self.pushed = pushed
        self.path = path
        self.content = content()
    }

    var body: some View {
        if pushed {
            page
        } else if let path {
            NavigationStack(path: path) { page.toolbar { profileButton } }
        } else {
            NavigationStack { page.toolbar { profileButton } }
        }
    }

    private var page: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                // "Sample data", for the preview and the demo: in the page under the title, so it never covers anything.
                SampleBanner(inline: true)
                VStack(alignment: .leading, spacing: 28) { content }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, Metric.margin)
            .padding(.top, 6)
            .padding(.bottom, 32)
        }
        .leavesRoomForBar()
        .scrollDismissesKeyboard(.interactively)
        .background { WeatherCanvas(quiet: true) }
        .toolbarBackground(.hidden, for: .navigationBar)
        .refreshable {
            model.refresh(force: true)
            try? await Task.sleep(for: .milliseconds(400))
            while model.isRefreshing, !Task.isCancelled { try? await Task.sleep(for: .milliseconds(150)) }
        }
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.large)
    }

    @ToolbarContentBuilder private var profileButton: some ToolbarContent {
        ToolbarItem(placement: .topBarTrailing) {
            Button(action: actions.profile) {
                Label("Settings", systemImage: "gearshape").labelStyle(.iconOnly)
            }
            .accessibilityHint("Your account and the app’s settings")
        }
    }
}

/// A heading and what belongs under it.
struct LabeledSection<Content: View>: View {
    let title: String
    var trailing: String?
    /// One line under the heading that says what the section is for, readable without tapping anything.
    var detail: String?
    private let content: Content

    init(_ title: String, trailing: String? = nil, detail: String? = nil, @ViewBuilder content: () -> Content) {
        self.title = title
        self.trailing = trailing
        self.detail = detail
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                HStack(alignment: .firstTextBaseline) {
                    SectionLabel(title: title)
                    Spacer(minLength: 8)
                    if let trailing { Text(trailing).noctis(.small, .secondary, tabular: true) }
                }
                if let detail {
                    Text(detail).noctis(.small, .secondary).fixedSize(horizontal: false, vertical: true)
                }
            }
            content
        }
    }
}

/// The line of explanation under a tab's title.
struct PageIntro: View {
    let text: String

    init(_ text: String) {
        self.text = text
    }

    var body: some View {
        Text(text).noctis(.body, .secondary).fixedSize(horizontal: false, vertical: true)
    }
}

/// The small print under a group of rows.
struct Footnote: View {
    let text: String

    init(_ text: String) {
        self.text = text
    }

    var body: some View {
        Text(text)
            .noctis(.footnote, .secondary)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 4)
    }
}
