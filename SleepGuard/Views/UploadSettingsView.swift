import SleepGuardCore
import SwiftUI
import UniformTypeIdentifiers

/// 設定 → 上傳到 Google Drive：開關、方式（資料夾／Apps Script）、各自的設定、測試與上次上傳狀態。
struct UploadSettingsView: View {
    @Bindable var model: AppModel
    @FocusState private var editing: Bool
    @State private var choosingFolder = false

    var body: some View {
        Form {
            Section {
                Toggle("上傳到雲端", isOn: $model.uploadConfig.enabled)
                    .accessibilityIdentifier("uploadEnabledToggle")
                Picker("方式", selection: $model.uploadConfig.method) {
                    Text("雲端資料夾（OneDrive 等）").tag(UploadMethod.folder)
                    Text("Apps Script（進階）").tag(UploadMethod.appsScript)
                }
                .pickerStyle(.segmented)
                .accessibilityIdentifier("uploadMethodPicker")
            } footer: {
                Text("每 5 分鐘存檔並上傳當晚紀錄；上傳失敗不影響警報。")
            }
            if model.uploadConfig.method == .folder {
                folderSection
            } else {
                appsScriptSection
            }
            Section {
                Text(model.uploadStatus)
                    .accessibilityIdentifier("uploadStatus")
                if model.env.isUITest, let fake = model.env.uploader as? FakeUploader {
                    Text(fake.names.joined(separator: ","))
                        .font(.caption2)
                        .accessibilityIdentifier("uploadLog")
                }
            }
        }
        .scrollDismissesKeyboard(.interactively)
        .navigationTitle("上傳到雲端")
        .fileImporter(isPresented: $choosingFolder, allowedContentTypes: [.folder]) { result in
            if case .success(let url) = result { model.chooseFolder(url) }
        }
    }

    private var folderSection: some View {
        Section {
            Text("資料夾：" + (model.uploadConfig.folderName.isEmpty ? "尚未選擇" : model.uploadConfig.folderName))
                .accessibilityIdentifier("uploadFolderName")
            Button("選擇資料夾") { choosingFolder = true }
                .accessibilityIdentifier("uploadChooseFolderButton")
            Button("寫入測試檔") { model.testFolderWrite() }
                .disabled(model.uploadConfig.folderName.isEmpty)
                .accessibilityIdentifier("uploadFolderTestButton")
        } header: { Text("雲端資料夾") } footer: {
            Text("""
            按「選擇資料夾」→「瀏覽」→ OneDrive（或 iCloud 雲碟）→ 選一個資料夾（例如先在電腦的 OneDrive 建好「睡眠守護」）→ 打開。
            之後紀錄會寫進這個資料夾，由那個雲端 App 同步；電腦上的 OneDrive 資料夾就會看到。不需要網址或金鑰。
            注意：Google Drive 不讓別的 App 選它的資料夾（選單裡會是灰色）；要存到 Google Drive 請改用 Apps Script。
            """)
        }
    }

    private var appsScriptSection: some View {
        Group {
            Section {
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
            } header: { Text("Apps Script") } footer: {
                Text("部署步驟見 repo 的 appsscript/README.md。網址與金鑰只存在這支手機的鑰匙圈。")
            }
            Section {
                Button("測試連線") {
                    editing = false   // 收起鍵盤，才看得到結果、也不會蓋住下方分頁列
                    model.testUploadConnection()
                }
                .accessibilityIdentifier("uploadTestButton")
            }
        }
    }
}
