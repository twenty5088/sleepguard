import SleepGuardCore
import SwiftUI

/// 一個來源的「響警報」開關＋緊急／注意警報聲（戒指、插座、每台呼吸器共用）。
/// 關掉響警報＝只記錄：照樣收數據、照樣顯示，但不響、不發通知。
struct SourceAlarmSection: View {
    @Binding var alarm: SourceAlarm
    let toggleID: String
    let urgentID: String
    let warningID: String
    let footer: String
    let preview: @MainActor (AlarmSound) -> Void

    var body: some View {
        Section {
            Toggle("響警報", isOn: $alarm.alarms)
                .accessibilityIdentifier(toggleID)
            if alarm.alarms {
                Picker("緊急警報聲", selection: $alarm.urgentSound) {
                    ForEach(AlarmSound.allCases, id: \.self) { Text($0.title).tag($0) }
                }
                .accessibilityIdentifier(urgentID)
                .onChange(of: alarm.urgentSound) { _, s in preview(s) }
                Picker("注意警報聲", selection: $alarm.warningSound) {
                    ForEach(AlarmSound.allCases, id: \.self) { Text($0.title).tag($0) }
                }
                .accessibilityIdentifier(warningID)
                .onChange(of: alarm.warningSound) { _, s in preview(s) }
            }
        } header: { Text("警報") } footer: {
            Text(alarm.alarms ? footer + "選了聲音會試聽 3 秒；標示「較柔和」的半夜可能叫不醒。"
                              : "只記錄：照樣收數據、顯示在監控頁並存進紀錄，但不響、不發通知。")
        }
    }
}

/// 設定 → 裝置 → 血氧戒指。
struct RingDeviceView: View {
    @Bindable var model: AppModel

    var body: some View {
        Form {
            Section {
                Toggle("使用血氧戒指（O2Ring S）", isOn: $model.settings.ringEnabled)
            }
            SourceAlarmSection(alarm: $model.settings.ringAlarm, toggleID: "ringAlarmToggle",
                               urgentID: "urgentSoundPicker", warningID: "warningSoundPicker",
                               footer: "緊急：血氧過低；注意：血氧偏低、心率異常、戒指脫落、斷線、電量低。",
                               preview: model.previewSound)
            Section("戒指") {
                Stepper("脫落持續 \(Int(model.settings.ringOffSeconds)) 秒才警報", value: $model.settings.ringOffSeconds, in: 10...120, step: 5)
                Stepper("斷線持續 \(Int(model.settings.ringLostSeconds)) 秒才警報", value: $model.settings.ringLostSeconds, in: 10...120, step: 5)
                Stepper("電量低於 \(model.settings.ringBatteryLow)% 提醒", value: $model.settings.ringBatteryLow, in: 5...50, step: 5)
            }
        }
        .navigationTitle("血氧戒指")
    }
}

/// 設定 → 裝置 → 呼吸器插座（耗電偵測）。
struct PlugDeviceView: View {
    @Bindable var model: AppModel

    var body: some View {
        Form {
            Section {
                Toggle("使用插座耗電偵測（Tapo P110M）", isOn: $model.settings.plugEnabled)
                NavigationLink("插座連線設定") { PlugSetupView(model: model) }
                NavigationLink("插座耗電校準") { CalibrationView(model: model) }
            }
            SourceAlarmSection(alarm: $model.settings.plugAlarm, toggleID: "plugAlarmToggle",
                               urgentID: "plugUrgentSound", warningID: "plugWarningSound",
                               footer: "緊急：呼吸器停止送氣；注意：插座連不上、時間到了還沒開始治療。",
                               preview: model.previewSound)
        }
        .navigationTitle("呼吸器插座")
    }
}

/// 設定頁「裝置」區的一列：圖示、名稱、目前狀態（響警報／只記錄／未使用）。
struct DeviceRow: View {
    let icon: String
    let title: String
    let detail: String

    var body: some View {
        HStack {
            Label(title, systemImage: icon)
            Spacer()
            Text(detail).font(.footnote).foregroundStyle(.secondary)
        }
        .accessibilityElement(children: .combine)
    }
}
