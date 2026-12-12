import SleepGuardCore
import SwiftUI

/// 設定 → 呼吸器藍牙配對：搜尋附近的 ResMed 呼吸器 → 選一台 → 輸入機器螢幕上的 4 位數 → 試讀數值。
/// 配對資料只存在這支手機的 Keychain；「忘記」只清手機資料，不對機器送任何指令。
struct CpapSetupView: View {
    @Bindable var model: AppModel

    @State private var scanner = CpapScanner()
    @State private var client: CpapClient?
    @State private var pairingName = ""
    @State private var phase: As11Link.Phase = .idle
    @State private var status = ""
    @State private var passkey = ""
    @State private var lastSample: CpapSample?
    @State private var refresh = 0

    private var store: CpapPairingStore { model.env.cpapStore }

    var body: some View {
        Form {
            Section("目前配對") {
                let _ = refresh
                if store.isPaired {
                    LabeledContent("呼吸器", value: store.deviceName ?? "ResMed")
                    Button("忘記這台（只清手機上的配對資料）", role: .destructive) {
                        store.forget()
                        refresh += 1
                    }
                    .disabled(model.isMonitoring)
                } else {
                    Text("尚未配對").foregroundStyle(.secondary)
                }
            }

            Section {
                Text("1. 先在 myAir App 解除這台呼吸器，並在 iPhone 設定 → 藍牙「忘記此裝置」（呼吸器一次只能連一支手機）。")
                Text("2. 呼吸器進入配對模式（選單：更多 → myAir App → 連線；各機型字樣可能略有不同）。")
                Text("3. 下方選擇呼吸器，機器螢幕出現 4 位數後輸入。")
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
                        Button {
                            startPairing(d)
                        } label: {
                            HStack {
                                Text(d.name)
                                Spacer()
                                Text("訊號 \(d.rssi) dBm").font(.footnote).foregroundStyle(.secondary)
                            }
                        }
                    }
                    if scanner.devices.isEmpty {
                        Text("找不到呼吸器：請確認機器開著、在 10 公尺內").foregroundStyle(.secondary)
                    }
                } header: { Text("附近的呼吸器（\(scanner.statusText)）") }
            }
        }
        .navigationTitle("呼吸器藍牙")
        .onAppear { if !model.isMonitoring { scanner.start() } }
        .onDisappear {
            scanner.stop()
            client?.stop()
            client = nil
        }
    }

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
                Text("記得在設定開啟「呼吸器藍牙」。").font(.footnote).foregroundStyle(.secondary)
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
            if p == .streaming { refresh += 1 }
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
        refresh += 1
        scanner.start()
    }
}
