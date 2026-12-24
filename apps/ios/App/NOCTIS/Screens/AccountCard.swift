import SwiftUI
import NoctisCore

/// Google Calendar or Gmail, connected through NOCTIS: Google's sign-in page opens in a Safari view inside the app.
struct AccountCard<Extra: View>: View {
    @Environment(AppModel.self) private var model
    @Environment(\.preview) private var preview
    let toolkit: Toolkit
    let why: String
    let glyph: GlyphData.Name
    private let extra: Extra

    @State private var busy = false
    @State private var error: String?
    @State private var showExplainer = false
    @State private var proceedAfterExplainer = false
    @State private var confirmDisconnect = false
    @State private var web: WebLink?

    init(toolkit: Toolkit, why: String, glyph: GlyphData.Name, @ViewBuilder extra: () -> Extra) {
        self.toolkit = toolkit
        self.why = why
        self.glyph = glyph
        self.extra = extra()
    }

    private var conn: Conn? { model.remote?.conn(toolkit) }

    private var subtitle: String {
        if let c = conn, c.linked { return c.account.isEmpty ? "Connected" : c.account }
        if !model.linked { return "Link NOCTIS to connect" }
        if let conn, !conn.available { return "Not set up on NOCTIS’s server yet" }
        if conn == nil && model.reach == .offline { return "Can’t reach NOCTIS right now" }
        return "Not connected"
    }

    private var showsAction: Bool {
        model.linked && conn?.available != false && !(conn == nil && model.reach != .online)
    }

    @ViewBuilder private var action: some View {
        if showsAction {
            if conn?.linked == true {
                SmallPill(title: "Disconnect", busy: busy) { confirmDisconnect = true }
            } else {
                SmallPill(title: "Connect", prominent: true, busy: busy) {
                    error = nil
                    // The preview never goes to Google, so there is nothing to prepare anyone for.
                    if preview.isOn { connect() } else { showExplainer = true }
                }
            }
        }
    }

    var body: some View {
        Tile {
            VStack(alignment: .leading, spacing: 14) {
                ConnectionHeader(glyph: glyph, title: toolkit.title, subtitle: subtitle, linked: conn?.linked) { action }
                Text(why).noctis(.small, .secondary).fixedSize(horizontal: false, vertical: true)
                if let error { Notice(text: error, kind: .error) }
                extra
            }
        }
        .animation(Pace.state, value: error)
        .sheet(isPresented: $showExplainer, onDismiss: {
            guard proceedAfterExplainer else { return }
            proceedAfterExplainer = false
            connect()
        }) {
            GoogleExplainer(toolkit: toolkit) {
                proceedAfterExplainer = true
                showExplainer = false
            }
        }
        .fullScreenCover(item: $web, onDismiss: { model.signInSheetClosed() }) { link in
            SafariView(url: link.url) { web = nil }.ignoresSafeArea().background(Ink.page)
        }
        .confirmationDialog("Disconnect \(toolkit.title)?", isPresented: $confirmDisconnect, titleVisibility: .visible) {
            Button("Disconnect", role: .destructive) { disconnect() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("NOCTIS won’t be able to use it until you connect again. Access is removed at Google too.")
        }
    }

    private func connect() {
        guard !busy else { return }
        busy = true
        error = nil
        Task {
            defer { busy = false }
            do {
                if let url = try await model.connectionLink(for: toolkit) {
                    web = WebLink(url: url)
                } else {
                    model.say("\(toolkit.title) connected")
                    model.refresh(force: true)
                }
            } catch let e as BridgeError {
                error = e.message
            } catch {
                self.error = "That didn’t work. Try again."
            }
        }
    }

    private func disconnect() {
        guard !busy else { return }
        busy = true
        error = nil
        Task {
            defer { busy = false }
            do {
                try await model.disconnect(toolkit)
                model.say("\(toolkit.title) disconnected")
            } catch let e as BridgeError {
                error = e.message
            } catch {
                self.error = "That didn’t work. Try again."
            }
        }
    }
}

extension AccountCard where Extra == EmptyView {
    init(toolkit: Toolkit, why: String, glyph: GlyphData.Name) {
        self.init(toolkit: toolkit, why: why, glyph: glyph) { EmptyView() }
    }
}

/// Said before Google's page opens: what NOCTIS asks for, and that Google may say it hasn't verified this app. It says so plainly
/// and leaves the choice open: nobody is told to go past a warning.
struct GoogleExplainer: View {
    let toolkit: Toolkit
    let onContinue: () -> Void
    @Environment(\.dismiss) private var dismiss

    private var asks: String {
        switch toolkit {
        case .calendar: return "NOCTIS asks to see the titles and times on your calendar, and to add or move plans when you ask."
        case .gmail: return "NOCTIS asks to send short notes you’ve approved, only to the people on your list. It doesn’t read your inbox."
        }
    }

    var body: some View {
        ZStack {
            SheetBackdrop()
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    HStack(spacing: 10) {
                        GoogleG(size: 22)
                        Text("Connect \(toolkit.title)").noctis(.label, .secondary)
                    }
                    PageHeading("Google asks you next")
                    Text(asks).noctis(.body, .secondary).fixedSize(horizontal: false, vertical: true)
                    Text("Google is still reviewing NOCTIS. Until it finishes, its page may warn you that it hasn’t verified this app. It’s fine to stop there and connect later. Everything else works without it.")
                        .noctis(.body, .secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    Text("You can disconnect any time, here or in your Google account.")
                        .noctis(.small, .secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    VStack(spacing: 4) {
                        PillButton(title: "Continue", action: onContinue)
                        PillButton(title: "Not now", kind: .quiet) { dismiss() }
                    }
                    .padding(.top, 6)
                }
                .padding(.horizontal, Metric.margin)
                .padding(.top, 28)
                .padding(.bottom, 20)
            }
            .scrollBounceBehavior(.basedOnSize)
        }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
    }
}
