import SwiftUI
import NoctisCore

/// A short line that drops out of the top of the screen, black like the Dynamic Island it seems to come from, and leaves by
/// itself: "Saved", "NOCTIS linked". A tick draws itself when the line says something is done; otherwise two small eyes look
/// at you, so a line that asks for attention never wears a tick.
struct Island: View {
    let text: String
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var drawn: CGFloat = 0

    private var shape: RoundedRectangle { RoundedRectangle(cornerRadius: 25, style: .continuous) }

    var body: some View {
        HStack(spacing: 11) {
            mark.frame(width: 18, height: 14)
            Text(text)
                .font(.subheadline.weight(.medium))
                .foregroundStyle(.white)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.leading, 18)
        .padding(.trailing, 21)
        .padding(.vertical, 12)
        .frame(minHeight: 48)
        .background(Color.black, in: shape)
        .overlay(shape.strokeBorder(Color.white.opacity(0.14), lineWidth: 0.75))
        .shadow(color: .black.opacity(0.45), radius: 18, y: 8)
        .padding(.horizontal, Metric.margin)
        .accessibilityElement(children: .combine)
        .onAppear {
            withAnimation(reduceMotion ? nil : .easeOut(duration: 0.34).delay(0.3)) { drawn = 1 }
        }
    }

    @ViewBuilder private var mark: some View {
        if Self.confirms(text) {
            DrawnTick(drawn: drawn)
                .stroke(Brand.dawn, style: StrokeStyle(lineWidth: 2.4, lineCap: .round, lineJoin: .round))
                .frame(width: 15, height: 11)
                .accessibilityHidden(true)
        } else {
            EyeDots(color: Brand.cream, dot: 6)
        }
    }

    private static let done: Set<String> = [
        Say.settingsSaved, Say.savedOnPhone, Say.peopleUpdated, Say.linked, Say.appleCalendarOn, Say.alarmsSaved,
        Say.alarmsLanded, Say.waitingCancelled, Say.waitingCancelledCheck,
        "Next alarm skipped on NOCTIS", "Skipped alarm restored on NOCTIS", "Sleep history erased", "Confirmation email sent",
    ]

    /// Whether the line reports something that has happened. Anything not known here gets the eyes.
    static func confirms(_ text: String) -> Bool {
        done.contains(text) || text.hasSuffix(" connected") || text.hasSuffix(" voice. It starts next conversation")
            || text.hasPrefix("Weather for ") || text.hasPrefix("Link sent to ")
            || [" alarm deleted", " alarm is off", " alarm is still off", " alarm skipped once", " rings as usual again"]
                .contains { text.hasSuffix($0) }
    }
}

/// How the line comes and goes: small and tight against the top edge, then out to its full width.
private struct IslandDrop: ViewModifier {
    let away: Bool

    func body(content: Content) -> some View {
        content
            .scaleEffect(x: away ? 0.36 : 1, y: away ? 0.6 : 1, anchor: .top)
            .offset(y: away ? -58 : 0)
            .opacity(away ? 0 : 1)
    }
}

/// Which toast VoiceOver has been told about, so a sheet over the app (which applies the layer too) doesn't say it twice.
@MainActor
private enum Announced {
    static var count = 0
}

/// Shows what the model wants said, above everything else on the screen it is applied to. Sheets cover the root of the app,
/// so each sheet applies it too.
private struct ToastLayer: ViewModifier {
    @Environment(AppModel.self) private var model
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var drop: AnyTransition {
        reduceMotion ? .opacity : .modifier(active: IslandDrop(away: true), identity: IslandDrop(away: false))
    }

    func body(content: Content) -> some View {
        content
            .overlay(alignment: .top) {
                ZStack {
                    if let text = model.toast {
                        Island(text: text)
                            .id(model.toastCount)
                            // Tapped or flicked up, it goes.
                            .onTapGesture { model.dismissToast() }
                            .gesture(DragGesture(minimumDistance: 8).onEnded { value in
                                if value.translation.height < 0 { model.dismissToast() }
                            })
                            .transition(drop)
                    }
                }
                .padding(.top, 6)
                .animation(reduceMotion ? Pace.state : Pace.settle, value: model.toastCount)
                .animation(Pace.page, value: model.toast == nil)
            }
            .onChange(of: model.toastCount) { _, count in
                guard Announced.count != count, let text = model.toast else { return }
                Announced.count = count
                AccessibilityNotification.Announcement(text).post()
                Task {
                    try? await Task.sleep(for: .milliseconds(260))
                    Haptics.land()
                }
            }
    }
}

extension View {
    func toasts() -> some View { modifier(ToastLayer()) }
}
