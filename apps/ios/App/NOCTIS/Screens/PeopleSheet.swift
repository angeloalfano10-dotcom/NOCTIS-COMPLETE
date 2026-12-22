import SwiftUI
import NoctisCore

/// The people NOCTIS may write to. Add and remove here, then save the list once.
struct PeopleSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss

    private enum Tag: Hashable { case name, email }

    @State private var list: [Contact]
    @State private var name = ""
    @State private var email = ""
    @State private var error: String?
    /// Counts the entries that weren't right: each shakes the form once.
    @State private var shakes: CGFloat = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var confirmDiscard = false
    @FocusState private var focus: Tag?

    init(initial: [Contact]) {
        _list = State(initialValue: initial)
    }

    private var changed: Bool { list != model.local.contacts }
    private var hasEntry: Bool { !name.trimmed.isEmpty && !email.trimmed.isEmpty }
    private var full: Bool { list.count >= Contact.limit }
    private var fits: Bool { model.fits(contacts: list) }
    private var canSave: Bool { (changed || hasEntry) && fits }
    private var unsaved: Bool { changed || hasEntry }

    var body: some View {
        ScrollViewReader { proxy in
            SheetPage(title: "People", detail: "Say “tell Maya I’m running late” and NOCTIS writes a short note from your Gmail. It only writes to people here, reads the note back and waits for your yes.",
                      onClose: close) {
                people.arrives(1)
                addForm.id("add").arrives(2)
                if !fits { Notice(text: WireBudget.tooMuch, kind: .error) }
            } bar: {
                SheetBar {
                    PillButton(title: "Save") { save() }.disabled(!canSave)
                }
            }
            .onChange(of: list.count) { old, new in
                guard new > old else { return }
                withAnimation(Pace.page) { proxy.scrollTo("add", anchor: .center) }
            }
        }
        .interactiveDismissDisabled(unsaved)
        .confirmationDialog("Discard your changes?", isPresented: $confirmDiscard, titleVisibility: .visible) {
            Button("Discard", role: .destructive) { dismiss() }
            Button("Keep editing", role: .cancel) {}
        }
    }

    // MARK: The list

    private var people: some View {
        LabeledSection("People", trailing: list.isEmpty ? nil : "\(list.count) of \(Contact.limit)") {
            if list.isEmpty {
                empty.transition(.opacity)
            } else {
                Tile(padding: 0) {
                    VStack(spacing: 0) {
                        ForEach(Array(list.enumerated()), id: \.element.id) { index, contact in
                            if index > 0 { Hairline().padding(.leading, Metric.rowInset) }
                            PersonRow(contact: contact) { remove(contact) }
                                .transition(.opacity.combined(with: .scale(scale: 0.92, anchor: .leading)))
                        }
                    }
                }
                .transition(.opacity)
            }
        }
    }

    private var empty: some View {
        HStack(spacing: 18) {
            DeviceView(interactive: false, seed: 5)
                .frame(width: 84)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 6) {
                Text("Nobody yet").noctis(.headline)
                Text("Add the people you message most. NOCTIS won’t write to anyone else.")
                    .noctis(.small, .secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .accessibilityElement(children: .combine)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    // MARK: Adding someone

    private var addForm: some View {
        LabeledSection("Add someone") {
            VStack(alignment: .leading, spacing: 16) {
                VStack(alignment: .leading, spacing: 16) {
                    NoctisField(title: "Name", text: $name, tag: Tag.name, focus: $focus, prompt: "Maya",
                                capitalization: .words, onSubmit: { focus = .email })
                    NoctisField(title: "Email", text: $email, tag: Tag.email, focus: $focus, prompt: "maya@example.com",
                                keyboard: .emailAddress, submitLabel: .done, onSubmit: { add() })
                }
                .modifier(Shake(progress: shakes))
                if let error {
                    Notice(text: error, kind: .error)
                } else if full {
                    Notice(text: "Up to \(Contact.limit) people.")
                }
                PillButton(title: "Add to the list", kind: .secondary, icon: .glyph(.plus)) { add() }
                    .disabled(full)
            }
            .animation(Pace.state, value: error)
        }
        .onChange(of: name) { _, now in
            if now.count > Contact.nameLimit { name = String(now.prefix(Contact.nameLimit)) }
            error = nil
        }
        .onChange(of: email) { _, now in
            if now.count > Contact.emailLimit { email = String(now.prefix(Contact.emailLimit)) }
            error = nil
        }
    }

    @discardableResult
    private func add() -> Bool {
        let n = name.trimmed
        let e = email.trimmed
        if full { return fail("Up to \(Contact.limit) people.", nil) }
        if n.isEmpty { return fail("Add a name, the way you’d say it to NOCTIS.", .name) }
        if !Contact.isValidEmail(e) { return fail("That email doesn’t look complete.", .email) }
        if list.contains(where: { $0.name.lowercased() == n.lowercased() }) { return fail("There’s already someone called \(n).", .name) }
        withAnimation(Pace.page) {
            list.append(Contact(name: n, email: e))
        }
        name = ""
        email = ""
        error = nil
        focus = .name
        Haptics.land()
        return true
    }

    private func fail(_ text: String, _ field: Tag?) -> Bool {
        error = text
        if let field { focus = field }
        Haptics.warning()
        if !reduceMotion { withAnimation(.linear(duration: 0.4)) { shakes += 1 } }
        return false
    }

    private func remove(_ contact: Contact) {
        withAnimation(Pace.page) {
            list.removeAll { $0.id == contact.id }
        }
    }

    // MARK: Saving

    private func save() {
        if hasEntry, !add() { return }
        guard model.saveContacts(list) else { return }
        dismiss()
    }

    private func close() {
        if unsaved { confirmDiscard = true } else { dismiss() }
    }
}

/// One person in the list, with a button to take them off.
private struct PersonRow: View {
    let contact: Contact
    let remove: () -> Void

    var body: some View {
        HStack(spacing: 14) {
            Avatar(initial: contact.name, size: 38)
            VStack(alignment: .leading, spacing: 2) {
                Text(contact.name).noctis(.label).fixedSize(horizontal: false, vertical: true)
                Text(contact.email).noctis(.small, .secondary).lineLimit(1).truncationMode(.middle)
            }
            Spacer(minLength: 8)
            Button(action: remove) {
                Glyph(name: .trash, size: 20, color: Ink.secondary)
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(PressStyle(scale: 0.85))
            .accessibilityLabel("Remove \(contact.name)")
        }
        .padding(.vertical, 8)
        .padding(.leading, Metric.rowPadding)
        .padding(.trailing, 8)
        .frame(minHeight: 60)
    }
}
