import Charts
import SleepGuardCore
import SwiftUI

/// 監控頁 → 某台呼吸器：目前的數值、最近 10 分鐘折線、這台的設定。
/// 只看，不對呼吸器下任何指令。沒監控時，「家裡電腦」那台打開這頁就直接向電腦拿數值（不響警報）。
struct CpapLiveView: View {
    @Bindable var model: AppModel
    let id: String

    var body: some View {
        let now = model.now
        let run = model.cpapRun(id: id)
        let row = model.cpapRows.first { $0.id == id }
        let snap = run?.session.snapshot
        let stale = CpapLive.isStale(lastAt: snap?.lastCpapAt, now: now)
        List {
            Section {
                line("狀態", row?.status ?? "未監控", id: "cpapLiveStatus")
                line("更新", CpapLive.ageText(lastAt: snap?.lastCpapAt, now: now, monitoring: run != nil),
                     id: "cpapLiveAge", tint: stale ? .orange : .secondary)
            }
            Section {
                // 斷線超過 10 秒：顯示最後收到的數值但變灰，避免誤以為是即時。
                ForEach(CpapLive.fields(snap?.lastCpap), id: \.id) { f in
                    line(f.title, f.value, id: "live_\(f.id)", tint: stale ? .secondary : .primary)
                }
            } header: { Text("目前數值") } footer: {
                Text("漏氣、潮氣量的單位還沒跟呼吸器螢幕對過；數字對不上請告訴 Claude。")
            }
            Section("最近 10 分鐘") {
                charts(run?.history ?? CpapHistory(), now: now)
            }
            Section("目前狀況") {
                let active = snap?.active ?? []
                if active.isEmpty {
                    Text("無").foregroundStyle(.secondary)
                } else {
                    ForEach(active, id: \.self) { k in
                        Label(k.title, systemImage: k.level == .reminder ? "info.circle" : "bell.fill")
                    }
                }
            }
            CpapReportSection(record: model.cpapReports[id], now: model.env.clock.now())
            Section {
                NavigationLink("這台的設定") { CpapMachineView(model: model, id: id) }
                    .accessibilityIdentifier("cpapLiveSettings")
            }
        }
        .accessibilityIdentifier("cpapLivePage")
        .onAppear { model.startViewer(id: id) }
        .onDisappear { model.stopViewer(id: id) }
        .navigationTitle(row?.title ?? "呼吸器")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func line(_ title: String, _ value: String, id: String, tint: Color = .primary) -> some View {
        HStack {
            Text(title)
            Spacer()
            Text(value)
                .monospacedDigit()
                .foregroundStyle(tint)
                .accessibilityIdentifier(id)
        }
    }

    private func charts(_ h: CpapHistory, now: Double) -> some View {
        let domain = Self.date(now - CpapHistory.window)...Self.date(max(now, (h.points.first?.time ?? now) + 1))
        return VStack(alignment: .leading, spacing: 8) {
            mini("漏氣（L/min）", h.series(\.leak, scale: 60), color: .purple, domain: domain)
            mini("面罩壓力（cmH₂O）", h.series(\.maskPressure), color: .blue, domain: domain)
            mini("呼吸次數（次/分）", h.series(\.respRate), color: .teal, domain: domain)
        }
        // 放在清單裡時 .contain 的標記會被吃掉：合併成一個元素（朗讀時唸出三張圖的標題與摘要）。
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("cpapLiveChart")
    }

    private func mini(_ title: String, _ points: [CpapLivePoint], color: Color,
                      domain: ClosedRange<Date>) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.subheadline)
            if points.isEmpty {
                Text("還沒有數據").font(.footnote).foregroundStyle(.secondary).frame(height: 70)
            } else {
                // 同一批藍牙數據可能同一秒進來：用序號當 id，不用時間。
                Chart {
                    ForEach(Array(points.enumerated()), id: \.offset) { _, p in
                        LineMark(x: .value("時間", Self.date(p.time)), y: .value(title, p.value))
                            .foregroundStyle(color)
                    }
                }
                .chartXScale(domain: domain)
                .frame(height: 70)
            }
        }
    }

    static func date(_ t: Double) -> Date { Date(timeIntervalSince1970: t) }
}
