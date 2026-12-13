import SleepGuardCore
import SwiftUI

/// 設定 → 裝置 → 呼吸器 → 某一台：名字、響警報／只記錄、警報聲、上傳、忘記。
/// 每台各自設定；可以同時好幾台都響警報。
struct CpapMachineView: View {
    @Bindable var model: AppModel
    let id: String

    @State private var machine: CpapMachine?
    @Environment(\.dismiss) private var dismiss

    private var store: CpapPairingStore { model.env.cpapStore }

    var body: some View {
        Form {
            if let m = machine {
                Section {
                    TextField("名字（例如：兒子）", text: Binding(
                        get: { m.name },
                        set: { v in change { $0.rename(id, to: v) } }))
                        .accessibilityIdentifier("cpapMachineName")
                    LabeledContent("藍牙名稱", value: m.bleName)
                    if store.credentials(for: id) == nil, !model.env.isUITest {
                        Text("配對資料不見了：請回上一頁「新增呼吸器」重新配對這台").foregroundStyle(.orange)
                    }
                }
                CpapReportSection(record: model.cpapReports[id], now: model.env.clock.now())
                SourceAlarmSection(
                    alarm: Binding(
                        get: { m.alarm(defaults: model.settings) },
                        set: { a in change {
                            $0.setAlarms(id, on: a.alarms)
                            $0.setSounds(id, urgent: a.urgentSound, warning: a.warningSound)
                        } }),
                    toggleID: "machineAlarmToggle", urgentID: "machineUrgentSound", warningID: "machineWarningSound",
                    footer: "緊急：面罩大量漏氣、停止送氣；注意：藍牙斷線、時間到了還沒開始治療。警報畫面會寫出是「\(m.name)」。",
                    preview: model.previewSound)
                Section {
                    Toggle("上傳到雲端", isOn: Binding(
                        get: { m.upload },
                        set: { v in change { $0.setUpload(id, on: v) } }))
                        .accessibilityIdentifier("cpapMachineUpload")
                } footer: {
                    Text("這台的數值存成自己的一份紀錄（紀錄頁可切換看）；關掉上傳就只留在手機。")
                }
                Section {
                    Button("忘記這台（只清手機上的配對資料）", role: .destructive) {
                        store.forget(id)
                        dismiss()
                    }
                }
            }
        }
        .disabled(model.isMonitoring)
        .navigationTitle(machine?.name ?? "呼吸器")
        .onAppear { machine = store.machines.machine(id) }
    }

    private func change(_ f: (inout CpapMachines) -> Void) {
        store.update(f)
        machine = store.machines.machine(id)
    }
}
