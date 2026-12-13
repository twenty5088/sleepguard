import Charts
import SleepGuardCore
import SwiftUI

/// 一晚的圖表：血氧曲線（30 秒取最低）、90／85 門檻線、警報時間點、底部送氣色帶。
struct NightChartView: View {
    let summary: LogStore.Summary
    let csvURL: URL
    let settings: AlarmSettings

    @State private var chart: NightChart?
    @State private var failed = false
    @State private var selected: Date?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Text(headline).font(.subheadline).foregroundStyle(.secondary)
                if failed {
                    message("無法讀取這晚的紀錄")
                } else if let chart, isExtra {
                    // 每台呼吸器自己的一份：沒有血氧，看呼吸器摘要、曲線與這台的警報（只記錄的標「未響」）。
                    if let s = chart.cpapSummary { cpapSummary(s) } else { message("這晚沒有呼吸器資料") }
                    if chart.start != nil, !chart.leak.isEmpty || !chart.respRate.isEmpty { cpapCharts(chart) }
                    alarmList(chart)
                } else if let chart {
                    if chart.spo2.isEmpty { message("這晚沒有血氧資料") }
                    // 沒有血氧（戒指關閉／沒電）時，送氣色帶與警報仍要畫出來。
                    if chart.start != nil { charts(chart) }
                    if let s = chart.cpapSummary { cpapSummary(s) }
                    if chart.start != nil, !chart.leak.isEmpty || !chart.respRate.isEmpty { cpapCharts(chart) }
                    alarmList(chart)
                } else {
                    ProgressView().frame(maxWidth: .infinity)
                }
            }
            .padding()
        }
        .navigationTitle(HistoryView.title(summary.startedAt))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ShareLink(item: csvURL) { Image(systemName: "square.and.arrow.up") }
        }
        .task { await load() }
    }

    private var isExtra: Bool { summary.machineName != nil }

    private var headline: String {
        let mins = Int((summary.endedAt - summary.startedAt) / 60)
        if isExtra { return "時長 \(mins / 60) 小時 \(mins % 60) 分・只記錄（不響警報）" }
        let low = summary.minSpO2.map { "最低 \($0)%" } ?? "最低 --"
        return "時長 \(mins / 60) 小時 \(mins % 60) 分・\(low)・警報 \(summary.eventCount) 次"
    }

    private func load() async {
        let url = csvURL
        let settings = settings
        let result = await Task.detached(priority: .userInitiated) { () -> NightChart? in
            guard let text = try? String(contentsOf: url, encoding: .utf8) else { return nil }
            return NightChart.parse(csv: text, settings: settings)
        }.value
        if let result { chart = result } else { failed = true }
    }

    private func message(_ text: String) -> some View {
        Text(text)
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, minHeight: 44)
            .accessibilityIdentifier("nightChartMessage")
    }

    // MARK: 圖表

    private func charts(_ c: NightChart) -> some View {
        let domain = Self.date(c.start ?? 0)...Self.date(max((c.end ?? 0), (c.start ?? 0) + 60))
        let lowest = c.spo2.map(\.spo2).min() ?? settings.spo2Crit
        let yLow = max(50, (min(lowest, settings.spo2Crit) - 5) / 5 * 5)
        // 送氣色帶畫在同一張圖的最下方（y 軸刻度以下），跟血氧曲線共用同一條時間軸，保證對齊。
        let bandTop = yLow - 2
        let bandBottom = yLow - 6
        return VStack(alignment: .leading, spacing: 6) {
            Chart {
                ForEach(Array(c.therapy.enumerated()), id: \.offset) { _, s in
                    RectangleMark(xStart: .value("開始", Self.date(s.start)), xEnd: .value("結束", Self.date(s.end)),
                                  yStart: .value("色帶下緣", bandBottom), yEnd: .value("色帶上緣", bandTop))
                        .foregroundStyle(Self.color(s.state))
                }
                ForEach(c.spo2, id: \.time) { p in
                    LineMark(x: .value("時間", Self.date(p.time)), y: .value("血氧", p.spo2),
                             series: .value("段", p.segment))
                        .foregroundStyle(.blue)
                        .interpolationMethod(.linear)
                }
                // 前後都沒讀值的孤立點，折線畫不出來，另外畫成圓點（短暫下探不能消失）。
                ForEach(c.isolatedPoints, id: \.time) { p in
                    PointMark(x: .value("時間", Self.date(p.time)), y: .value("血氧", p.spo2))
                        .foregroundStyle(.blue)
                        .symbolSize(24)
                }
                RuleMark(y: .value("偏低門檻", settings.spo2Low))
                    .foregroundStyle(.orange)
                    .lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 3]))
                RuleMark(y: .value("過低門檻", settings.spo2Crit))
                    .foregroundStyle(.red)
                    .lineStyle(StrokeStyle(lineWidth: 1))
                ForEach(Array(c.alarms.enumerated()), id: \.offset) { _, a in
                    RuleMark(x: .value("警報", Self.date(a.time)), yStart: .value("下", bandTop), yEnd: .value("上", 100))
                        .foregroundStyle(Self.color(a).opacity(0.8))
                        .lineStyle(StrokeStyle(lineWidth: 1.5))
                }
                if let selected {
                    RuleMark(x: .value("選取", selected)).foregroundStyle(.gray.opacity(0.5))
                }
            }
            .chartXScale(domain: domain)
            .chartYScale(domain: bandBottom...100)
            .chartYAxis {
                AxisMarks(values: Array(stride(from: yLow, through: 100, by: 5)))
            }
            .chartXSelection(value: $selected)
            .frame(height: 280)

            legend
            Text(selectionText(c))
                .font(.footnote.monospacedDigit())
                .foregroundStyle(.secondary)
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("nightChart")
    }

    private var legend: some View {
        HStack(spacing: 12) {
            swatch(.green, "呼吸器送氣中")
            swatch(.gray, "停止")
            swatch(.clear, "無資料", border: true)
            Spacer()
        }
        .font(.caption)
    }

    private func swatch(_ color: Color, _ text: String, border: Bool = false) -> some View {
        HStack(spacing: 4) {
            RoundedRectangle(cornerRadius: 2).fill(color).frame(width: 14, height: 10)
                .overlay(RoundedRectangle(cornerRadius: 2).stroke(.secondary, lineWidth: border ? 1 : 0))
            Text(text)
        }
    }

    private func selectionText(_ c: NightChart) -> String {
        guard let selected else { return "按住圖表左右拖曳，可看各時間點的血氧與送氣狀態" }
        let t = selected.timeIntervalSince1970
        let spo2 = c.spo2(at: t).map { "血氧 \($0)%" } ?? "血氧 --"
        let therapy = switch c.therapy(at: t) {
        case .running: "送氣中"
        case .stopped: "停止"
        case .noData: "無資料"
        }
        return "\(Self.clock(t))　\(spo2)　呼吸器\(therapy)"
    }

    // MARK: 呼吸器藍牙

    private func cpapSummary(_ s: CpapNightSummary) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("呼吸器").font(.headline)
            ForEach(s.displayLines, id: \.self) { Text($0).font(.callout) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .background(.thinMaterial, in: RoundedRectangle(cornerRadius: 12))
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("cpapSummary")
    }

    /// 漏氣（L/min，30 秒取最大）與呼吸頻率（次/分，30 秒平均），跟血氧圖共用時間軸與選取線。
    private func cpapCharts(_ c: NightChart) -> some View {
        let domain = Self.date(c.start ?? 0)...Self.date(max((c.end ?? 0), (c.start ?? 0) + 60))
        let leakHigh = settings.cpapLeakHigh * 60
        let leakTop = max(leakHigh * 1.2, (c.leak.map(\.value).max() ?? 0) * 60 * 1.1)
        return VStack(alignment: .leading, spacing: 6) {
            Text("漏氣（L/min）").font(.subheadline)
            Chart {
                ForEach(c.leak, id: \.time) { p in
                    LineMark(x: .value("時間", Self.date(p.time)), y: .value("漏氣", p.value * 60),
                             series: .value("段", p.segment))
                        .foregroundStyle(.purple)
                }
                RuleMark(y: .value("大量漏氣", leakHigh))
                    .foregroundStyle(.red)
                    .lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 3]))
                if let selected { RuleMark(x: .value("選取", selected)).foregroundStyle(.gray.opacity(0.5)) }
            }
            .chartXScale(domain: domain)
            .chartYScale(domain: 0...leakTop)
            .chartXSelection(value: $selected)
            .frame(height: 140)

            Text("呼吸頻率（次/分）").font(.subheadline)
            Chart {
                ForEach(c.respRate, id: \.time) { p in
                    LineMark(x: .value("時間", Self.date(p.time)), y: .value("呼吸", p.value),
                             series: .value("段", p.segment))
                        .foregroundStyle(.teal)
                }
                if let selected { RuleMark(x: .value("選取", selected)).foregroundStyle(.gray.opacity(0.5)) }
            }
            .chartXScale(domain: domain)
            .chartXSelection(value: $selected)
            .frame(height: 120)
            Text(cpapSelectionText(c))
                .font(.footnote.monospacedDigit())
                .foregroundStyle(.secondary)
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("cpapCharts")
    }

    private func cpapSelectionText(_ c: NightChart) -> String {
        guard let selected else { return "紅色虛線是「大量漏氣」警報門檻" }
        let t = selected.timeIntervalSince1970
        func near(_ pts: [NightChart.ValuePoint]) -> Double? {
            pts.last { $0.time <= t && t - $0.time < c.bucketSeconds }?.value
        }
        let leak = near(c.leak).map { "漏氣 \(Int(($0 * 60).rounded())) L/min" } ?? "漏氣 --"
        let rr = near(c.respRate).map { "呼吸 \(Int($0.rounded())) 次/分" } ?? "呼吸 --"
        return "\(Self.clock(t))　\(leak)　\(rr)"
    }

    // MARK: 警報清單

    private func alarmList(_ c: NightChart) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("警報").font(.headline)
            if c.alarms.isEmpty {
                Text("這晚沒有警報").foregroundStyle(.secondary)
            }
            ForEach(Array(c.alarms.enumerated()), id: \.offset) { _, a in
                HStack(spacing: 8) {
                    Circle().fill(Self.color(a)).frame(width: 8, height: 8)
                    Text(Self.clock(a.time)).monospacedDigit()
                    Text(a.silent ? a.kind.title + "（未響）" : a.kind.title)
                        .foregroundStyle(a.silent ? Color.secondary : Color.primary)
                }
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("alarmRow")
            }
        }
    }

    // MARK: 共用

    static func date(_ t: Double) -> Date { Date(timeIntervalSince1970: t) }

    static func clock(_ t: Double) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "HH:mm"
        return f.string(from: date(t))
    }

    /// 只記錄（未響）的灰色；有響的緊急紅、注意橘。
    static func color(_ a: NightChart.AlarmMark) -> Color {
        a.silent ? .gray : (a.kind.level == .urgent ? .red : .orange)
    }

    static func color(_ state: NightChart.Therapy) -> Color {
        switch state {
        case .running: .green
        case .stopped: .gray
        case .noData: .clear
        }
    }
}

/// 某一晚：上方切換看哪一份（血氧／插座主檔、每台呼吸器各一份），下方是那份的圖表。
struct NightDetailView: View {
    let model: AppModel
    let main: LogStore.Summary
    @State private var extras: [LogStore.Summary] = []
    @State private var selected: String

    init(model: AppModel, main: LogStore.Summary) {
        self.model = model
        self.main = main
        _selected = State(initialValue: main.name)
    }

    var body: some View {
        let current = ([main] + extras).first { $0.name == selected } ?? main
        VStack(spacing: 0) {
            if !extras.isEmpty {
                Picker("看誰", selection: $selected) {
                    Text(Self.mainTitle(main)).tag(main.name)
                    ForEach(extras) { e in Text(Self.extraTitle(e, machines: model.env.cpapStore.machines)).tag(e.name) }
                }
                .pickerStyle(.segmented)
                .padding(.horizontal)
                .padding(.top, 8)
                .accessibilityIdentifier("personPicker")
            }
            NightChartView(summary: current, csvURL: model.env.logStore.csvURL(current.name), settings: chartSettings(current))
                .id(current.name)
        }
        .onAppear { extras = model.env.logStore.extras(of: main.name) }
    }

    /// 主檔：有呼吸器數值（v53 以前的紀錄）叫「主紀錄」，否則「血氧／插座」。
    /// 圖上的血氧門檻線用那晚配戴者的門檻（舊紀錄沒記配戴者 → 用目前選的人）。
    private func chartSettings(_ s: LogStore.Summary) -> AlarmSettings {
        var settings = model.settings
        if let w = RingWearer.allCases.first(where: { $0.displayName == s.ringWearer }) { settings.ringWearer = w }
        return settings.ringSession()
    }

    static func mainTitle(_ s: LogStore.Summary) -> String {
        s.hasCpap == false ? "血氧／插座" : "主紀錄"
    }

    /// 附檔：檔名尾端的代號對到目前清單的名字 → 存檔時的名字 →「呼吸器 <代號>」。
    static func extraTitle(_ s: LogStore.Summary, machines: CpapMachines) -> String {
        let tag = String(s.name.dropFirst(NightFileName.base(of: s.name).count + 1))
        if let m = machines.list.first(where: { $0.tag == tag }), !m.name.isEmpty { return m.name }
        if let n = s.machineName, !n.isEmpty { return n }
        return "呼吸器 \(tag)"
    }
}
