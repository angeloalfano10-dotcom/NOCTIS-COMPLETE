import SwiftUI
import UIKit
import NoctisCore

/// Apple Calendar: read on this iPhone, shown in the app, and the next two days sent to NOCTIS so it can say what's first.
/// NOCTIS can read these events but never change them. Works before NOCTIS is linked: the app shows them all the same.
struct AppleCalendarCard: View {
    @Environment(AppModel.self) private var model
    @Environment(\.openURL) private var openURL

    @State private var busy = false
    @State private var confirmDisconnect = false

    private enum Status { case off, on, blocked }

    private var status: Status {
        if model.appleCalendarOn { return .on }
        if model.appleCalendarAccess == .denied { return .blocked }
        return .off
    }

    private var subtitle: String {
        switch status {
        case .on: return "Connected, read only"
        case .blocked: return "Calendar access is off in Settings"
        case .off: return "Not connected"
        }
    }

    private var why: String {
        switch status {
        case .blocked:
            return "Open Settings, tap Calendars, and choose Full Access. NOCTIS only reads; it never adds or changes events."
        default:
            return model.linked
                ? "Every calendar on this iPhone. NOCTIS reads the next two days to tell you what’s first. It can’t add, move or delete events."
                : "Every calendar on this iPhone, shown in the app. Once NOCTIS is linked, it reads the next two days too."
        }
    }

    private var glyphBox: some View {
        Glyph(name: .calendar, size: 22, color: Ink.accent)
            .frame(width: 44, height: 44)
            .background(Ink.accent.opacity(0.14), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    private var words: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text("Apple Calendar").noctis(.label).fixedSize(horizontal: false, vertical: true)
            Text(subtitle).noctis(.small, .secondary).fixedSize(horizontal: false, vertical: true)
        }
    }

    @ViewBuilder private var action: some View {
        switch status {
        case .on:
            SmallPill(title: "Disconnect", busy: busy) { confirmDisconnect = true }
        case .blocked:
            SmallPill(title: "Open Settings") {
                if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
            }
        case .off:
            SmallPill(title: "Connect", prominent: true, busy: busy) {
                busy = true
                Task {
                    await model.connectAppleCalendar()
                    busy = false
                }
            }
        }
    }

    var body: some View {
        Tile {
            VStack(alignment: .leading, spacing: 14) {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 14) {
                        glyphBox
                        words
                        Spacer(minLength: 8)
                        action
                    }
                    HStack(alignment: .top, spacing: 14) {
                        glyphBox
                        VStack(alignment: .leading, spacing: 12) {
                            words
                            action
                        }
                        Spacer(minLength: 0)
                    }
                }
                Text(why).noctis(.small, .secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
        .confirmationDialog("Disconnect Apple Calendar?", isPresented: $confirmDisconnect, titleVisibility: .visible) {
            Button("Disconnect", role: .destructive) {
                busy = true
                Task {
                    await model.disconnectAppleCalendar()
                    busy = false
                }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("The app stops reading it, and NOCTIS drops the events it had. Your calendar isn’t changed.")
        }
    }
}
