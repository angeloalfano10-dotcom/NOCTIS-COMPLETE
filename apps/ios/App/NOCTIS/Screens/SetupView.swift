import SwiftUI
import NoctisCore

struct SetupView: View {
    @Environment(AppModel.self) private var model
    @Binding var firstAlarm: Bool
    @State private var flow = LinkFlow()
    @FocusState private var focus: Bool

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                DeviceView(hopSignal: model.linked ? 1 : 0)
                    .frame(width: 112).frame(maxWidth: .infinity)
                if model.linked {
                    Text("Your clock is linked").font(.largeTitle.bold())
                    Text("An alarm is confirmed only when NOCTIS sends it back to this phone.")
                    if (model.alarms?.count ?? 0) >= DeviceAlarm.limit {
                        Text("All alarm slots are in use. Open NOCTIS to edit an existing alarm.")
                    } else if model.alarms != nil && model.reach == .online && model.remote?.boardOffline != true {
                        StageButton(title: "Set my first alarm") {
                            firstAlarm = true
                            model.finishSetup()
                        }
                    } else {
                        StageButton(title: "Check connection", busy: model.isRefreshing) { model.refresh(force: true) }
                    }
                } else {
                    LinkPanel(flow: flow, focus: $focus) {}
                    LinkButton(flow: flow)
                }
                Button("Not now") { model.finishSetup() }
                    .frame(maxWidth: .infinity, minHeight: 44).disabled(model.pairing == .working)
            }
            .padding(Metric.margin)
        }
        .scrollDismissesKeyboard(.interactively)
    }
}
