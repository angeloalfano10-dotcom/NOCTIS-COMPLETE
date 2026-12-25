import NoctisCore
import SwiftUI
import UIKit
import WidgetKit
import XCTest
@testable import NOCTIS

/// Draws every widget, at every size, in the states an owner meets, and keeps a picture of each. The simulator has no way to
/// put a widget on its Home Screen from a test, so the same views are drawn in a window of the widget's size, over the same
/// pictures of the lake the app makes for them. Countdowns run from the real time, not the sample's.
@MainActor
final class WidgetShotTests: XCTestCase {
    private static let sizes: [(WidgetFamily, String, CGSize)] = [
        (.systemSmall, "small", CGSize(width: 170, height: 170)),
        (.systemMedium, "medium", CGSize(width: 364, height: 170)),
        (.systemLarge, "large", CGSize(width: 364, height: 382)),
        (.accessoryRectangular, "lock-rect", CGSize(width: 172, height: 76)),
        (.accessoryCircular, "lock-circle", CGSize(width: 76, height: 76)),
        (.accessoryInline, "lock-inline", CGSize(width: 257, height: 26)),
    ]

    func testWidgetPictures() async throws {
        let model = Demo.makeModel(.tonight), sleep = Demo.makeSleep(.tonight, model: model)
        model.start()
        await model.refreshAndWait(force: true)
        try await Task.sleep(for: .seconds(3))
        let now = Demo.clock
        let snapshot = model.nextAlarmSnapshot()
        SharedSnapshotStore.save(snapshot)
        // The pictures that ship with the widgets (App/Widgets/Fallback): an evening with no night behind it.
        WidgetPictures.shared.erase()
        for _ in 0..<60 where WidgetStore.picture(WidgetScene.hour(.large, 21)) == nil {
            _ = await WidgetPictures.shared.draw(night: nil, latitude: 34.68, longitude: 33.04, now: now)
            try await Task.sleep(for: .seconds(1))
        }
        for size in WidgetScene.Size.allCases {
            if let picture = WidgetStore.picture(WidgetScene.hour(size, 21)) {
                let attachment = XCTAttachment(data: try XCTUnwrap(picture.jpegData(compressionQuality: 0.82)), uniformTypeIdentifier: "public.jpeg")
                attachment.name = "stand-in-\(size.rawValue).jpg"
                attachment.lifetime = .keepAlways
                add(attachment)
            }
        }
        WidgetPictures.shared.erase()
        await WidgetPublisher.publish(model: model, sleep: sleep, now: now, pictures: true)
        // Someone else may have been drawing: ask again until the last picture is there.
        for _ in 0..<60 where WidgetStore.picture(WidgetScene.night(.large)) == nil || WidgetStore.picture(WidgetScene.hour(.large, 12)) == nil {
            try await Task.sleep(for: .seconds(1))
            await WidgetPublisher.publish(model: model, sleep: sleep, now: now, pictures: true)
        }
        XCTAssertNotNil(WidgetStore.picture(WidgetScene.hour(.small, 21)), "The app drew no lake for the widgets")
        XCTAssertNotNil(WidgetStore.picture(WidgetScene.night(.medium)), "The app drew no last night for the widgets")
        let board = try XCTUnwrap(WidgetStore.board(), "The app wrote nothing for the widgets")

        let calendar = Calendar.current
        // The next time the clock shows this hour.
        func later(_ hour: Int, _ minute: Int) -> Date {
            calendar.nextDate(after: now, matching: DateComponents(hour: hour, minute: minute), matchingPolicy: .nextTime) ?? now
        }
        for (name, date) in [("evening", now), ("night", later(2, 0)), ("morning", later(7, 30)), ("day", later(13, 0))] {
            let entry = StageEntry(date: date, board: board, snapshot: snapshot)
            for (family, size, points) in Self.sizes {
                try await keep("tonight-\(size)-\(name)", family, points, TonightWidgetView(entry: entry))
            }
            try await keep("weather-small-\(name)", .systemSmall, Self.sizes[0].2, WeatherWidgetView(entry: entry))
        }
        let evening = StageEntry(date: now, board: board, snapshot: snapshot)
        for (family, size, points) in Self.sizes {
            try await keep("lastnight-\(size)", family, points, LastNightWidgetView(entry: evening))
        }
        // A new owner: not linked yet, and nothing written.
        let empty = StageEntry(date: now, board: nil, snapshot: NextAlarmSnapshot())
        for (family, size, points) in Self.sizes {
            try await keep("tonight-\(size)-unlinked", family, points, TonightWidgetView(entry: empty))
            try await keep("lastnight-\(size)-empty", family, points, LastNightWidgetView(entry: empty))
        }
        try await keep("weather-small-empty", .systemSmall, Self.sizes[0].2, WeatherWidgetView(entry: empty))
        // What the widget gallery shows before the app has been opened.
        for (family, size, points) in Self.sizes.prefix(3) {
            try await keep("gallery-\(size)", family, points, TonightWidgetView(entry: .sample(at: now)))
        }
    }

    private func keep(_ name: String, _ family: WidgetFamily, _ size: CGSize, _ widget: some View) async throws {
        let lock = [.accessoryInline, .accessoryRectangular, .accessoryCircular].contains(family)
        let view = widget
            .environment(\.shotFamily, family)
            .environment(\.colorScheme, .dark)
            .foregroundStyle(.white)
            .frame(width: size.width, height: size.height)
            // A Lock Screen widget has no picture of its own: a plain wallpaper stands in.
            .background(lock ? Color(red: 0.13, green: 0.17, blue: 0.26) : Color.black)
            .clipShape(RoundedRectangle(cornerRadius: lock ? 0 : 24, style: .continuous))
            .ignoresSafeArea()
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        window.frame = CGRect(origin: CGPoint(x: 0, y: 100), size: size)
        window.windowLevel = .alert + 1
        let host = UIHostingController(rootView: view)
        host.safeAreaRegions = []
        host.view.backgroundColor = .black
        window.rootViewController = host
        window.isHidden = false
        try await Task.sleep(for: .milliseconds(250))
        let format = UIGraphicsImageRendererFormat()
        format.scale = 3
        let image = UIGraphicsImageRenderer(size: size, format: format).image { _ in
            _ = window.drawHierarchy(in: CGRect(origin: .zero, size: size), afterScreenUpdates: true)
        }
        window.isHidden = true
        let attachment = XCTAttachment(image: image)
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
