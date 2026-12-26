import SwiftUI
import UIKit
import NoctisCore

/// The owner: their account, what this app sends, and the small print. A page of Settings, one tap in.
struct ProfileSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    @Environment(\.preview) private var preview
    @Environment(SleepSession.self) private var sleep

    @State private var signIn = false
    @State private var confirmSignOut = false
    @State private var confirmDelete = false
    @State private var confirmErase = false
    @State private var needsRecentSignIn = false
    @State private var showLicences = false
    @State private var showSharing = false
    @State private var confirmSharingOff = false
    @State private var sendingLink = false
    @State private var error: String?

    private var person: Person? { model.person }

    var body: some View {
        TabPage(title: "Account & Privacy", pushed: true) {
            header.arrives(0)
            LabeledSection("Account") { account }.arrives(1)
            LabeledSection("Privacy") { privacy }.arrives(2)
            if showsRemove { LabeledSection("Remove") { removals }.arrives(3) }
            LabeledSection("About") { about }.arrives(4)
            footer
        }
        .animation(Pace.page, value: model.linked)
        .animation(Pace.page, value: model.sharingAllowed)
        .sheet(isPresented: $signIn) { WelcomeView(signingIn: true) }
        .task { await model.reloadPerson() }
        .confirmationDialog("Sign out?", isPresented: $confirmSignOut, titleVisibility: .visible) {
            Button("Sign out", role: .destructive) { Task { await model.signOut() } }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("NOCTIS stays linked and keeps your settings.")
        }
        .confirmationDialog(person == nil ? "Clear this phone?" : "Delete your account?",
                            isPresented: $confirmDelete, titleVisibility: .visible) {
            Button(person == nil ? "Clear this phone" : "Delete account and data", role: .destructive) { delete() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text(person == nil
                 ? "This removes everything the app keeps on this phone, your tracked nights too, asks NOCTIS to forget what you told it, and unlinks it. It can’t be undone."
                 : "This deletes your offhours account and everything the app keeps on this phone, your tracked nights too, asks NOCTIS to forget what you told it, and unlinks it. It can’t be undone.")
        }
        .confirmationDialog("Erase your sleep history?", isPresented: $confirmErase, titleVisibility: .visible) {
            Button("Erase \(sleep.book.nights.count == 1 ? "1 night" : "\(sleep.book.nights.count) nights")", role: .destructive) {
                sleep.eraseAll()
                // The preview's nights are invented: what the phone really keeps is left alone.
                if !preview.isOn {
                    WidgetPublisher.erase()
                    Task { await BedtimeReminder.shared.clear() }
                }
                model.say("Sleep history erased")
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Every tracked night is removed from this phone, with the bedtime reminder that came from them. NOCTIS holds the latest readings until another night starts or it restarts.")
        }
        .sheet(isPresented: $needsRecentSignIn) {
            ReauthSheet(provider: person?.provider ?? .password) { delete() }
        }
        .sheet(isPresented: $showLicences) { LicencesSheet() }
        .sheet(isPresented: $showSharing) { ShareConsentSheet(mode: .review) }
        .confirmationDialog("Turn off sharing?", isPresented: $confirmSharingOff, titleVisibility: .visible) {
            Button("Turn off and unlink", role: .destructive) { Task { await model.withdrawSharing() } }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text(Disclosure.turnOffMessage)
        }
    }

    private var sharingLine: String {
        guard model.sharingAllowed else { return "Off. Nothing is sent to NOCTIS." }
        return model.linked ? "On. Settings and people go to NOCTIS’s services." : "You agreed. Nothing is sent until you link NOCTIS."
    }

    // MARK: Who

    private var header: some View {
        HStack(spacing: 16) {
            Avatar(initial: person.map { $0.name.isEmpty ? $0.email : $0.name } ?? "", size: 64)
            VStack(alignment: .leading, spacing: 4) {
                Text(title).noctis(.headline).fixedSize(horizontal: false, vertical: true)
                Text(subtitle).noctis(.small, .secondary).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
        .accessibilityElement(children: .combine)
    }

    private var title: String {
        if preview.isOn { return "Preview" }
        guard let person else { return "Without an account" }
        return person.name.isEmpty ? person.email : person.name
    }

    private var subtitle: String {
        if preview.isOn { return "Sample data. Nothing here is sent or saved." }
        guard let person else { return "Your settings stay on this phone and your NOCTIS." }
        let how: String
        switch person.provider {
        case .google: how = "Google"
        case .apple: how = "Apple"
        case .password: how = "Email"
        }
        return person.email.isEmpty || person.name.isEmpty ? how : "\(person.email) · \(how)"
    }

    // MARK: Account

    private var account: some View {
        Tile(padding: 0) {
            VStack(spacing: 0) {
                if preview.isOn {
                    tapRow(.signOut, "Leave preview", detail: "Back to the app. Nothing from the preview is kept.") {
                        dismiss()
                        preview.leave()
                    }
                } else if let person {
                    if person.provider == .password && !person.verified {
                        RowItem(glyph: .mail, title: "Confirm your email", detail: "We’ll send a link to \(person.email).") {
                            SmallPill(title: "Send link", busy: sendingLink) { sendLink() }
                        }
                        divider
                    }
                    tapRow(.signOut, "Sign out") { confirmSignOut = true }
                } else {
                    tapRow(.person, "Sign in", detail: "With Apple, Google or email. Optional.") { signIn = true }
                }
            }
        }
    }

    // MARK: Remove

    private var showsErase: Bool { !sleep.book.nights.isEmpty && !sleep.book.showsSamples }
    private var showsRemove: Bool { model.sharingAllowed || showsErase || !preview.isOn }

    /// Everything that takes something away, in one place, each saying what it does.
    private var removals: some View {
        VStack(alignment: .leading, spacing: 12) {
            Tile(padding: 0) {
                VStack(spacing: 0) {
                    if model.sharingAllowed {
                        tapRow(.link, "Turn off sharing", detail: "Stops sending to NOCTIS’s services and unlinks the clock.",
                               tone: .error, tint: Ink.red, busy: model.isUnlinking) { confirmSharingOff = true }
                        if showsErase || !preview.isOn { divider }
                    }
                    if showsErase {
                        tapRow(.moon, "Erase sleep history",
                               detail: "Removes the tracked nights on this phone (\(sleep.book.nights.count)). Nothing else.",
                               tone: .error, tint: Ink.red) { confirmErase = true }
                        if !preview.isOn { divider }
                    }
                    if !preview.isOn {
                        if person != nil {
                            tapRow(.trash, "Delete account and data", detail: "Removes your account and everything here, and asks NOCTIS to forget you.",
                                   tone: .error, tint: Ink.red, busy: model.isDeleting) { confirmDelete = true }
                        } else {
                            tapRow(.trash, "Clear data on this phone", detail: "Removes everything here, and asks NOCTIS to forget you.",
                                   tone: .error, tint: Ink.red, busy: model.isDeleting) { confirmDelete = true }
                        }
                    }
                }
            }
            if let error { Notice(text: error, kind: .error) }
        }
    }

    private func sendLink() {
        guard !sendingLink else { return }
        sendingLink = true
        error = nil
        Task {
            defer { sendingLink = false }
            do {
                try await model.account.sendVerification()
                model.say("Link sent to \(person?.email ?? "your email")")
            } catch let e as AccountError {
                error = e.message
            } catch {
                self.error = AccountError.failed("").message
            }
        }
    }

    private func delete() {
        error = nil
        let hadAccount = person != nil
        Task {
            switch await model.deleteEverything() {
            case .done:                                         // the app goes back to its start by itself
                await clearTheRest()
            case .doneButNotForgotten:
                await clearTheRest()
                await NotForgottenNotice.show(hadAccount: hadAccount)
            case .needsRecentSignIn: needsRecentSignIn = true
            case .failed(let text): error = text.isEmpty ? nil : text
            }
        }
    }

    /// What the app keeps outside the model: the nights, the bedtime reminder, what the widgets show, what a new alarm starts
    /// with, and whether Apple Health was asked.
    private func clearTheRest() async {
        sleep.eraseAll()
        await BedtimeReminder.shared.clear()
        WidgetPublisher.erase()
        for key in ["alarm.default.window", "alarm.default.tone", "alarm.default.sunrise",
                    "noctis.health.requested.v1", "noctis.health.hasData.v1", "noctis.health.lastDenied.v1"] {
            UserDefaults.standard.removeObject(forKey: key)
        }
    }

    // MARK: Privacy

    /// The notice link is always on screen; each part of the notice opens in place; turning sharing off sits beside them.
    private var privacy: some View {
        VStack(spacing: 12) {
            Tile(padding: 0) {
                VStack(spacing: 0) {
                    PrivacyNoticeRow()
                    divider
                    tapRow(.lock, "Sharing with NOCTIS", detail: sharingLine, trailing: true) { showSharing = true }
                }
            }
            PrivacyDropdowns()
            Tile(padding: 0) {
                RowItem(glyph: .eye, title: "The microphone",
                        detail: "Your phone never listens. During a tracked night NOCTIS sends room sound levels, never audio. Voice conversations are separate.")
            }
        }
    }

    // MARK: About

    private var about: some View {
        Tile(padding: 0) {
            VStack(spacing: 0) {
                RowItem(glyph: .moon, title: "NOCTIS by offhours", detail: "Version \(Self.version)")
                    .secretDemoUnlock()
                divider
                tapRow(.link, "offhours.tech", trailing: true) { openURL(Legal.site) }
                divider
                tapRow(.mail, "Contact us", detail: "hello@offhours.tech", trailing: true) { openURL(Legal.contact) }
                divider
                tapRow(.info, "Licences", detail: "Sora, Manrope, and the software NOCTIS is built on", trailing: true) { showLicences = true }
            }
        }
    }

    private var footer: some View {
        VStack(spacing: 8) {
            Text("NOCTIS is not a medical device. Sleep stages are estimates from the sound in your room.")
            Text("© 2026 offhours. Own your off hours.")
        }
        .noctis(.footnote, .secondary)
        .multilineTextAlignment(.center)
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity)
        .padding(.top, 4)
    }

    // MARK: Pieces

    private var divider: some View { RowDivider() }

    private func tapRow(_ glyph: GlyphData.Name, _ title: String, detail: String? = nil, tone: InkRole = .primary,
                        tint: Color = Ink.accent, trailing: Bool = false, busy: Bool = false,
                        action: @escaping () -> Void) -> some View {
        Button(action: action) {
            RowItem(glyph: glyph, glyphTint: tint, title: title, detail: detail, tone: tone) {
                if busy { EyesLoader(width: 34, color: Ink.red) } else if trailing { Chevron() }
            }
        }
        .buttonStyle(RowPressStyle())
        .disabled(busy)
    }

    private static var version: String {
        let info = Bundle.main.infoDictionary
        let short = info?["CFBundleShortVersionString"] as? String ?? "2.0"
        let build = info?["CFBundleVersion"] as? String ?? "1"
        return "\(short) (\(build))"
    }
}

// MARK: - Deleted, but NOCTIS's service wasn't told

/// Everything here is deleted, but NOCTIS's service couldn't be reached to delete its copy. The page that started it is gone by
/// then, so this is the system's own alert over the first screen: it stays until it has been read.
@MainActor
enum NotForgottenNotice {
    static func text(hadAccount: Bool) -> String {
        (hadAccount ? "Your account and this phone’s data are deleted." : "This phone’s data is deleted.")
            + " NOCTIS’s service couldn’t be reached. Write to hello@offhours.tech and we’ll delete its copy."
    }

    static func show(hadAccount: Bool) async {
        let alert = UIAlertController(title: "One thing left", message: text(hadAccount: hadAccount), preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "Write to us", style: .default) { _ in UIApplication.shared.open(Legal.contact) })
        alert.addAction(UIAlertAction(title: "OK", style: .cancel))
        // Settings is still closing: an alert shown on it would close with it.
        try? await Task.sleep(for: .seconds(1.5))
        for _ in 0..<20 {
            if let top = Presenter.top, !top.isBeingDismissed, !top.isBeingPresented {
                top.present(alert, animated: true)
                return
            }
            try? await Task.sleep(for: .milliseconds(300))
        }
    }
}

// MARK: - Confirming it is the owner, before deleting

/// Deleting an account asks for a recent sign-in. This asks for it, in the way the owner signs in.
struct ReauthSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss

    let provider: Person.Provider
    let onConfirmed: () -> Void

    private enum Tag: Hashable { case password }

    @State private var password = ""
    @State private var busy = false
    @State private var error: String?
    @FocusState private var focus: Tag?

    var body: some View {
        SheetPage(title: "Confirm it’s you", detail: "For safety, confirm it’s you first. Then your account and everything on this phone is deleted.",
                  onClose: { dismiss() }) {
            VStack(alignment: .leading, spacing: 16) {
                switch provider {
                case .password:
                    NoctisField(title: "Password", text: $password, tag: Tag.password, focus: $focus, prompt: "Your password",
                                secure: true, contentType: .password, submitLabel: .go, onSubmit: confirm)
                case .google:
                    Text("You’ll sign in with Google once more.").noctis(.body, .secondary)
                case .apple:
                    Text("You’ll sign in with Apple once more.").noctis(.body, .secondary)
                }
                if let error { Notice(text: error, kind: .error) }
            }
        } bar: {
            SheetBar {
                PillButton(title: "Confirm and delete", kind: .destructive, busy: busy) { confirm() }
                    .disabled(provider == .password && password.isEmpty)
            }
        }
    }

    private func confirm() {
        guard !busy else { return }
        busy = true
        error = nil
        focus = nil
        Task {
            defer { busy = false }
            do {
                let method: ReauthMethod
                switch provider {
                case .password: method = .password(password)
                case .google: method = .google
                case .apple: method = .apple
                }
                try await model.account.reauthenticate(method)
                dismiss()
                onConfirmed()
            } catch let e as AccountError {
                guard e != .cancelled else { return }
                error = e.message
                Haptics.warning()
            } catch {
                self.error = AccountError.failed("").message
            }
        }
    }
}

// MARK: - Licences

/// What NOCTIS is built on, and the licences that ask to be shown.
struct LicencesSheet: View {
    @Environment(\.dismiss) private var dismiss
    @State private var open: Set<String> = []

    private struct Piece: Identifiable {
        let name: String
        let by: String
        let licence: String
        var id: String { name }
    }

    private static let software = [
        Piece(name: "Firebase iOS SDK", by: "Google", licence: "Apache License 2.0"),
        Piece(name: "Google Sign-In for iOS", by: "Google", licence: "Apache License 2.0"),
        Piece(name: "AppAuth for iOS", by: "OpenID Foundation", licence: "Apache License 2.0"),
        Piece(name: "GTMAppAuth", by: "Google", licence: "Apache License 2.0"),
        Piece(name: "GTM Session Fetcher", by: "Google", licence: "Apache License 2.0"),
        Piece(name: "Google Utilities", by: "Google", licence: "Apache License 2.0"),
        Piece(name: "App Check Core", by: "Google", licence: "Apache License 2.0"),
        Piece(name: "Interop for Google SDKs", by: "Google", licence: "Apache License 2.0"),
        Piece(name: "Promises", by: "Google", licence: "Apache License 2.0"),
        Piece(name: "IsAppEncrypted, inside Google Utilities", by: "Landon J. Fuller", licence: "MIT License"),
    ]

    var body: some View {
        SheetPage(title: "Licences", detail: "NOCTIS is built on open work. Thank you to the people who made it.", onClose: { dismiss() }) {
            LabeledSection("Typefaces") {
                VStack(spacing: 12) {
                    licenceCard(id: "sora", title: "Sora", detail: "For the widgets. The Sora Project Authors. SIL Open Font License 1.1.", text: Licences.oflSora)
                    licenceCard(id: "manrope", title: "Manrope", detail: "For the offhours wordmark. The Manrope Project Authors. SIL Open Font License 1.1.", text: Licences.ofl)
                }
            }
            LabeledSection("Software") {
                VStack(spacing: 12) {
                    Tile(padding: 0) {
                        VStack(spacing: 0) {
                            ForEach(Array(Self.software.enumerated()), id: \.element.id) { index, piece in
                                if index > 0 { Hairline().padding(.leading, Metric.rowPadding) }
                                RowItem(title: piece.name, detail: "\(piece.by) · \(piece.licence)")
                            }
                        }
                    }
                    licenceCard(id: "apache", title: "Apache License 2.0", detail: "The full text, for the software above.", text: Licences.apache)
                    licenceCard(id: "mit", title: "MIT License", detail: "For the small helper inside Google Utilities.", text: Licences.mit)
                }
            }
            LabeledSection("Weather") {
                Tile {
                    Text("Forecasts and place search: Open-Meteo.com, under the Creative Commons Attribution 4.0 licence. Place names come from GeoNames.")
                        .noctis(.small, .secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    private func licenceCard(id: String, title: String, detail: String, text: String) -> some View {
        let isOpen = open.contains(id)
        return Tile(padding: 0) {
            VStack(spacing: 0) {
                Button {
                    withAnimation(Pace.page) {
                        if isOpen { open.remove(id) } else { open.insert(id) }
                    }
                } label: {
                    RowItem(title: title, detail: detail) {
                        Chevron().rotationEffect(.degrees(isOpen ? 90 : 0))
                    }
                }
                .buttonStyle(RowPressStyle())
                .accessibilityHint(isOpen ? "Hides the full text" : "Shows the full text")
                if isOpen {
                    Hairline()
                    Text(text)
                        .noctis(.footnote, .secondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(Metric.rowPadding)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .transition(.opacity)
                }
            }
        }
    }
}

/// The licence texts that ship inside the app, set so they read on a phone.
enum Licences {
    static let ofl = reflow(bundled("OFL-Manrope"))
    static let oflSora = reflow(bundled("OFL-Sora"))
    static let apache = reflow(bundled("Apache-2.0"))

    /// The notice for the small IsAppEncrypted helper that comes inside Google Utilities.
    static let mit = reflow("""
    Copyright (c) 2017 Landon J. Fuller <landon@landonf.org>
    All rights reserved.

    Permission is hereby granted, free of charge, to any person obtaining a copy of this software and associated documentation \
    files (the "Software"), to deal in the Software without restriction, including without limitation the rights to use, copy, \
    modify, merge, publish, distribute, sublicense, and/or sell copies of the Software, and to permit persons to whom the \
    Software is furnished to do so, subject to the following conditions:

    The above copyright notice and this permission notice shall be included in all copies or substantial portions of the Software.

    THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR IMPLIED, INCLUDING BUT NOT LIMITED TO THE \
    WARRANTIES OF MERCHANTABILITY, FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE AUTHORS OR \
    COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, \
    ARISING FROM, OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE SOFTWARE.
    """)

    private static func bundled(_ name: String) -> String {
        guard let url = Bundle.main.url(forResource: name, withExtension: "txt"),
              let text = try? String(contentsOf: url, encoding: .utf8) else {
            return "The licence text comes with the app’s source code."
        }
        return text
    }

    /// Paragraphs keep their breaks; the hard line breaks inside them go, so the text fills the width of the phone.
    static func reflow(_ text: String) -> String {
        text.replacingOccurrences(of: "\r\n", with: "\n")
            .components(separatedBy: "\n\n")
            .map { $0.split(whereSeparator: \.isWhitespace).joined(separator: " ") }
            .filter { !$0.isEmpty }
            .joined(separator: "\n\n")
    }
}
