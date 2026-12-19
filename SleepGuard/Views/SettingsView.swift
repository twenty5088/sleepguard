import SleepGuardCore
import SwiftUI

struct SettingsView: View {
    @Bindable var model: AppModel
    /// 呼吸器清單（回到這頁時重讀，顯示幾台、幾台響警報）。
    @State private var machines = CpapMachines()
    /// 正在編輯誰的血氧門檻（打開時預設今晚配戴者）。
    @State private var thresholdWearer = RingWearer.son

    var body: some View {
        NavigationStack {
            Form {
                if model.isMonitoring {
                    Section { Text("監控中修改的設定，下次開始監控才會生效。要馬上關警報聲，請到監控頁按「警報聲」。").foregroundStyle(.orange) }
                }
                Section {
                    NavigationLink { RingDeviceView(model: model) } label: {
                        DeviceRow(icon: "circle.circle", title: "血氧戒指",
                                  detail: Self.state(enabled: model.settings.ringEnabled, alarms: model.settings.ringAlarm.alarms))
                    }
                    .accessibilityIdentifier("deviceRing")
                    NavigationLink { PlugDeviceView(model: model) } label: {
                        DeviceRow(icon: "powerplug", title: "呼吸器插座",
                                  detail: Self.state(enabled: model.settings.plugEnabled, alarms: model.settings.plugAlarm.alarms))
                    }
                    .accessibilityIdentifier("devicePlug")
                    NavigationLink { CpapSetupView(model: model) } label: {
                        DeviceRow(icon: "lungs", title: "呼吸器藍牙", detail: cpapDetail)
                    }
                    .accessibilityIdentifier("deviceCpap")
                    NavigationLink("上傳到雲端") { UploadSettingsView(model: model) }
                        .accessibilityIdentifier("uploadSettingsLink")
                    NavigationLink("家裡電腦") { HubSettingsView(model: model) }
                        .accessibilityIdentifier("hubSettingsLink")
                } header: { Text("裝置") } footer: {
                    Text("每個裝置各自決定「響警報」或「只記錄」（只記錄＝照樣收數據、不響）。警報聲也在各裝置裡選。")
                }

                Section {
                    Picker("誰的門檻", selection: $thresholdWearer) {
                        ForEach(RingWearer.allCases, id: \.self) { w in Text(w.displayName).tag(w) }
                    }
                    .pickerStyle(.segmented)
                    .accessibilityIdentifier("thresholdWearerPicker")
                    let t = model.settings.thresholds[thresholdWearer]
                    Stepper("血氧偏低：< \(t.low)%", value: $model.settings.thresholds[thresholdWearer].low, in: 80...95)
                        .accessibilityIdentifier("spo2LowStepper")
                    Stepper("持續 \(Int(t.lowSeconds)) 秒", value: $model.settings.thresholds[thresholdWearer].lowSeconds, in: 3...60)
                    Stepper("血氧過低：< \(t.crit)%", value: $model.settings.thresholds[thresholdWearer].crit, in: 70...90)
                    Stepper("持續 \(Int(t.critSeconds)) 秒", value: $model.settings.thresholds[thresholdWearer].critSeconds, in: 1...30)
                    Stepper("恢復需高於門檻 \(model.settings.spo2RecoverMargin)%", value: $model.settings.spo2RecoverMargin, in: 0...5)
                } header: { Text("血氧（請與醫師確認）") } footer: {
                    Text("每個人各自一組；監控時用監控頁選的「今晚誰戴血氧戒指」那個人的門檻。")
                }

                Section("心率") {
                    Stepper("過低：< \(model.settings.hrLow)", value: $model.settings.hrLow, in: 30...80)
                    Stepper("過高：> \(model.settings.hrHigh)", value: $model.settings.hrHigh, in: 100...200)
                    Stepper("持續 \(Int(model.settings.hrSeconds)) 秒", value: $model.settings.hrSeconds, in: 5...60)
                }

                Section {
                    Stepper("送氣判定：≥ \(fmt(model.settings.runWatts)) W", value: $model.settings.runWatts, in: 0.5...60, step: 0.5)
                    Stepper("停止判定：< \(fmt(model.settings.stopWatts)) W", value: $model.settings.stopWatts, in: 0.5...30, step: 0.5)
                    Stepper("停止持續 \(Int(model.settings.stopSeconds)) 秒", value: $model.settings.stopSeconds, in: 5...120, step: 5)
                    Stepper("插座連不上 \(Int(model.settings.plugLostSeconds)) 秒才警報", value: $model.settings.plugLostSeconds, in: 20...300, step: 10)
                    Stepper("每 \(Int(model.settings.plugPollSeconds)) 秒讀一次", value: $model.settings.plugPollSeconds, in: 2...10)
                } header: { Text("呼吸器（插座耗電）") } footer: {
                    Text("預設值依 2026-12 實測（待機約 3 W、送氣 18–70 W）。換了加濕器設定時，可用「插座耗電校準」重新量。")
                }

                Section {
                    Stepper("大量漏氣：≥ \(Int((model.settings.cpapLeakHigh * 60).rounded())) L/min",
                            value: $model.settings.cpapLeakHigh, in: 0.3...2.0, step: 0.1)
                    Stepper("漏氣持續 \(Int(model.settings.cpapLeakSeconds)) 秒", value: $model.settings.cpapLeakSeconds, in: 5...120, step: 5)
                    Stepper("停止送氣：面罩壓 < \(fmt(model.settings.cpapStopPressure)) cmH2O",
                            value: $model.settings.cpapStopPressure, in: 1...2.5, step: 0.5)
                    Stepper("停止持續 \(Int(model.settings.cpapStopSeconds)) 秒", value: $model.settings.cpapStopSeconds, in: 5...120, step: 5)
                    Stepper("量不到呼吸：每分鐘 < \(Int(model.settings.cpapRrLow.rounded())) 次",
                            value: $model.settings.cpapRrLow, in: 3...10, step: 1)
                    Stepper("量不到呼吸持續 \(Int(model.settings.cpapRrLowSeconds)) 秒",
                            value: $model.settings.cpapRrLowSeconds, in: 30...300, step: 10)
                    Stepper("斷線 \(Int(model.settings.cpapLostSeconds)) 秒才警報", value: $model.settings.cpapLostSeconds, in: 20...300, step: 10)
                } header: { Text("呼吸器（藍牙數值）") } footer: {
                    Text("面罩拔掉時，機器會先大量漏氣、接著停機（SmartStop）；兩種都會發出緊急警報。鼻枕離開鼻孔但面罩還在臉上時，機器照常送氣、不會停，只有呼吸次數會掉到 0，所以另外用「量不到呼吸」發出緊急警報（正常約每分鐘 13–17 次；回到門檻加 2 次以上 10 秒才算恢復）。預設值是推估，請在真機上看實際數值後再調。")
                }

                Section("警報") {
                    Stepper("緊急警報確認後 \(Int(model.settings.repeatUrgentSeconds / 60)) 分鐘再響",
                            value: $model.settings.repeatUrgentSeconds, in: 60...600, step: 60)
                    Stepper("一般警報確認後 \(Int(model.settings.repeatWarningSeconds / 60)) 分鐘再響",
                            value: $model.settings.repeatWarningSeconds, in: 60...1800, step: 60)
                    Button("測試警報音（3 秒，用戒指的緊急警報聲）") { model.testAlarm() }
                }

                Section {
                    Button("恢復預設值", role: .destructive) { model.settings = AlarmSettings() }
                    NavigationLink("說明與限制") { HelpView() }
                }
            }
            .navigationTitle("設定")
            .onAppear { machines = model.env.cpapStore.machines }
        }
    }

    private var cpapDetail: String {
        let n = machines.list.count
        guard n > 0 else { return "未配對" }
        let on = machines.alarmMachines.count
        return "\(n)/\(CpapMachines.maxCount) 台・" + (on == 0 ? "都只記錄" : "\(on) 台響警報")
    }

    static func state(enabled: Bool, alarms: Bool) -> String {
        guard enabled else { return "未使用" }
        return alarms ? "響警報" : "只記錄"
    }

    private func fmt(_ v: Double) -> String { String(format: "%.1f", v) }
}

struct PlugSetupView: View {
    @Bindable var model: AppModel
    @State private var host = ""
    @State private var email = ""
    @State private var password = ""
    @State private var result: String?
    @State private var testing = false

    var body: some View {
        Form {
            Section {
                TextField("插座 IP（例如 192.168.1.50）", text: $host)
                    .keyboardType(.decimalPad)
                TextField("Tapo 帳號（Email）", text: $email)
                    .textContentType(.username)
                    .keyboardType(.emailAddress)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                SecureField("Tapo 密碼", text: $password)
                    .textContentType(.password)
            } footer: {
                Text("帳密只存在這支手機的鑰匙圈，不會上傳。請在路由器固定插座的 IP，並在 Tapo App 開啟「第三方相容性」。")
            }
            Section {
                Button("儲存") { save() }
                Button(testing ? "測試中…" : "儲存並測試連線") {
                    save()
                    Task { await test() }
                }
                .disabled(testing)
                if let result { Text(result) }
            }
        }
        .navigationTitle("插座連線設定")
        .onAppear {
            if let c = model.env.credentials.load() {
                host = c.host; email = c.email; password = c.password
            }
        }
    }

    private func save() {
        model.env.credentials.save(.init(host: host, email: email, password: password))
        result = "已儲存"
    }

    private func test() async {
        testing = true
        defer { testing = false }
        let client = TapoClient(host: host, email: email, password: password, pollSeconds: 5)
        if let w = await client.readOnce() {
            result = String(format: "✅ 連線成功，目前耗電 %.1f W", w)
        } else {
            result = "❌ " + (client.lastError ?? "連線失敗")
        }
    }
}

struct CalibrationView: View {
    @Bindable var model: AppModel

    private var mean: Double? {
        model.recentWatts.isEmpty ? nil : model.recentWatts.reduce(0, +) / Double(model.recentWatts.count)
    }

    var body: some View {
        Form {
            Section {
                Text("1. 在設定開啟插座偵測，按「開始監控」。\n2. 孩子戴好面罩、呼吸器正常送氣 1 分鐘後，按下方按鈕。\n3. 之後可以拔下面罩測試是否在約 20 秒內警報。")
            }
            Section("即時耗電") {
                if model.isMonitoring, let w = model.snapshot.watts {
                    LabeledContent("目前", value: String(format: "%.1f W", w))
                    if let mean { LabeledContent("最近 \(model.recentWatts.count) 筆平均", value: String(format: "%.1f W", mean)) }
                } else {
                    Text("監控中才會顯示").foregroundStyle(.secondary)
                }
            }
            Section {
                Button("以最近讀值作為「送氣中」") {
                    guard let s = TherapyCalibration.suggest(runningSamples: model.recentWatts) else { return }
                    model.settings.stopWatts = s.stopWatts
                    model.settings.runWatts = s.runWatts
                }
                .disabled(mean == nil)
                LabeledContent("送氣判定", value: String(format: "≥ %.1f W", model.settings.runWatts))
                LabeledContent("停止判定", value: String(format: "< %.1f W", model.settings.stopWatts))
            } footer: {
                Text("以最近一分鐘的最低耗電為準：送氣門檻＝最低值的 50%，停止門檻＝最低值的 20%（至少 5 W，因為呼吸器待機約 3 W）。下次開始監控生效。")
            }
        }
        .navigationTitle("插座耗電校準")
    }
}

struct HistoryView: View {
    @Bindable var model: AppModel
    @State private var nights: [LogStore.Summary] = []
    /// 每晚另外有哪些人的呼吸器紀錄（主檔名 → 名字）。
    @State private var others: [String: [String]] = [:]

    var body: some View {
        NavigationStack {
            List {
                if nights.isEmpty { Text("尚無紀錄").foregroundStyle(.secondary) }
                ForEach(nights) { n in
                    HStack {
                        NavigationLink {
                            NightDetailView(model: model, main: n)
                        } label: {
                            HStack {
                                VStack(alignment: .leading) {
                                    Text(Self.title(n.startedAt)).font(.headline)
                                    Text("時長 \(Int((n.endedAt - n.startedAt) / 60)) 分鐘・警報 \(n.eventCount) 次")
                                        .font(.footnote).foregroundStyle(.secondary)
                                    if let w = n.ringWearer {
                                        Text("血氧：\(w)").font(.footnote).foregroundStyle(.secondary)
                                    }
                                    if let names = others[n.name], !names.isEmpty {
                                        Text("另有：" + names.joined(separator: "、"))
                                            .font(.footnote).foregroundStyle(.secondary)
                                    }
                                }
                                Spacer()
                                Text(n.minSpO2.map { "最低 \($0)%" } ?? "--")
                            }
                        }
                        .accessibilityIdentifier("nightRow")
                        ShareLink(item: model.env.logStore.csvURL(n.name)) { Image(systemName: "square.and.arrow.up") }
                            .buttonStyle(.borderless)
                    }
                }
            }
            .navigationTitle("紀錄")
            .onAppear { reload() }
            .refreshable { reload() }
        }
    }

    private func reload() {
        let all = model.env.logStore.listAll()
        nights = all.filter { !NightFileName.isExtra($0.name) }
        others = Dictionary(grouping: all.filter { NightFileName.isExtra($0.name) }) { NightFileName.base(of: $0.name) }
            .mapValues { $0.sorted { $0.name < $1.name }.map { $0.machineName ?? $0.name } }
    }

    static func title(_ t: Double) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "zh_Hant_TW")
        f.dateFormat = "M/d (EEE) HH:mm"
        return f.string(from: Date(timeIntervalSince1970: t))
    }
}

struct HelpView: View {
    var body: some View {
        ScrollView {
            Text(Self.text).padding()
        }
        .navigationTitle("說明與限制")
    }

    static let text = """
    ⚠️ 本 App 不是醫療器材，不能用來診斷，也不能取代醫療照護。所有門檻請與醫師討論。

    【怎麼運作】
    • 手機用藍牙每秒讀一次 O2Ring S 的血氧、心率與配戴狀態。
    • 手機透過家中 Wi‑Fi 讀 Tapo 插座的耗電，耗電掉到待機代表呼吸器停止送氣。
    • 狀況持續一段時間才警報，避免誤報；按「我知道了」後暫停，狀況仍在會再響。

    【一定要做】
    • 手機接上充電器，媒體音量開到一半以上，聲音從手機喇叭播放。
    • 監控期間不要從多工畫面把 App 滑掉。萬一 App 被系統關掉，約 3 分鐘後會跳出「睡眠守護已停止運作」通知。
    • 睡眠專注模式請允許「睡眠守護」的通知。
    • 監控期間手機 ViHealth App 不能連戒指（戒指照常記錄，早上再同步）。
    • 呼吸器要開啟 SmartStop，拔面罩後機器才會停機，插座才偵測得到。

    【偵測不到的情況】
    • 面罩被棉被蓋住或折到時，呼吸器不會停機，插座偵測不到；只能靠血氧警報。
    • 戒指離手機太遠（隔牆約 5～10 公尺）會斷線，App 會發出「戒指斷線」警報並自動重連。

    【隱私】
    所有資料只存在這支手機；Tapo 帳密存在鑰匙圈。App 不連任何雲端服務。
    """
}
