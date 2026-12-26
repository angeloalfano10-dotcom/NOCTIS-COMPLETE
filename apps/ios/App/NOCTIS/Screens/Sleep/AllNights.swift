import SwiftUI
import UniformTypeIdentifiers
import NoctisCore

/// Every night as a range of its own, one behind the other. Swipe to fly over them.
struct AllNights: View {
    @Environment(\.noctisNow) private var adjustNow
    @State private var desk = SleepDesk.shared
    @State private var front = 0
    @State private var moved = false
    @State private var making = false
    @State private var shared: Shared?
    @State private var failed = false
    @State private var showsList = false

    private var nights: [ReadNight] { desk.flyover }
    private var night: ReadNight? { nights.indices.contains(front) ? nights[front] : nil }

    var body: some View {
        ZStack(alignment: .top) {
            GlidePad(moved: { moved = true })
                .ignoresSafeArea()
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("Move along your nights")
                .accessibilityValue(spoken)
                .accessibilityAdjustableAction { World.shared.ranges.nudge($0 == .increment ? 1 : -1) }
            ClockWords(label: title, caption: caption)
                .frame(maxHeight: .infinity, alignment: .top)
                .ignoresSafeArea()
                .allowsHitTesting(false)
            VStack(spacing: 0) {
                HStack {
                    GlassButton(symbol: "chevron.left", label: "Back") { close() }
                    Spacer()
                    Button { showsList = true } label: { capsule(Text("List")) }
                        .buttonStyle(PressStyle(scale: 0.92))
                        .accessibilityLabel("All nights as a list")
                    Menu {
                        Button { sharePicture() } label: {
                            Text("Share a picture")
                            Text("This night as an image")
                        }
                        Button { shareSolid() } label: {
                            Text("3D print file")
                            Text("Print this night as a small mountain")
                        }
                    } label: {
                        capsule(Group { if making { ProgressView().tint(.white) } else { Text("Share") } })
                    }
                    .disabled(making || night == nil)
                }
                .padding(.top, 4)
                if failed {
                    Text("Couldn’t make the file. Free some space on this phone and try again.")
                        .font(.subheadline).foregroundStyle(.white).multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.top, 8)
                }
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
        .sheet(item: $shared) { item in
            ShareSheet(url: item.url).presentationDetents([.medium, .large])
        }
        .sheet(isPresented: $showsList) {
            NightList { id in
                desk.chosen = id
                showsList = false
                close()
            }
        }
        .accessibilityAction(.escape) { close() }
    }

    private func capsule(_ content: some View) -> some View {
        content
            .font(.headline)
            .foregroundStyle(.white)
            .padding(.horizontal, 16)
            .frame(minWidth: 72, minHeight: 46)
            .stageGlass(Capsule())
    }

    private var title: String { night.map { $0.night.title(now: adjustNow(Date())) } ?? "" }

    private var caption: String {
        guard let night else { return "" }
        guard night.estimate.isReadable else { return "in bed" }
        return "of sleep, \(sleepDuration(night.estimate.minutes(.deep) * 60)) of it deep, estimated"
    }

    private var spoken: String {
        guard let night else { return "" }
        let length = sleepDuration(night.estimate.isReadable ? night.estimate.asleep * 60 : night.night.inBed)
        return "\(title), \(length) \(caption)"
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

    private struct Shared: Identifiable {
        let id = UUID()
        let url: URL
    }

    private func shareSolid() {
        guard let night, !making else { return }
        making = true
        failed = false
        Task {
            let day = DeviceAlarm.dateKey(for: night.night.end, calendar: .current)
            let url = await Task.detached(priority: .userInitiated) { () -> URL? in
                let data = Terrain.night(stages: night.estimate.stages, slots: night.slots).stl()
                let url = FileManager.default.temporaryDirectory.appendingPathComponent("night-\(day).stl")
                return (try? data.write(to: url)) == nil ? nil : url
            }.value
            making = false
            finish(url)
        }
    }

    private func sharePicture() {
        guard let night, !making else { return }
        failed = false
        let card = NightPicture(night: night, title: night.night.end.formatted(.dateTime.weekday(.wide).day().month(.wide)),
                                headline: desk.insights.reading(of: night).headline)
        let renderer = ImageRenderer(content: card)
        renderer.scale = 3
        let day = DeviceAlarm.dateKey(for: night.night.end, calendar: .current)
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("night-\(day).png")
        let written = renderer.uiImage?.pngData().map { (try? $0.write(to: url)) != nil } ?? false
        finish(written ? url : nil)
    }

    private func finish(_ url: URL?) {
        if let url { Haptics.success(); shared = Shared(url: url) } else { Haptics.warning(); failed = true }
    }
}

/// One night as a picture to send: the date, how long, and the night's colours.
private struct NightPicture: View {
    let night: ReadNight
    let title: String
    let headline: String

    var body: some View {
        let readable = night.estimate.isReadable
        VStack(alignment: .leading, spacing: 12) {
            Text(title).font(.system(size: 17, weight: .medium))
            Text(sleepDuration(readable ? night.estimate.asleep * 60 : night.night.inBed))
                .font(.system(size: 52, weight: .light))
            Text(readable ? "\(headline). Estimated from room sound." : "In bed. Not enough to read.")
                .font(.system(size: 15))
            Canvas { g, size in
                let n = CGFloat(max(1, night.slots.count))
                for run in night.estimate.runs {
                    guard readable, let stage = run.stage else { continue }
                    let x = CGFloat(run.slots.lowerBound) / n * size.width
                    let w = max(1, CGFloat(run.slots.count) / n * size.width + 0.5)
                    g.fill(Path(CGRect(x: x, y: 0, width: w, height: size.height)), with: .color(SleepInk.color(stage)))
                }
            }
            .frame(height: 56)
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            Text("NOCTIS").font(.system(size: 13, weight: .semibold)).kerning(2)
        }
        .foregroundStyle(.white)
        .padding(24)
        .frame(width: 360, alignment: .leading)
        .background(Color.black)
    }
}

/// Every night on the phone, newest first. Tap one to open it.
private struct NightList: View {
    let choose: (UUID) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var desk = SleepDesk.shared

    var body: some View {
        NavigationStack {
            List {
                Section {
                    ForEach(desk.insights.nights.reversed()) { night in
                        Button { choose(night.id) } label: { row(night) }
                    }
                } footer: {
                    Text("Nights are kept on this phone only, the newest 90. A new phone starts empty.")
                        .foregroundStyle(Ink.secondary)
                }
            }
            .navigationTitle("Your nights")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
        .tint(Ink.accent)
        .preferredColorScheme(.dark)
    }

    private func row(_ night: ReadNight) -> some View {
        let readable = night.estimate.isReadable
        return HStack(alignment: .firstTextBaseline, spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text(night.night.end.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated)))
                    .font(.headline)
                Text(desk.insights.reading(of: night).headline).font(.subheadline).foregroundStyle(Ink.secondary)
            }
            Spacer(minLength: 8)
            Text(sleepDuration(readable ? night.estimate.asleep * 60 : night.night.inBed))
                .font(.headline).monospacedDigit()
        }
        .foregroundStyle(Ink.primary)
        .accessibilityElement(children: .combine)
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
