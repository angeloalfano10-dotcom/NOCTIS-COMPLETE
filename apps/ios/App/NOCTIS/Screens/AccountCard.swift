import SwiftUI
import NoctisCore

/// Google Calendar or Gmail, connected through NOCTIS: Google's sign-in page opens in a Safari view inside the app.
struct AccountCard<Extra: View>: View {
    @Environment(AppModel.self) private var model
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

    private var glyphBox: some View {
        Glyph(name: glyph, size: 22, color: Ink.accent)
            .frame(width: 44, height: 44)
            .background(Ink.accent.opacity(0.14), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    private func words(oneLine: Bool) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            // On one line both words stay whole (so the words and the button only sit side by side when they truly fit);
            // otherwise they wrap, with the button under them.
            Text(toolkit.title).noctis(.label).fixedSize(horizontal: oneLine, vertical: true)
            if oneLine {
                Text(subtitle).noctis(.small, .secondary).lineLimit(1).fixedSize(horizontal: true, vertical: false)
            } else {
                Text(subtitle).noctis(.small, .secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    @ViewBuilder private var action: some View {
        if showsAction {
            if conn?.linked == true {
                SmallPill(title: "Disconnect", busy: busy) { confirmDisconnect = true }
            } else {
                SmallPill(title: "Connect", prominent: true, busy: busy) { error = nil; showExplainer = true }
            }
        }
    }

    var body: some View {
        Tile {
            VStack(alignment: .leading, spacing: 14) {
                // Words and button side by side. When they don't fit (a long address, a narrow phone, a large text size) the
                // button goes under the words, lined up with them.
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 0) {
                        glyphBox
                        words(oneLine: true).padding(.leading, 14)
                        Spacer(minLength: 8)
                        action
                    }
                    HStack(alignment: .top, spacing: 14) {
                        glyphBox
                        VStack(alignment: .leading, spacing: 12) {
                            words(oneLine: false)
                            action
                        }
                        Spacer(minLength: 0)
                    }
                }
                Text(why).noctis(.small, .secondary).fixedSize(horizontal: false, vertical: true)
                if let error { Notice(text: error, kind: .error) }
                extra
            }
        }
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

/// Said before Google's page opens: Google may warn that it hasn't verified this app, and why that is all right.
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
            Ink.page.ignoresSafeArea()
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    HStack(spacing: 10) {
                        GoogleG(size: 22)
                        Text("Connect \(toolkit.title)").noctis(.label, .secondary)
                    }
                    PageHeading("Google may show a warning first")
                    Text("NOCTIS’s connection to Google is still going through Google’s review, so the next page may say Google hasn’t verified this app. That’s expected. Tap Advanced, then the link at the bottom, to carry on.")
                        .noctis(.body, .secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    Text(asks).noctis(.body, .secondary).fixedSize(horizontal: false, vertical: true)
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
