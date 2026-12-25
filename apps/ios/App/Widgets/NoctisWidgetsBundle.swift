import SwiftUI
import WidgetKit

@main
struct NoctisWidgetsBundle: WidgetBundle {
    var body: some Widget {
        NoctisTonightWidget()
        NoctisWeatherWidget()
        NoctisLastNightWidget()
        if #available(iOS 18.0, *) {
            StartSleepControl()
        }
    }
}

@available(iOS 18.0, *)
struct StartSleepControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: "tech.offhours.noctis.start-sleep") {
            ControlWidgetButton(action: StartSleepIntent()) {
                Label("Start sleep", systemImage: "moon.zzz.fill")
            }
        }
        .displayName("Start sleep")
        .description("Opens NOCTIS and starts tonight’s sleep.")
    }
}
