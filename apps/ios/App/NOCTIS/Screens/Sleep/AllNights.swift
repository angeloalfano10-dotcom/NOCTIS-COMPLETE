import SwiftUI
import UniformTypeIdentifiers
import NoctisCore

/// Every night as a range of its own, one behind the other. Swipe to fly over them.
struct AllNights: View {
    @Environment(\.noctisNow) private var adjustNow
    @State private var desk = SleepDesk.shared
    @State private var front = 0
    @State private var moved = false
    @State private var printing = false
    @State private var solid: Solid?

    private var nights: [ReadNight] { desk.insights.nights }
    private var night: ReadNight? { nights.indices.contains(front) ? nights[front] : nil }

    var body: some View {
        ZStack(alignment: .top) {
            GlidePad(moved: { moved = true })
                .ignoresSafeArea()
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("Move along your nights")
                .accessibilityValue(title)
                .accessibilityAdjustableAction { World.shared.ranges.nudge($0 == .increment ? 1 : -1) }
            ClockWords(label: title, caption: caption)
                .frame(maxHeight: .infinity, alignment: .top)
                .ignoresSafeArea()
                .allowsHitTesting(false)
            VStack(spacing: 0) {
                HStack {
                    GlassButton(symbol: "chevron.left", label: "Back") { close() }
                    Spacer()
                    Button { print() } label: {
                        Group { if printing { ProgressView().tint(.white) } else { Text("3D print").font(.headline) } }
                            .foregroundStyle(.white)
                            .padding(.horizontal, 18)
                            .frame(minWidth: 96, minHeight: 46)
                            .stageGlass(Capsule())
                    }
                    .buttonStyle(PressStyle(scale: 0.92))
                    .disabled(printing || night == nil)
                    .accessibilityLabel("Save this night for a 3D printer")
                }
                .padding(.top, 4)
                Spacer()
                Text("Swipe down to go back in time")
                    .font(.subheadline)
                    .foregroundStyle(.white.opacity(0.8))
                    .opacity(moved ? 0 : 1)
                    .animation(Pace.page, value: moved)
                    .padding(.bottom, 14)
                StageButton(title: "See this night") {
                    desk.chosen = night?.id
                    close()
                }
            }
            .padding(.horizontal, Metric.margin)
            .padding(.bottom, 10)
        }
        .onAppear { open() }
        .onDisappear { World.shared.ranges.onFront = nil }
        .sheet(item: $solid) { solid in
            ShareSheet(url: solid.url).presentationDetents([.medium, .large])
        }
        .accessibilityAction(.escape) { close() }
    }

    private var title: String { night.map { $0.night.title(now: adjustNow(Date())) } ?? "" }

    private var caption: String {
        guard let night else { return "" }
        guard night.estimate.isReadable else { return "in bed" }
        return "of sleep, \(sleepDuration(night.estimate.minutes(.deep) * 60)) of it deep, estimated"
    }

    private func open() {
        let ranges = World.shared.ranges
        front = nights.firstIndex { $0.id == desk.night?.id } ?? max(0, nights.count - 1)
        ranges.open(at: front)
        World.shared.faint.target = 1
        tell()
        ranges.onFront = { index in
            front = index
            tell()
        }
    }

    private func tell() {
        guard let night else { return }
        World.shared.show(length: (night.estimate.isReadable ? night.estimate.asleep : night.night.inBed / 60).rounded())
    }

    private func close() { desk.showsNights = false }

    private struct Solid: Identifiable {
        let id = UUID()
        let url: URL
    }

    private func print() {
        guard let night, !printing else { return }
        printing = true
        Task {
            let day = DeviceAlarm.dateKey(for: night.night.end, calendar: .current)
            let url = await Task.detached(priority: .userInitiated) { () -> URL? in
                let data = Terrain.night(stages: night.estimate.stages, slots: night.slots).stl()
                let url = FileManager.default.temporaryDirectory.appendingPathComponent("night-\(day).stl")
                return (try? data.write(to: url)) == nil ? nil : url
            }.value
            printing = false
            if let url { Haptics.success(); solid = Solid(url: url) } else { Haptics.warning() }
        }
    }
}

private struct ShareSheet: UIViewControllerRepresentable {
    let url: URL
    func makeUIViewController(context: Context) -> UIActivityViewController { UIActivityViewController(activityItems: [url], applicationActivities: nil) }
    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}

/// A finger over the ranges: down and right go back in time, up and left come forward.
private struct GlidePad: UIViewRepresentable {
    let moved: () -> Void

    func makeUIView(context: Context) -> Pad { Pad() }
    func updateUIView(_ view: Pad, context: Context) { view.moved = moved }

    final class Pad: UIView {
        var moved: () -> Void = {}
        private var last = CGPoint.zero, time = 0.0

        init() {
            super.init(frame: .zero)
            backgroundColor = .clear
            let pan = UIPanGestureRecognizer(target: self, action: #selector(pan(_:)))
            pan.maximumNumberOfTouches = 1
            addGestureRecognizer(pan)
        }

        required init?(coder: NSCoder) { fatalError("Made in code") }

        @objc private func pan(_ pan: UIPanGestureRecognizer) {
            let p = pan.location(in: self), now = CACurrentMediaTime(), ranges = World.shared.ranges
            switch pan.state {
            case .began:
                ranges.hold()
                moved()
                Haptics.selection()
            case .changed:
                ranges.drag(by: -Double((p.y - last.y) + (p.x - last.x)) / 84, dt: now - time)
            case .ended, .cancelled, .failed:
                ranges.letGo(stopped: now - time > 0.09)
                return
            default: break
            }
            last = p
            time = now
        }
    }
}
