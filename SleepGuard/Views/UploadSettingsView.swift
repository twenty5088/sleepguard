import SleepGuardCore
import SwiftUI

/// 設定 → 上傳到 Google Drive：開關、網址、金鑰、測試連線與上次上傳狀態。
struct UploadSettingsView: View {
    @Bindable var model: AppModel
    @FocusState private var editing: Bool

    var body: some View {
        Form {
            Section {
                Toggle("上傳到 Google Drive", isOn: $model.uploadConfig.enabled)
                    .accessibilityIdentifier("uploadEnabledToggle")
                TextField("網頁應用程式網址（https://…/exec）", text: $model.uploadConfig.url)
                    .keyboardType(.URL)
                    .textContentType(.URL)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .focused($editing)
                    .accessibilityIdentifier("uploadURLField")
                // 用一般文字欄而非 SecureField：密碼欄會讓 iOS 跳出「儲存密碼？」，按下去金鑰會同步到 iCloud 鑰匙圈。
                TextField("金鑰", text: $model.uploadConfig.key)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .privacySensitive()
                    .focused($editing)
                    .accessibilityIdentifier("uploadKeyField")
            } footer: {
                Text("每 5 分鐘存檔並上傳當晚紀錄；上傳失敗不影響警報。部署步驟見 repo 的 appsscript/README.md。網址與金鑰只存在這支手機的鑰匙圈。")
            }
            Section {
                Button("測試連線") {
                    editing = false   // 收起鍵盤，才看得到結果、也不會蓋住下方分頁列
                    model.testUploadConnection()
                }
                    .accessibilityIdentifier("uploadTestButton")
                Text(model.uploadStatus)
                    .accessibilityIdentifier("uploadStatus")
            }
        }
        .scrollDismissesKeyboard(.interactively)
        .navigationTitle("上傳到 Google Drive")
    }
}
