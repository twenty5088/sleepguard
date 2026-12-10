import SleepGuardCore
import SwiftUI

/// 設定 → 上傳到 Google Drive：開關、網址、金鑰、測試連線與上次上傳狀態。
struct UploadSettingsView: View {
    @Bindable var model: AppModel

    var body: some View {
        Form {
            Section {
                Toggle("上傳到 Google Drive", isOn: $model.uploadConfig.enabled)
                    .accessibilityIdentifier("uploadEnabledToggle")
                TextField("網頁應用程式網址（https://…/exec）", text: $model.uploadConfig.url)
                    .keyboardType(.URL)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .accessibilityIdentifier("uploadURLField")
                SecureField("金鑰", text: $model.uploadConfig.key)
                    .accessibilityIdentifier("uploadKeyField")
            } footer: {
                Text("每 10 分鐘上傳當晚紀錄；上傳失敗不影響警報。部署步驟見 repo 的 appsscript/README.md。網址與金鑰只存在這支手機的鑰匙圈。")
            }
            Section {
                Button("測試連線") { model.testUploadConnection() }
                    .accessibilityIdentifier("uploadTestButton")
                Text(model.uploadStatus)
                    .accessibilityIdentifier("uploadStatus")
            }
        }
        .navigationTitle("上傳到 Google Drive")
    }
}
