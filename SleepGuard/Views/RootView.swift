import SleepGuardCore
import SwiftUI

struct RootView: View {
    @Bindable var model: AppModel
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        ZStack {
            TabView {
                MonitorView(model: model)
                    .tabItem { Label("監控", systemImage: "waveform.path.ecg") }
                HistoryView(model: model)
                    .tabItem { Label("紀錄", systemImage: "list.bullet.rectangle") }
                SettingsView(model: model)
                    .tabItem { Label("設定", systemImage: "gearshape") }
            }
            if model.isAlarming {
                AlarmOverlay(titles: model.ringingTitles, snapshot: model.snapshot,
                             sources: model.soundSources.filter(\.ringing),
                             onSilence: { model.soundSheet = SoundSheetRequest(sources: [$0]) },
                             onAck: { model.acknowledge() })
                    .transition(.opacity)
                // UI 測試專用：最後一個聲音指令（start:等級,聲音 / stop），檢查警報畫面在時聲音有沒有在響。
                if model.env.isUITest, let out = model.env.alarm as? SilentAlarmOutput {
                    let _ = model.now
                    Text(out.log.last ?? "")
                        .font(.caption2)
                        .frame(maxHeight: .infinity, alignment: .top)
                        .accessibilityIdentifier("alarmSoundLog")
                }
            }
        }
        .sheet(isPresented: $model.showPreflight) {
            PreflightView(items: model.preflightItems, onStart: { model.start() }, onCancel: { model.showPreflight = false })
        }
        .sheet(item: $model.soundSheet) { SoundControlView(model: model, request: $0) }
        // 「警報聲」頁開著時開始響：收起來，讓警報畫面露出來。
        .onChange(of: model.isAlarming) { _, on in
            if on { model.soundSheet = nil }
        }
        .task {
            model.uploadPendingNights()
            model.readMorningReports()
        }
        // 早上回到 App：補讀手機那台呼吸器的報告（AHI），補進昨晚的紀錄檔再上傳（呼吸器要已停止送氣）。
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { model.readMorningReports() }
        }
    }
}

/// 警報中：整個畫面變紅，顯示原因與「我知道了」大按鈕。
struct AlarmOverlay: View {
    let titles: [String]
    let snapshot: MonitorSnapshot
    /// 正在響的來源：各給一個「關掉聲音」按鈕。
    let sources: [SoundSource]
    let onSilence: (String) -> Void
    let onAck: () -> Void

    var body: some View {
        VStack(spacing: 24) {
            Spacer()
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 72))
            Text(titles.joined(separator: "\n"))
                .font(.largeTitle.bold())
                .multilineTextAlignment(.center)
                .accessibilityIdentifier("alarmTitle")
            if let r = snapshot.lastReading, r.spo2Valid {
                Text("血氧 \(r.spo2)%　心率 \(r.heartRate)")
                    .font(.title2.monospacedDigit())
            }
            Spacer()
            Button(action: onAck) {
                Text("我知道了")
                    .font(.title.bold())
                    .frame(maxWidth: .infinity, minHeight: 80)
            }
            .buttonStyle(.borderedProminent)
            .tint(.white)
            .foregroundStyle(.red)
            .accessibilityIdentifier("ackButton")
            Text("按下後警報暫停；狀況仍在時會再響")
                .font(.footnote)
            ForEach(sources) { s in
                Button { onSilence(s.id) } label: {
                    Label("關掉「\(s.name)」的聲音", systemImage: "bell.slash")
                        .frame(maxWidth: .infinity, minHeight: 44)
                }
                .buttonStyle(.bordered)
                .tint(.white)
                .accessibilityIdentifier("alarmSilence-\(s.id)")
            }
        }
        .padding(32)
        .foregroundStyle(.white)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.red.ignoresSafeArea())
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("alarmOverlay")
    }
}
