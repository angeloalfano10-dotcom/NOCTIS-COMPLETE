import SwiftUI
import NoctisCore

/// The software NOCTIS runs: which version, what is happening to it, and the update when there is one.
struct SoftwarePage: View {
    @Environment(AppModel.self) private var model
    @Environment(\.scenePhase) private var scenePhase
    @State private var rings = 0
    @State private var checking = false
    @State private var justChecked = false

    private var watching: [String] {
        [model.firmware?.phase.rawValue ?? "", scenePhase == .active ? "active" : "inactive"]
    }

    var body: some View {
        TabPage(title: "Software updates", pushed: true) {
            PageIntro("NOCTIS downloads updates over Wi-Fi. You don’t need to keep this app open.").arrives(0)
            VStack(alignment: .leading, spacing: 14) {
                if let fw = model.firmware { known(fw) } else { unknown }
            }
            .animation(Pace.page, value: model.firmware)
            .arrives(1)
        }
        .task(id: watching) {
            guard scenePhase == .active, model.firmware?.following == true else { return }
            await model.refreshSoftwareStatus(reportError: false)
            await model.followSoftware()
        }
        .onChange(of: model.firmware?.confirmedInstall) { old, now in
            // Only when NOCTIS itself has checked the new version and said so.
            guard old == false, now == true else { return }
            rings += 1
            Haptics.success()
        }
    }

    // MARK: A clock that reports its software

    @ViewBuilder private func known(_ fw: Firmware) -> some View {
        Tile(padding: 0) {
            VStack(spacing: 0) {
                VersionCard(fw: fw)
                    .overlay(alignment: .topTrailing) { LampRings(trigger: rings).frame(width: 150, height: 150) }
                if !fw.needsCable && fw.phase != .unknown {
                    Hairline().padding(.leading, Metric.cardPadding)
                    automatic(fw)
                }
            }
        }
        if !model.canReachFirmware {
            Notice(text: "Showing the last reported status. Try again when NOCTIS can be reached.")
        } else if fw.working || fw.phase == .queued {
            Notice(text: "You can close the app. Keep NOCTIS plugged in.")
        }
        update(fw)
        if let note = model.updateNote { Notice(text: note) }
        if !fw.following && !fw.needsCable && fw.phase != .unknown && model.canReachFirmware {
            SmallPill(title: "Check for updates", busy: model.isUpdating) {
                Task { await model.checkForUpdate() }
            }
            .disabled(model.isUpdating)
            .accessibilityIdentifier("checkSoftwareUpdate")
        } else {
            refresh
        }
    }

    private func automatic(_ fw: Firmware) -> some View {
        Toggle("Automatic updates", isOn: Binding(get: { fw.automatic },
                                                  set: { on in
                                                      Haptics.selection()
                                                      Task { await model.setAutomaticUpdates(on) }
                                                  }))
            .tint(Ink.accent)
            .padding(.vertical, 12)
            .padding(.horizontal, Metric.cardPadding)
            .disabled(!model.canReachFirmware || model.isUpdating || fw.working)
            .accessibilityIdentifier("automaticSoftwareUpdates")
    }

    /// The new version and the button for it, or the way to take a waiting one back.
    @ViewBuilder private func update(_ fw: Firmware) -> some View {
        if let latest = fw.latest, fw.updateReady {
            if !fw.notes.isEmpty { Notice(text: fw.notes) }
            if let why = fw.blockedBecause {
                Notice(text: fw.canQueue ? "The clock will wait: \(why)" : "Not now: \(why)")
            }
            StageButton(title: fw.canQueue ? "Update when safe" : "Install \(latest)", busy: model.isUpdating) {
                Task { await model.installUpdate(version: latest) }
            }
            .padding(.horizontal, -12)
            .disabled(!model.canReachFirmware || model.isUpdating || !fw.canInstall)
            .accessibilityIdentifier("installSoftwareUpdate")
            .accessibilityHint("Requests version \(latest). NOCTIS checks for a safe time.")
        }
        if let target = fw.cancellableVersion {
            SmallPill(title: "Cancel queued update", busy: model.isUpdating) {
                Task { await model.cancelUpdate(version: target) }
            }
            .disabled(!model.canReachFirmware || model.isUpdating)
            .accessibilityIdentifier("cancelSoftwareUpdate")
        }
    }

    // MARK: A clock that doesn't

    @ViewBuilder private var unknown: some View {
        Notice(text: model.clockAnswers ? Say.updatesNotYet : "Connect NOCTIS to Wi-Fi to see its software.")
        if let note = model.updateNote { Notice(text: note) }
        refresh
    }

    private var refresh: some View {
        VStack(alignment: .leading, spacing: 8) {
            SmallPill(title: model.canReachFirmware ? "Check again" : "Try again", busy: checking) {
                guard !checking else { return }
                checking = true
                justChecked = false
                Task {
                    await model.refreshSoftwareStatus()
                    checking = false
                    justChecked = model.canReachFirmware && model.updateNote == nil
                    if justChecked { Haptics.success() }
                }
            }
            .disabled(model.isUpdating || checking)
            .accessibilityIdentifier("refreshSoftwareStatus")
            if justChecked { Text("Checked just now").noctis(.small, .secondary) }
        }
    }
}

/// The version in big numbers, or how far an install has come, and a line that says how things are.
private struct VersionCard: View {
    let fw: Firmware

    private var label: String {
        switch fw.phase {
        case .trial: return "Checking new software"
        case .installing: return "Installing"
        default: return "Version"
        }
    }

    /// The number the card is about. While a new version is on trial there is none: it isn't certain yet which one stays.
    private var number: String? {
        switch fw.phase {
        case .trial: return nil
        case .installing: return fw.percent.map { "\($0)%" }
        default: return fw.version
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            words
            if fw.phase == .installing, let progress = fw.percent { InstallBar(percent: progress) }
        }
        .padding(Metric.cardPadding)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var words: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(label).noctis(.eyebrow, .secondary)
            if let number {
                Text(number)
                    .font(.system(size: 48, weight: .light))
                    .monospacedDigit()
                    .foregroundStyle(Ink.primary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.5)
                    .contentTransition(.numericText())
            } else {
                EyesLoader(width: 72, color: Brand.cream).padding(.vertical, 8)
            }
            Text(fw.statusText)
                .noctis(.small, fw.updateReady ? .accent : .secondary)
                .fixedSize(horizontal: false, vertical: true)
                .contentTransition(.opacity)
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("softwareStatus")
    }
}

/// How far the install has come: a thin line of lamplight.
private struct InstallBar: View {
    let percent: Int

    var body: some View {
        GeometryReader { geo in
            Capsule().fill(Ink.fill)
                .overlay(alignment: .leading) {
                    Capsule()
                        .fill(LinearGradient(colors: [Brand.amber, Brand.dawn], startPoint: .leading, endPoint: .trailing))
                        .frame(width: max(6, geo.size.width * CGFloat(percent) / 100))
                        .shadow(color: Brand.amber.opacity(0.5), radius: 6)
                }
        }
        .frame(height: 6)
        .animation(Pace.settle, value: percent)
        .accessibilityElement()
        .accessibilityLabel("Software install progress")
        .accessibilityValue("\(percent) percent")
    }
}
