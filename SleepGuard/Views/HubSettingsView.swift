import SleepGuardCore
import SwiftUI

/// 設定 → 家裡電腦：區網位址、Gist ID、密碼（只存鑰匙圈、不顯示）、測試連線。
struct HubSettingsView: View {
    @Bindable var model: AppModel
    @State private var lan = ""
    @State private var gist = ""
    @State private var password = ""
    @State private var hasPassword = false
    @State private var result = ""
    @State private var testing = false

    private var config: HubConfigStore { model.env.hubConfig }

    var body: some View {
        Form {
            Section {
                TextField("區網位址（例如 192.168.1.10:8765）", text: $lan)
                    .keyboardType(.URL)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .accessibilityIdentifier("hubLanField")
                    .onChange(of: lan) { _, v in config.lanURL = v }
                TextField("Gist ID", text: $gist)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .accessibilityIdentifier("hubGistField")
                    .onChange(of: gist) { _, v in config.gistID = v }
            } header: { Text("位址") } footer: {
                Text("在家走區網位址；出門時從 Gist 拿外部通道的位址（內容有加密）。電腦會自動把區網位址也寫進 Gist，所以只填 Gist ID 也可以。")
            }
            Section {
                SecureField(hasPassword ? "已設定（要改才輸入）" : "家裡電腦密碼", text: $password)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .accessibilityIdentifier("hubPasswordField")
                Button("儲存密碼") {
                    config.setPassword(password)
                    password = ""
                    hasPassword = config.hasPassword
                }
                .disabled(password.isEmpty)
                .accessibilityIdentifier("hubPasswordSave")
            } header: { Text("密碼") } footer: {
                Text("跟電腦執行 hub_setup.ps1 時設的一樣。只存在這支手機的鑰匙圈，不會顯示出來。")
            }
            Section {
                Button(testing ? "測試中…" : "測試連線") { test() }
                    .disabled(testing)
                    .accessibilityIdentifier("hubTestButton")
                if !result.isEmpty {
                    Text(result).accessibilityIdentifier("hubTestResult")
                }
            } footer: {
                Text("監控時，電腦那兩台的狀態列會寫目前走家裡 Wi-Fi 還是外部通道。")
            }
        }
        .scrollDismissesKeyboard(.interactively)
        .navigationTitle("家裡電腦")
        .onAppear {
            lan = config.lanURL
            gist = config.gistID
            hasPassword = config.hasPassword
        }
    }

    private func test() {
        testing = true
        result = ""
        Task {
            result = await model.env.hub.test()
            testing = false
        }
    }
}
