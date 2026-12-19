import SleepGuardCore
import SwiftUI

/// 監控中開關各來源的警報聲：清單 → 選關多久 →（兒子那邊）再確認一次。
struct SoundControlView: View {
    let model: AppModel
    /// 從警報畫面來：選完直接關掉這頁。
    private let fromAlarm: Bool
    /// 正在選要關多久的來源；空的＝顯示清單。
    @State private var pending: [String]
    /// 等待再確認的時間長度。
    @State private var confirming: SilenceDuration?
    @Environment(\.dismiss) private var dismiss

    init(model: AppModel, request: SoundSheetRequest) {
        self.model = model
        fromAlarm = !request.sources.isEmpty
        _pending = State(initialValue: request.sources)
    }

    var body: some View {
        NavigationStack {
            Group {
                if pending.isEmpty { sourceList } else if let d = confirming { confirmStep(d) } else { durationStep }
            }
            .navigationTitle("警報聲")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    if !pending.isEmpty, !fromAlarm {
                        Button("返回") { reset() }
                    } else {
                        Button("關閉") { dismiss() }.accessibilityIdentifier("soundCloseButton")
                    }
                }
            }
        }
        .presentationDetents([.medium, .large])
    }

    private var sourceList: some View {
        Form {
            Section {
                ForEach(model.soundSources) { s in
                    HStack {
                        Image(systemName: s.silenced ? "bell.slash.fill" : "bell.fill")
                            .foregroundStyle(s.silenced ? .orange : .green)
                            .accessibilityHidden(true)
                        VStack(alignment: .leading) {
                            Text(s.name)
                            Text(s.stateText).font(.footnote).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Button(s.silenced ? "恢復" : "關掉") {
                            if s.silenced { model.restoreSound([s.id]) } else { pending = [s.id] }
                        }
                        .buttonStyle(.bordered)
                        .accessibilityLabel(s.silenced ? "恢復\(s.name)的警報聲" : "關掉\(s.name)的警報聲")
                        .accessibilityIdentifier("soundToggle-\(s.id)")
                    }
                }
            } footer: {
                Text("關掉時不出聲、不跳通知，數據和異常照樣記錄。下次開始監控會自動恢復。")
            }
            Section {
                Button("全部關掉") { pending = model.soundSources.filter { !$0.silenced }.map(\.id) }
                    .disabled(model.soundSources.allSatisfy(\.silenced))
                    .accessibilityIdentifier("soundAllOff")
                Button("全部恢復") { model.restoreSound(Set(model.soundSources.map(\.id))) }
                    .disabled(!model.soundSources.contains(where: \.silenced))
                    .accessibilityIdentifier("soundAllOn")
            }
        }
    }

    private var pendingSources: [SoundSource] { model.soundSources.filter { pending.contains($0.id) } }
    private var pendingNames: String { pendingSources.map(\.name).joined(separator: "、") }

    private var durationStep: some View {
        Form {
            Section {
                ForEach(SilenceDuration.allCases, id: \.self) { d in
                    Button(d.title) {
                        if pendingSources.contains(where: \.needsConfirm) { confirming = d } else { apply(d) }
                    }
                    .accessibilityIdentifier("silence-\(d.rawValue)")
                }
            } header: { Text("關掉「\(pendingNames)」的警報聲多久？") } footer: {
                Text("選 30 分鐘或 1 小時，時間到會自動恢復；那時異常還在就會馬上響。")
            }
        }
    }

    private func confirmStep(_ d: SilenceDuration) -> some View {
        Form {
            Section {
                Label("關掉後，「\(pendingNames)」就算面罩脫落、停止送氣或血氧過低，手機都不會叫醒你們。",
                      systemImage: "exclamationmark.triangle.fill")
                    .foregroundStyle(.red)
                Button("確定關掉（\(d.title)）", role: .destructive) { apply(d) }
                    .accessibilityIdentifier("silenceConfirm")
                Button("不要關") { if fromAlarm { dismiss() } else { reset() } }
            }
        }
    }

    private func apply(_ d: SilenceDuration) {
        model.silenceSound(Set(pending), for: d)
        if fromAlarm { dismiss() } else { reset() }
    }

    private func reset() {
        pending = []
        confirming = nil
    }
}
