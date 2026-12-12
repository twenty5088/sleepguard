import SleepGuardCore
import SwiftUI

/// 設定 → 裝置 → 呼吸器：已配對的機器清單（點進去各自設定）＋新增。
/// 最多 3 台，可以同時連線；每台各自決定響警報或只記錄。
struct CpapSetupView: View {
    @Bindable var model: AppModel
    @State private var machines = CpapMachines()

    private var store: CpapPairingStore { model.env.cpapStore }

    var body: some View {
        Form {
            Section {
                if machines.list.isEmpty {
                    Text("尚未配對任何呼吸器").foregroundStyle(.secondary)
                }
                ForEach(machines.list) { m in
                    NavigationLink {
                        CpapMachineView(model: model, id: m.id)
                    } label: {
                        HStack {
                            Label(m.name, systemImage: "lungs")
                            Spacer()
                            Text(m.alarms ? "響警報" : "只記錄")
                                .font(.footnote)
                                .foregroundStyle(m.alarms ? Color.red : Color.secondary)
                        }
                        .accessibilityElement(children: .combine)
                    }
                    .accessibilityIdentifier("cpapMachineRow")
                }
            } header: { Text("已配對（\(machines.list.count)/\(CpapMachines.maxCount)）") } footer: {
                Text("監控時三台同時連線，各自一份紀錄。點一台可以改名字、響警報或只記錄、警報聲、上傳。")
            }
            Section {
                NavigationLink {
                    CpapAddView(model: model)
                } label: {
                    Label("新增呼吸器", systemImage: "plus.circle")
                }
                .accessibilityIdentifier("cpapAddButton")
                .disabled(model.isMonitoring || machines.list.count >= CpapMachines.maxCount)
            } footer: {
                if model.isMonitoring { Text("監控中無法配對，請先停止監控。") }
                else if machines.list.count >= CpapMachines.maxCount { Text("已有 3 台：要換機器請先點進其中一台「忘記」。") }
            }
        }
        .navigationTitle("呼吸器")
        .onAppear { machines = store.machines }
    }
}

/// 新增（或重新配對）一台呼吸器：搜尋 → 選一台 → 輸入機器螢幕上的 4 位數 → 試讀數值。
/// 配對資料只存在這支手機的 Keychain。
struct CpapAddView: View {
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
            Section {
                Text("1. 先在 myAir App 解除這台呼吸器，並在 iPhone 設定 → 藍牙「忘記此裝置」（呼吸器一次只能連一支手機）。")
                Text("2. 呼吸器進入配對模式（選單：更多 → myAir App → 連線；各機型字樣可能略有不同）。")
                Text("3. 下方選擇呼吸器，機器螢幕出現 4 位數後輸入。三台要各配對一次。")
            } header: { Text("配對步驟") } footer: {
                Text("配對後監控時只會讀取數值，不會改機器設定、不會開關治療。之後要再用 myAir，需在 myAir 重新配對（本 App 就會連不上）。")
            }

            if model.isMonitoring {
                Section { Text("監控中無法配對，請先停止監控。").foregroundStyle(.orange) }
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
                } header: { Text("附近的呼吸器（\(scanner.statusText)）") } footer: {
                    Text("看不到某一台時，通常是：① 它正被 myAir 或別支手機連著（先在那支手機解除）；② 沒有進入配對模式（配對模式只維持幾分鐘，過了要重進）；③ 離手機太遠或隔了牆。已配對的機器也會出現在這裡（標「重新配對」）。")
                }
            }
        }
        .navigationTitle("新增呼吸器")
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
                Text("回上一頁點這台，可以取名字（例如：兒子、Kevin、太太）、設定響警報或只記錄。")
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
