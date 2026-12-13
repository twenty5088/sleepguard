import Foundation

/// 呼吸器自己算的前一晚報告（螢幕 My Sleep View）。數字由呼吸器計算，App 只顯示、不判讀。
/// 用 Get 讀短代號（airbreak-plus docs/as11/var_reference.tsv）；2026-12-13 實機確認 _OUD＝螢幕 USAGE、_PIN＝螢幕 EVENTS，
/// 讀回來已是實際單位（分鐘、每小時次數、L/s）。
public struct CpapReport: Codable, Equatable, Sendable {
    /// 報告日使用分鐘、報告日 AHI、呼吸中止、淺呼吸、阻塞型、中樞型、漏氣 95%。
    public static let keys = ["_OUD", "_PIN", "_ASC", "_HSC", "_CSC", "_OSC", "_LK9"]

    public var usageMinutes: Int?
    public var ahi: Double?
    public var apneaIndex: Double?
    public var hypopneaIndex: Double?
    public var obstructiveIndex: Double?
    public var centralIndex: Double?
    /// 漏氣 95 百分位（L/s）。
    public var leak95: Double?

    /// 機器的 Get 回答；使用時間與 AHI 都沒有就當作沒有報告。
    public init?(result r: [String: Any]) {
        func num(_ k: String) -> Double? {
            if let v = r[k] as? Double { return v }
            if let v = r[k] as? Int { return Double(v) }
            return (r[k] as? NSNumber)?.doubleValue
        }
        usageMinutes = num("_OUD").map { Int($0.rounded()) }
        ahi = num("_PIN")
        apneaIndex = num("_ASC")
        hypopneaIndex = num("_HSC")
        obstructiveIndex = num("_CSC")
        centralIndex = num("_OSC")
        leak95 = num("_LK9")
        if usageMinutes == nil && ahi == nil { return nil }
    }

    public var fields: [CpapLiveField] {
        func one(_ v: Double?) -> String { v.map(CpapSample.one) ?? "—" }
        let usage = usageMinutes.map { "\($0 / 60) 小時 \($0 % 60) 分" } ?? "—"
        return [
            CpapLiveField(id: "usage", title: "使用時間", value: usage),
            CpapLiveField(id: "ahi", title: "每小時呼吸事件（AHI）", value: one(ahi)),
            CpapLiveField(id: "apneaHypopnea", title: "呼吸中止／淺呼吸（每小時）",
                          value: "\(one(apneaIndex))／\(one(hypopneaIndex))"),
            CpapLiveField(id: "obstructiveCentral", title: "阻塞型／中樞型中止（每小時）",
                          value: "\(one(obstructiveIndex))／\(one(centralIndex))"),
            CpapLiveField(id: "leak95", title: "漏氣 95%",
                          value: leak95.map { "\(Int(($0 * 60).rounded())) L/min" } ?? "—"),
        ]
    }

    /// 例：「剛剛讀取」「5 分鐘前讀取」「3 小時前讀取」「2 天前讀取」。
    public static func readText(readAt: Double, now: Double) -> String {
        let age = max(0, now - readAt)
        if age < 60 { return "剛剛讀取" }
        if age < 3600 { return "\(Int(age / 60)) 分鐘前讀取" }
        if age < 86400 { return "\(Int(age / 3600)) 小時前讀取" }
        return "\(Int(age / 86400)) 天前讀取"
    }
}
