import Foundation

/// 手機連線的呼吸器：電腦日報讀不到手機裡的報告，所以把報告寫進上傳的紀錄檔（Kevin 2026-12-16）。
/// 一列 `report:_OUD=…;_PIN=…`，用呼吸器原本的短代號，電腦端和家裡電腦中繼的報告用同一套對照。
extension CpapReport {
    public var csvNote: String {
        let pairs: [(String, String?)] = [
            ("_OUD", usageMinutes.map { "\($0)" }),
            ("_PIN", ahi.map(NightLog.trim3)),
            ("_ASC", apneaIndex.map(NightLog.trim3)),
            ("_HSC", hypopneaIndex.map(NightLog.trim3)),
            ("_CSC", obstructiveIndex.map(NightLog.trim3)),
            ("_OSC", centralIndex.map(NightLog.trim3)),
            ("_LK9", leak95.map(NightLog.trim3)),
        ]
        return "report:" + pairs.compactMap { k, v in v.map { "\(k)=\($0)" } }.joined(separator: ";")
    }
}

/// 早上補讀報告：監控常在呼吸器還在送氣時就停掉，那時讀到的是「前一晚」的報告。
/// 所以停止監控後再連一次，看到呼吸器已停止送氣（面罩壓力 < 2）才採用讀到的報告。
public struct MorningReportReader: Sendable {
    public enum Decision: Equatable, Sendable {
        case accept(CpapReport)
        /// 還在送氣：這次不採用，下次開 App 再試。
        case therapyRunning
    }

    public static let therapyPressure = 2.0

    private var pending: CpapReport?
    private var idleSeen = false

    public init() {}

    public mutating func report(_ r: CpapReport) -> Decision? {
        if idleSeen { return .accept(r) }
        pending = r
        return nil
    }

    public mutating func sample(_ s: CpapSample) -> Decision? {
        guard let p = s.maskPressure else { return nil }
        if p >= Self.therapyPressure { return .therapyRunning }
        idleSeen = true
        return pending.map { .accept($0) }
    }
}

public enum MorningReport {
    /// 停止監控後多久內還補讀（超過就是更早的晚上，不補；18 小時涵蓋到隔天中午前後）。
    public static let maxAgeSeconds: Double = 18 * 3600

    /// 要補哪個檔：這台（tag）最近一晚、18 小時內結束、還沒補過的附檔；沒有回 nil。
    public static func target(nights: [(name: String, endedAt: Double)], tag: String,
                              done: Set<String>, now: Double) -> String? {
        let mine = nights.filter { NightFileName.isExtra($0.name) && $0.name.hasSuffix("-" + tag) }
        guard let last = mine.max(by: { $0.endedAt < $1.endedAt || ($0.endedAt == $1.endedAt && $0.name < $1.name) }),
              !done.contains(last.name), now - last.endedAt >= 0, now - last.endedAt <= maxAgeSeconds else { return nil }
        return last.name
    }

    /// 補在已存好的紀錄檔尾端的一列。
    public static func csvLine(_ r: CpapReport, at t: Double, tzOffsetSeconds: Int) -> String {
        NightLog.isoString(t, tzOffsetSeconds: tzOffsetSeconds) + ",,,,,," + r.csvNote + "\n"
    }
}
