import SwiftUI
import UIKit
import NoctisCore

/// Apple Calendar: read on this iPhone, shown in the app, and the next two days sent to NOCTIS so it can say what's first.
/// NOCTIS can read these events but never change them. Works before NOCTIS is linked: the app shows them all the same.
struct AppleCalendarCard: View {
    @Environment(AppModel.self) private var model
    @Environment(\.openURL) private var openURL
    @Environment(\.noctisNow) private var adjustNow

    @State private var busy = false
    @State private var confirmDisconnect = false

    private enum Status { case off, on, blocked }

    private var status: Status {
        if model.appleCalendarOn { return .on }
        if model.appleCalendarAccess == .denied { return .blocked }
        return .off
    }

    private var lastSynced: Date? {
        if model.remote?.appleCalendarStale == true {
            return model.remote?.appleCalendarSyncedAt ?? model.local.appleCalendarSyncedAt
        }
        return model.local.appleCalendarSyncedAt ?? model.remote?.appleCalendarSyncedAt
    }

    private func isStale(now: Date) -> Bool {
        guard status == .on, model.linked else { return false }
        if model.remote?.appleCalendarStale == true { return true }
        guard let synced = lastSynced else { return false }
        return now.timeIntervalSince(synced) > 24 * 3600
    }

    private func subtitle(now: Date) -> String {
        switch status {
        case .on:
            if let synced = lastSynced {
                return "Last synced \(Words.ago(synced, now: now))"
            }
            return "Connected, read only"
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
        let now = adjustNow(Date())
        Tile {
            VStack(alignment: .leading, spacing: 14) {
                ConnectionHeader(glyph: .calendar, title: "Apple Calendar", subtitle: subtitle(now: now), linked: model.appleCalendarOn) { action }
                if isStale(now: now) {
                    VStack(alignment: .leading, spacing: 8) {
                        Notice(text: "Events on NOCTIS haven’t synced in over a day. Refresh so your morning briefing stays current.", kind: .info)
                        SmallPill(title: "Sync now", busy: model.isRefreshing) { model.refresh(force: true) }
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
