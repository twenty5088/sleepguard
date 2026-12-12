import SleepGuardCore
import SwiftUI

/// 設定 → 呼吸器：最多 3 台，每台各自配對、取名字、勾選「警報」與「上傳」。
/// 配對：搜尋附近的 ResMed 呼吸器 → 選一台 → 輸入機器螢幕上的 4 位數 → 試讀數值。
/// 配對資料只存在這支手機的 Keychain；「忘記」只清手機資料，不對機器送任何指令。
struct CpapSetupView: View {
    @Bindable var model: AppModel

    @State private var machines = CpapMachines()
    @State private var scanner = CpapScanner()
    @State private var client: CpapClient?
    @State private var pairingName = ""
    @State private var phase: As11Link.Phase = .idle
    @State private var status = ""
    @State private var passkey = ""
    @State private var lastSample: CpapSample?

    private var store: CpapPairingStore { model.env.cpapStore }
    private var isFull: Bool { machines.list.count >= CpapMachines.maxCount }

    var body: some View {
        Form {
            if machines.list.isEmpty {
                Section { Text("尚未配對任何呼吸器").foregroundStyle(.secondary) }
            }
            ForEach(machines.list) { m in
                machineSection(m)
            }

            Section {
                Text("1. 先在 myAir App 解除這台呼吸器，並在 iPhone 設定 → 藍牙「忘記此裝置」（呼吸器一次只能連一支手機）。")
                Text("2. 呼吸器進入配對模式（選單：更多 → myAir App → 連線；各機型字樣可能略有不同）。")
                Text("3. 下方選擇呼吸器，機器螢幕出現 4 位數後輸入。三台要各配對一次。")
            } header: { Text("配對步驟") } footer: {
                Text("配對後監控時只會讀取數值，不會改機器設定、不會開關治療。之後要再用 myAir，需在 myAir 重新配對（本 App 就會連不上）。")
            }

            if model.isMonitoring {
                Section { Text("監控中無法配對或修改，請先停止監控。").foregroundStyle(.orange) }
            } else if let client {
                pairingSection(client)
            } else {
                Section {
                    ForEach(scanner.devices) { d in
                        let known = machines.machine(d.id.uuidString)
                        Button {
                            startPairing(d)
                        } label: {
                            HStack {
                                Text(known.map { "\($0.name)（重新配對）" } ?? d.name)
                                Spacer()
                                Text("訊號 \(d.rssi) dBm").font(.footnote).foregroundStyle(.secondary)
                            }
                        }
                        .disabled(isFull && known == nil)
                    }
                    if scanner.devices.isEmpty {
                        Text("找不到呼吸器：請確認機器開著、在 10 公尺內").foregroundStyle(.secondary)
                    }
                } header: { Text("新增呼吸器（\(scanner.statusText)）") } footer: {
                    if isFull { Text("已有 3 台：要換機器請先「忘記」其中一台。") }
                }
            }
        }
        .navigationTitle("呼吸器")
        .onAppear {
            machines = store.machines
            if !model.isMonitoring { scanner.start() }
        }
        .onDisappear {
            scanner.stop()
            client?.stop()
            client = nil
        }
    }

    // MARK: 每台的設定

    @ViewBuilder
    private func machineSection(_ m: CpapMachine) -> some View {
        Section {
            TextField("名字（例如：兒子）", text: Binding(
                get: { m.name },
                set: { v in change { $0.rename(m.id, to: v) } }))
                .accessibilityIdentifier("cpapMachineName")
            Toggle("響警報", isOn: Binding(
                get: { m.alarms },
                set: { v in change { $0.setAlarms(m.id, on: v) } }))
                .accessibilityIdentifier("cpapMachineAlarm")
            Toggle("上傳到 Google Drive", isOn: Binding(
                get: { m.upload },
                set: { v in change { $0.setUpload(m.id, on: v) } }))
                .accessibilityIdentifier("cpapMachineUpload")
            if store.credentials(for: m.id) == nil, !model.env.isUITest {
                Text("配對資料不見了，請重新配對").foregroundStyle(.orange)
            }
            Button("忘記這台（只清手機上的配對資料）", role: .destructive) {
                store.forget(m.id)
                machines = store.machines
            }
        } header: {
            Text(m.bleName)
        } footer: {
            Text(m.alarms ? "這台的漏氣、停止送氣、斷線會響警報（只能有一台）。這台的數值和血氧存在同一份主紀錄：關掉上傳時，主紀錄整份都不上傳。"
                          : "只記錄：不響警報、不發通知，斷線只會讓紀錄空一段。")
        }
        .disabled(model.isMonitoring)
    }

    private func change(_ f: (inout CpapMachines) -> Void) {
        store.update(f)
        machines = store.machines
    }

    // MARK: 配對

    @ViewBuilder
    private func pairingSection(_ c: CpapClient) -> some View {
        Section("配對：\(pairingName)") {
            Text(status).accessibilityIdentifier("cpapPairStatus")
            if phase == .awaitingPasskey {
                TextField("機器螢幕上的 4 位數", text: $passkey)
                    .keyboardType(.numberPad)
                Button("送出") { c.submitPasskey(passkey) }
                    .disabled(passkey.trimmingCharacters(in: .whitespaces).count != 4)
            }
            if phase == .streaming {
                Label("配對成功", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
                if let s = lastSample { Text(s.displayText).font(.footnote.monospacedDigit()) }
                Text("可以在上方幫這台取名字（例如：兒子、Kevin、太太），並確認只有一台開「響警報」。")
                    .font(.footnote).foregroundStyle(.secondary)
            }
            if case .failed = phase {
                Button("重新搜尋") { cancelPairing() }
            } else if phase != .streaming {
                Button("取消", role: .cancel) { cancelPairing() }
            } else {
                Button("完成") { cancelPairing() }
            }
        }
    }

    private func startPairing(_ d: CpapScanner.Found) {
        scanner.stop()
        passkey = ""
        lastSample = nil
        pairingName = d.name
        phase = .idle
        let c = CpapClient(store: store, mode: .pair(device: d.id))
        c.onPhase = { [weak c] p in
            phase = p
            status = c?.statusText ?? ""
            if p == .streaming { machines = store.machines }
        }
        c.onSample = { s in lastSample = s }
        client = c
        status = "連線中"
        c.start()
    }

    private func cancelPairing() {
        client?.stop()
        client = nil
        phase = .idle
        machines = store.machines
        scanner.start()
    }
}
