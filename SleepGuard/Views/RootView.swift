import SleepGuardCore
import SwiftUI

struct RootView: View {
    @Bindable var model: AppModel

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
            if !model.snapshot.ringing.isEmpty {
                AlarmOverlay(kinds: model.snapshot.ringing, snapshot: model.snapshot) { model.acknowledge() }
                    .transition(.opacity)
            }
        }
        .sheet(isPresented: $model.showPreflight) {
            PreflightView(items: model.preflightItems, onStart: { model.start() }, onCancel: { model.showPreflight = false })
        }
        .task { model.uploadPendingNights() }
    }
}

/// 警報中：整個畫面變紅，顯示原因與「我知道了」大按鈕。
struct AlarmOverlay: View {
    let kinds: [AlarmKind]
    let snapshot: MonitorSnapshot
    let onAck: () -> Void

    var body: some View {
        VStack(spacing: 24) {
            Spacer()
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 72))
            Text(kinds.map(\.title).joined(separator: "\n"))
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
        }
        .padding(32)
        .foregroundStyle(.white)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.red.ignoresSafeArea())
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("alarmOverlay")
    }
}
