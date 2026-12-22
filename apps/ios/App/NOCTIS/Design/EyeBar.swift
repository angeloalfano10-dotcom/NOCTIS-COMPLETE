import SwiftUI
import NoctisCore

/// The bar at the bottom of the app. NOCTIS's own little screen sits on the page you are on: its eyes look where they are
/// going as it slides across, and blink when they get there. Tap a page, or slide a finger along the bar.
struct EyeBar: View {
    @Binding var tab: MainTab
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var opaque
    /// Where the finger is along the bar while it slides, 0 to 1.
    @State private var finger: CGFloat?
    /// Where the eyes look, -1 to 1, and how open they are.
    @State private var glance: CGFloat = 0
    @State private var lid: CGFloat = 1
    @State private var stretch: CGFloat = 0
    @State private var life: Task<Void, Never>?

    struct Page: Identifiable {
        let tab: MainTab
        let title: String
        let symbol: String
        let id: String
    }

    static let pages = [
        Page(tab: .tonight, title: "Tonight", symbol: "moon.stars.fill", id: "tab.tonight"),
        Page(tab: .sleep, title: "Sleep", symbol: "bed.double.fill", id: "tab.sleep"),
        Page(tab: .device, title: "NOCTIS", symbol: "alarm.fill", id: "tab.device"),
    ]

    /// How much room a page leaves at its end so nothing hides behind the bar.
    static let room: CGFloat = 92
    private let height: CGFloat = 66

    private var index: Int { Self.pages.firstIndex { $0.tab == tab } ?? 0 }

    var body: some View {
        GeometryReader { geo in
            let cell = geo.size.width / CGFloat(Self.pages.count)
            let resting = cell * (CGFloat(index) + 0.5)
            let x = finger.map { min(max($0, cell * 0.5), geo.size.width - cell * 0.5) } ?? resting
            ZStack(alignment: .topLeading) {
                face
                    .position(x: x, y: 24)
                HStack(spacing: 0) {
                    ForEach(Array(Self.pages.enumerated()), id: \.element.id) { i, page in
                        let on = page.tab == tab
                        Button { choose(page.tab) } label: {
                            VStack(spacing: 5) {
                                Image(systemName: page.symbol)
                                    .font(.system(size: 19, weight: .medium))
                                    .foregroundStyle(.white.opacity(0.82))
                                    .scaleEffect(on ? 0.4 : 1)
                                    .opacity(on ? 0 : 1)
                                    .frame(height: 28)
                                Text(page.title)
                                    .font(.system(size: 11, weight: .semibold))
                                    .foregroundStyle(on ? Brand.dawn : .white.opacity(0.82))
                            }
                            .frame(width: cell, height: height)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(page.title)
                        .accessibilityIdentifier(page.id)
                        .accessibilityAddTraits(on ? [.isButton, .isSelected] : .isButton)
                        .accessibilityHint("Page \(i + 1) of \(Self.pages.count)")
                        .accessibilityShowsLargeContentViewer { Label(page.title, systemImage: page.symbol) }
                    }
                }
            }
            .contentShape(Rectangle())
            .simultaneousGesture(slide(cell: cell, width: geo.size.width))
        }
        .frame(height: height)
        .frame(maxWidth: 330)
        .padding(.horizontal, 6)
        .background { if opaque { Capsule().fill(Brand.card) } }
        .stageGlass(Capsule())
        .shadow(color: .black.opacity(0.35), radius: 20, y: 8)
        .padding(.horizontal, 24)
        .animation(Pace.state, value: tab)
        .onAppear { live() }
        .onDisappear { life?.cancel() }
        .onChange(of: tab) { old, new in travel(from: old, to: new) }
    }

    /// The little screen with two eyes on it.
    private var face: some View {
        RoundedRectangle(cornerRadius: 11, style: .continuous)
            .fill(Color.black)
            .overlay(RoundedRectangle(cornerRadius: 11, style: .continuous).strokeBorder(Brand.cream.opacity(0.9), lineWidth: 2))
            .overlay {
                HStack(spacing: 5) {
                    Capsule().fill(Brand.cream).frame(width: 6, height: max(1.5, 10 * lid))
                    Capsule().fill(Brand.cream).frame(width: 6, height: max(1.5, 10 * lid))
                }
                .offset(x: glance * 6)
            }
            .frame(width: 40, height: 33)
            .scaleEffect(x: 1 + 0.16 * stretch, y: 1 - 0.12 * stretch)
            .shadow(color: Brand.dawn.opacity(0.35), radius: 10)
            .accessibilityHidden(true)
    }

    private func slide(cell: CGFloat, width: CGFloat) -> some Gesture {
        DragGesture(minimumDistance: 8)
            .onChanged { value in
                let before = finger ?? value.startLocation.x
                withAnimation(reduceMotion ? nil : Animation.interactiveSpring(duration: 0.2)) {
                    finger = value.location.x
                    glance = min(max((value.location.x - before) / 5, -1), 1)
                }
                let over = min(max(Int(value.location.x / cell), 0), Self.pages.count - 1)
                if Self.pages[over].tab != tab { choose(Self.pages[over].tab) }
            }
            .onEnded { _ in
                withAnimation(reduceMotion ? nil : Pace.settle) { finger = nil; glance = 0 }
                Haptics.land()
            }
    }

    private func choose(_ next: MainTab) {
        guard next != tab else {
            // Tapping the page you are on: NOCTIS winks at you.
            Haptics.selection()
            blink()
            return
        }
        Haptics.selection()
        withAnimation(reduceMotion ? nil : Pace.settle) { tab = next }
    }

    private func travel(from old: MainTab, to new: MainTab) {
        guard !reduceMotion, finger == nil else { return }
        let a = Self.pages.firstIndex { $0.tab == old } ?? 0, b = Self.pages.firstIndex { $0.tab == new } ?? 0
        withAnimation(Pace.instant) { glance = b > a ? 1 : -1; stretch = 1 }
        Task {
            try? await Task.sleep(for: .milliseconds(240))
            withAnimation(Pace.touch) { glance = 0; stretch = 0 }
            blink()
        }
    }

    private func blink() {
        guard !reduceMotion else { return }
        withAnimation(.easeIn(duration: 0.07)) { lid = 0.1 }
        withAnimation(.easeOut(duration: 0.13).delay(0.09)) { lid = 1 }
    }

    /// Left alone, it blinks now and then.
    private func live() {
        life?.cancel()
        #if DEBUG
        if Demo.scenario != nil && !Demo.live { return }
        #endif
        life = Task {
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(Double.random(in: 3.5...8)))
                if !Task.isCancelled { blink() }
            }
        }
    }
}

/// How much room the page leaves for the bar: set on the main pages, nothing on sheets and the night screen.
private struct BarRoomKey: EnvironmentKey { static let defaultValue: CGFloat = 0 }

extension EnvironmentValues {
    var barRoom: CGFloat {
        get { self[BarRoomKey.self] }
        set { self[BarRoomKey.self] = newValue }
    }
}

/// Ends a page's scrolling clear of the bar, and lets what passes behind it fade into the night.
private struct BarRoom: ViewModifier {
    @Environment(\.barRoom) private var room

    func body(content: Content) -> some View {
        content
            .contentMargins(.bottom, room, for: .scrollContent)
            .overlay(alignment: .bottom) {
                if room > 0 {
                    // The stack fills the page down to the glass, so the fade ends at the edge of the phone.
                    VStack(spacing: 0) {
                        Spacer(minLength: 0)
                        LinearGradient(stops: [.init(color: Brand.night.opacity(0), location: 0), .init(color: Brand.night.opacity(0.72), location: 0.5),
                                               .init(color: Brand.night.opacity(0.94), location: 1)], startPoint: .top, endPoint: .bottom)
                            .frame(height: 170)
                    }
                    .ignoresSafeArea(edges: .bottom)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
                }
            }
    }
}

extension View {
    func leavesRoomForBar() -> some View { modifier(BarRoom()) }
}
