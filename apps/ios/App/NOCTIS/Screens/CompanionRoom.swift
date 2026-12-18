import SwiftUI
import WebKit
import NoctisCore

struct CompanionRoom: UIViewRepresentable {
    let page: String
    @Environment(AppModel.self) private var model
    @Environment(SleepSession.self) private var sleep
    @Environment(\.preview) private var preview
    @Environment(\.dismiss) private var dismiss
    @Environment(\.noctisActions) private var actions

    @MainActor final class Handler: NSObject, WKScriptMessageHandler {
        var receive: (String) -> Void = { _ in }
        func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
            if message.frameInfo.isMainFrame, let text = message.body as? String { receive(text) }
        }
    }

    func makeCoordinator() -> Handler { Handler() }

    func makeUIView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        config.userContentController.add(context.coordinator, name: "room")
        let view = WKWebView(frame: .zero, configuration: config)
        view.isOpaque = false
        view.backgroundColor = .black
        let now = Date()
        let next = model.nextDisplayedAlarm(at: now)
        let sample = preview.isOn || sleep.book.showsSamples
        let owner = model.link?.linkedAt
        context.coordinator.receive = { message in
            guard owner == model.link?.linkedAt else { dismiss(); return }
            switch message {
            case "close": dismiss()
            case "refresh": model.refresh(force: true); dismiss()
            case "alarm":
                dismiss()
                actions.editAlarm(model.nextDisplayedAlarm(at: Date())?.alarm)
            default:
                if message.hasPrefix("draft"), let minutes = Int(message.dropFirst(5)),
                   (0..<1440).contains(minutes), var alarm = next?.alarm,
                   model.nextDisplayedAlarm(at: Date())?.alarm == alarm, !model.isSavingAlarms {
                    alarm.hour = minutes / 60
                    alarm.minute = minutes % 60
                    dismiss()
                    actions.editAlarm(alarm)
                }
                if message.hasPrefix("save:"), !sample, message.utf8.count < 64000 {
                    model.saveRoom(String(message.dropFirst(5)))
                }
                if message.hasPrefix("mood:"), !sample, let raw = Int(message.dropFirst(5)),
                   let feeling = MorningFeeling(rawValue: raw), let last = sleep.book.latest,
                   Calendar.current.isDateInToday(last.end) {
                    Feelings.shared.set(feeling, for: last.id)
                }
                if message.hasPrefix("light:"), let value = Int(message.dropFirst(6)), !sample {
                    Task { await model.setClockControl(.brightness, to: value) }
                }
            }
        }
        func ms(_ date: Date) -> Double { date.timeIntervalSince1970 * 1000 }
        let history: [[Any]] = sleep.book.nights.prefix(42).filter { sample || !$0.sample }.map { night in
            let readings: [[Any]] = night.epochs.map { epoch in
                [ms(epoch.start), epoch.level, epoch.movements, epoch.sounds.map(\.title)]
            }
            return [ms(night.start), ms(night.end), readings]
        }
        var data: [String: Any] = ["page": page, "tracking": sleep.isTracking, "preview": sample, "history": history,
            "state": String(describing: model.reach), "pending": model.isSavingAlarms]
        data["alarm"] = next.map { ms($0.at) }
        data["receipt"] = model.alarmsConfirmedAt.map(ms)
        data["name"] = model.name
        data["personality"] = model.local.ai.personality.rawValue
        data["south"] = (model.local.place?.lat ?? 0) < 0
        data["rain"] = model.morning?.rainChance
        data["forecast"] = model.morning?.words
        data["condition"] = model.current?.condition.rawValue
        data["rise"] = model.current?.sunrise.map(ms)
        data["set"] = model.current?.sunset.map(ms)
        data["event"] = model.events?.filter { !$0.allDay && $0.date == Words.tomorrowKey(from: now) }.map(\.time).min()
        if !sample {
            data["saved"] = model.local.roomPreferences
            data["ratings"] = sleep.book.nights.prefix(42).compactMap { night -> [Double]? in
                guard let rating = Feelings.shared.byNight[night.id] else { return nil }
                return [ms(night.end), Double(rating.rawValue)]
            }
        }
        if model.reach == .online && model.remote?.boardOffline == false && !sample {
            data["brightness"] = model.remote?.brightness
            data["volume"] = model.remote?.speakerVolume
        }
        if let file = Bundle.main.url(forResource: "room", withExtension: "html"),
           let html = try? String(contentsOf: file, encoding: .utf8),
           let json = try? JSONSerialization.data(withJSONObject: data) {
            let input = String(decoding: json, as: UTF8.self).replacingOccurrences(of: "<", with: "\\u003c")
            view.loadHTMLString(html.replacingOccurrences(of: "/*DATA*/null", with: input), baseURL: nil)
        } else {
            view.loadHTMLString("<body style='background:black;color:white'>Room unavailable. Swipe down to close.</body>", baseURL: nil)
        }
        return view
    }

    func updateUIView(_ view: WKWebView, context: Context) {
        let linked = model.reach == .online && model.remote?.boardOffline == false
        let value = linked && !preview.isOn && !sleep.book.showsSamples ? model.remote?.brightness : nil
        let argument = value.map { String($0) } ?? "null"
        view.evaluateJavaScript("window.receiveBrightness?.(\(argument))", completionHandler: nil)
    }
}
