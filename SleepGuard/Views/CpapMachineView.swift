import SleepGuardCore
import SwiftUI

/// 設定 → 裝置 → 呼吸器 → 某一台：名字、連線方式（手機藍牙／家裡電腦）、響警報／只記錄、警報聲、上傳、忘記。
/// 每台各自設定；可以同時好幾台都響警報。
struct CpapMachineView: View {
    @Bindable var model: AppModel
    let id: String

    @State private var machine: CpapMachine?
    @State private var confirmPhone = false
    @State private var hubChoices: [HubMachineChoice] = []
    @State private var hubChoicesNote = "讀取家裡電腦的清單中…"
    @Environment(\.dismiss) private var dismiss

    private var store: CpapPairingStore { model.env.cpapStore }

    var body: some View {
        Form {
            if model.isMonitoring {
                Text("監控中不能修改。要改請先回監控頁按「停止監控」；只是要關警報聲，按監控頁的「警報聲」就好。")
                    .foregroundStyle(.orange)
                    .accessibilityIdentifier("cpapMachineLocked")
            }
            // 只停用設定項目，不停用 Form：整個 Form 停用會連往下滑都不行（看不到警報設定與前一晚報告）。
            Group {
            if let m = machine {
                Section {
                    TextField("名字（例如：兒子）", text: Binding(
                        get: { m.name },
                        set: { v in change { $0.rename(id, to: v) } }))
                        .accessibilityIdentifier("cpapMachineName")
                    LabeledContent("藍牙名稱", value: m.bleName)
                    if m.link == .phone, store.credentials(for: id) == nil, !model.env.isUITest {
                        Text("配對資料不見了：請回上一頁「新增呼吸器」重新配對這台").foregroundStyle(.orange)
                    }
                }
                Section {
                    Toggle("由家裡電腦連線", isOn: Binding(
                        get: { m.link == .hub },
                        set: { on in
                            if on { change { $0.setLink(id, to: .hub) } } else { confirmPhone = true }
                        }))
                        .accessibilityIdentifier("cpapLinkHub")
                    if m.link == .hub {
                        Picker("電腦上的哪一台", selection: Binding(
                            get: { m.hubKey },
                            set: { v in change { $0.setHubTag(id, to: v) } })) {
                            ForEach(choices(for: m)) { c in Text(c.label).tag(c.tag) }
                        }
                        .accessibilityIdentifier("cpapHubPick")
                        if hubChoices.isEmpty {
                            Text(hubChoicesNote).font(.footnote).foregroundStyle(.secondary)
                        }
                    }
                    if m.link == .hub, !model.isMonitoring {
                        NavigationLink("看即時數據") { CpapLiveView(model: model, id: id) }
                            .accessibilityIdentifier("cpapViewLive")
                    }
                } header: { Text("連線方式") } footer: {
                    Text(m.link == .hub
                         ? "家裡電腦整晚用藍牙連這台，手機向電腦拿數值與狀態；上班時也能看（不響警報）。家裡電腦的設定在「設定 → 家裡電腦」。"
                         : "手機直接用藍牙連這台。")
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
                    if m.link == .hub {
                        Text("這台的夜間紀錄由家裡電腦存到 OneDrive，手機不另外上傳。")
                            .foregroundStyle(.secondary)
                    } else {
                        Toggle("上傳到雲端", isOn: Binding(
                            get: { m.upload },
                            set: { v in change { $0.setUpload(id, on: v) } }))
                            .accessibilityIdentifier("cpapMachineUpload")
                    }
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
        }
        .alert("改回手機藍牙？", isPresented: $confirmPhone) {
            Button("改回手機藍牙") { change { $0.setLink(id, to: .phone) } }
            Button("取消", role: .cancel) {}
        } message: {
            Text("改回後要到呼吸器上重新配對手機（家裡電腦那邊會被擠掉），並請把電腦 machines.txt 裡這台拿掉。")
        }
        .navigationTitle(machine?.name ?? "呼吸器")
        .onAppear { machine = store.machines.machine(id) }
        .task(id: machine?.link) {
            guard machine?.link == .hub else { return }
            let r = await model.env.hub.machineList()
            hubChoices = r.list
            hubChoicesNote = r.error.map { "讀不到電腦的清單：\($0)" } ?? "家裡電腦上沒有呼吸器"
        }
    }

    /// 電腦上的清單；目前指定的那台不在清單裡也要列出來（Picker 一定要有對應的選項）。
    private func choices(for m: CpapMachine) -> [HubMachineChoice] {
        if hubChoices.contains(where: { $0.tag == m.hubKey }) { return hubChoices }
        return [HubMachineChoice(tag: m.hubKey, name: "電腦上沒有這台")] + hubChoices
    }

    private func change(_ f: (inout CpapMachines) -> Void) {
        store.update(f)
        machine = store.machines.machine(id)
    }
}
