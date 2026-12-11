/// 監控中 App 被 iOS 關掉或當掉：下次開啟時的提示文字，與補在紀錄檔尾端的中斷標記。
public enum MonitorInterruption {
    /// `startedAt` 為 nil 表示找不到那次監控的紀錄。`lastSavedAt` 是最後一次存檔時間（之後的資料已遺失）。
    public static func notice(startedAt: Double?, lastSavedAt: Double?, tzOffsetSeconds: Int) -> String {
        guard let startedAt, let lastSavedAt else { return "上次監控意外中斷，沒有留下紀錄。" }
        return "上次監控意外中斷：\(monthDayTime(startedAt, tzOffsetSeconds)) 開始，"
            + "最後紀錄到 \(monthDayTime(lastSavedAt, tzOffsetSeconds))，之後沒有紀錄、也不會響警報。"
    }

    /// 補在 CSV 尾端的一列（欄位同 `NightLog.csv()`），電腦分析時看得出中斷點。
    public static func csvLine(at t: Double, tzOffsetSeconds: Int) -> String {
        NightLog.isoString(t, tzOffsetSeconds: tzOffsetSeconds) + ",,,,,,interrupted\n"
    }

    /// `M/d HH:mm`。
    static func monthDayTime(_ t: Double, _ tz: Int) -> String {
        let iso = Array(NightLog.isoString(t, tzOffsetSeconds: tz))
        let month = Int(String(iso[5...6]))!
        let day = Int(String(iso[8...9]))!
        return "\(month)/\(day) \(String(iso[11...15]))"
    }
}
