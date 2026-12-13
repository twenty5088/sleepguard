import SleepGuardCore
import SwiftUI

/// 呼吸器自己算的前一晚報告（即時數據頁與單台設定頁共用）。只顯示，不判讀。
struct CpapReportSection: View {
    let record: CpapReportRecord?
    let now: Double

    var body: some View {
        Section {
            if let r = record {
                ForEach(r.report.fields, id: \.id) { f in
                    HStack {
                        Text(f.title)
                        Spacer()
                        Text(f.value)
                            .monospacedDigit()
                            .accessibilityIdentifier("report_\(f.id)")
                    }
                }
                Text(CpapReport.readText(readAt: r.readAt, now: now))
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .accessibilityIdentifier("cpapReportAge")
            } else {
                Text("還沒讀到：開始監控、連上呼吸器後會自動讀").foregroundStyle(.secondary)
            }
        } header: {
            Text("呼吸器前一晚報告")
        } footer: {
            Text("數字由呼吸器計算（同螢幕 My Sleep View），App 只顯示、不判讀；有疑問請問醫師。")
        }
    }
}
