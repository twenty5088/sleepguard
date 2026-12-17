import Foundation

/// 呼吸器每 2 秒一筆的治療數值。沒有數值（例如待機）為 nil。
/// 單位暫依 SD 卡 EDF：壓力 cmH2O、漏氣 L/s、潮氣量 L、分鐘通氣 L/min、呼吸頻率 次/分（待真機確認）。
public struct CpapSample: Equatable, Codable, Sendable {
    public var maskPressure: Double?
    public var inspPressure: Double?
    public var expPressure: Double?
    public var leak: Double?
    public var respRate: Double?
    public var tidalVolume: Double?
    public var minuteVent: Double?
    public var ieRatio: Double?
    public var snore: Double?
    public var flowLimitation: Double?
    public var inspTime: Double?

    public init(maskPressure: Double? = nil, inspPressure: Double? = nil, expPressure: Double? = nil, leak: Double? = nil,
                respRate: Double? = nil, tidalVolume: Double? = nil, minuteVent: Double? = nil, ieRatio: Double? = nil,
                snore: Double? = nil, flowLimitation: Double? = nil, inspTime: Double? = nil) {
        self.maskPressure = maskPressure
        self.inspPressure = inspPressure
        self.expPressure = expPressure
        self.leak = leak
        self.respRate = respRate
        self.tidalVolume = tidalVolume
        self.minuteVent = minuteVent
        self.ieRatio = ieRatio
        self.snore = snore
        self.flowLimitation = flowLimitation
        self.inspTime = inspTime
    }

    /// 潮氣量換成 mL（小於 5 視為公升）。
    public static func milliliters(_ tv: Double) -> Double { tv < 5 ? tv * 1000 : tv }

    /// 給畫面與通知的簡短描述，例如「面罩壓 8.0、漏氣 7 L/min、呼吸 14 次/分、潮氣量 450 mL」。
    public var displayText: String {
        var parts: [String] = []
        if let p = maskPressure { parts.append("面罩壓 \(Self.one(p))") }
        if let l = leak { parts.append("漏氣 \(Int((l * 60).rounded())) L/min") }
        if let r = respRate { parts.append("呼吸 \(Int(r.rounded())) 次/分") }
        if let t = tidalVolume { parts.append("潮氣量 \(Int(Self.milliliters(t).rounded())) mL") }
        return parts.isEmpty ? "沒有數值" : parts.joined(separator: "、")
    }

    static func one(_ v: Double) -> String {
        let tenths = Int((v * 10).rounded())
        return "\(tenths < 0 ? "-" : "")\(abs(tenths) / 10).\(abs(tenths) % 10)"
    }
}

public struct CpapStreamSample: Equatable, Sendable {
    /// 這筆比同一批最後一筆早幾秒（最後一筆為 0）。
    public let ageSeconds: Double
    public let sample: CpapSample
}

/// StartStream 的參數與 StreamData 通知的解析。
public enum CpapStream {
    /// 每 2 秒一筆的治療數值（PLD 組）。
    public static let dataIds = ["_MKF", "_MKI", "_MKE", "_LKF", "_RR2", "_TD2", "_MV2", "_IE2", "_SNI", "_FFL", "_INT"]
    public static let sampleIntervalMs = 2000

    public static func startParams() -> [String: Any] {
        ["dataIds": dataIds, "sampleIntervalMs": sampleIntervalMs, "reportIntervalMs": sampleIntervalMs]
    }

    /// 機器可能回短代碼、長名稱或 EDF 名稱，都對應到同一欄。不認得的名稱回 false。
    static func set(_ s: inout CpapSample, name: String, value: Double?) -> Bool {
        switch name {
        case "_MKF", "MaskPressure-TwoSecond", "MaskPress.2s": s.maskPressure = value
        case "_MKI", "InspiratoryPressure-TwoSecond", "Press.2s": s.inspPressure = value
        case "_MKE", "ExpiratoryPressure-TwoSecond", "EprPress.2s": s.expPressure = value
        case "_LKF", "Leak", "Leak.2s": s.leak = value
        case "_RR2", "RespRate.2s", "RespRate", "RespiratoryRate": s.respRate = value
        case "_TD2", "TidVol.2s", "TidVol", "TidalVolume": s.tidalVolume = value
        case "_MV2", "MinVent.2s", "MinVent", "MinuteVentilation": s.minuteVent = value
        case "_IE2", "IERatio.2s", "IERatio": s.ieRatio = value
        case "_SNI", "SnoreIndex", "Snore.2s": s.snore = value
        case "_FFL", "FlowLimitation", "FlowLim.2s": s.flowLimitation = value
        case "_INT", "InspiratoryDuration", "Ti.2s": s.inspTime = value
        default: return false
        }
        return true
    }

    /// 非數值、無限大或大得不合理（例如代表「無效」的 3.4e38）一律當作沒有數值，避免後面換算整數時當掉。
    static func sane(_ v: Double?) -> Double? {
        guard let v, v.isFinite, abs(v) < 1e6 else { return nil }
        return v
    }

    /// 解析 StreamData 的 params：`{"data":[{"名稱":[值…]},…],"intervalMs":2000,…}`。
    public static func samples(fromParams p: [String: Any]) -> [CpapStreamSample] {
        guard let data = p["data"] as? [Any] else { return [] }
        var columns: [(name: String, values: [Double?])] = []
        for item in data {
            guard let d = item as? [String: Any] else { continue }
            for (name, raw) in d {
                let list = raw as? [Any] ?? [raw]
                columns.append((name, list.map { As11Message.number($0) }))
            }
        }
        let n = columns.map(\.values.count).max() ?? 0
        guard n > 0 else { return [] }
        let intervalMs = p["intervalMs"].flatMap { As11Message.number($0) } ?? Double(sampleIntervalMs)
        return (0..<n).map { i in
            var s = CpapSample()
            for c in columns where i < c.values.count { _ = set(&s, name: c.name, value: sane(c.values[i])) }
            return CpapStreamSample(ageSeconds: Double(n - 1 - i) * intervalMs / 1000, sample: s)
        }
    }
}

public enum CpapState: String, Equatable, Sendable {
    case unknown, running, leaking, stopped, unreachable

    public var title: String {
        switch self {
        case .unknown: "等待數值"
        case .running: "送氣中"
        case .leaking: "面罩大量漏氣"
        case .stopped: "已停止治療"
        case .unreachable: "藍牙斷線"
        }
    }
}

/// 從呼吸器數值推定治療狀態（設計文件「判斷規則」）。
/// - 送氣中：面罩壓 ≥ cpapRunPressure 連續 cpapRunSeconds。
/// - 大量漏氣：送氣中且漏氣 ≥ cpapLeakHigh 連續 cpapLeakSeconds；漏氣低於門檻 8 成連續 10 秒才回到送氣中。
/// - 已停止：之前送氣中，面罩壓 < cpapStopPressure 或沒有數值，連續 cpapStopSeconds（兩門檻之間維持原狀）；
///   或送氣中完全收不到資料 2 × cpapStopSeconds（停機後機器可能不再傳）。
/// - 斷線：連續 cpapLostSeconds 沒有資料；之後收到資料就回到原判斷。
/// - 資料中斷超過 10 秒，各計時重來。
public struct CpapDetector: Sendable {
    let settings: AlarmSettings
    let startedAt: Double
    private var known: CpapState = .unknown
    private var unreachable = false
    private var lastDataAt: Double?
    private var highSince: Double?
    private var lowSince: Double?
    private var leakSince: Double?
    private var leakLowSince: Double?
    private var rrLowSince: Double?
    private var rrOkSince: Double?
    /// 送氣中但量不到呼吸（呼吸次數 < cpapRrLow 連續 cpapRrLowSeconds）。鼻枕離開鼻孔但面罩仍在臉上時，
    /// 壓力不掉、漏氣也不一定高，只有呼吸次數會變 0（2026-12-17 實際發生 49 分鐘）。
    public private(set) var noBreath = false
    static let gapSeconds: Double = 10
    static let rrRecoverMargin = 2.0
    static let rrRecoverSeconds: Double = 10
    static let leakRecoverSeconds: Double = 10
    static let leakRecoverRatio = 0.8

    public init(settings: AlarmSettings, startedAt: Double) {
        self.settings = settings
        self.startedAt = startedAt
    }

    public var state: CpapState { unreachable ? .unreachable : known }

    @discardableResult
    public mutating func feed(_ sample: CpapSample, at t: Double) -> CpapState {
        let s = settings
        if let last = lastDataAt, t - last > Self.gapSeconds { resetTimers() }
        lastDataAt = t
        unreachable = false
        let delivering = known == .running || known == .leaking
        if let p = sample.maskPressure, p >= s.cpapRunPressure {
            lowSince = nil
            let since = highSince ?? t
            highSince = since
            if !delivering, t - since >= s.cpapRunSeconds {
                known = .running
                leakSince = nil
            }
        } else if (sample.maskPressure ?? 0) < s.cpapStopPressure {
            highSince = nil
            if delivering {
                let since = lowSince ?? t
                lowSince = since
                if t - since >= s.cpapStopSeconds {
                    known = .stopped
                    lowSince = nil
                    leakSince = nil
                }
            }
        } else {
            highSince = nil
            lowSince = nil
        }
        updateBreathing(sample.respRate, at: t)
        if known == .running || known == .leaking, let leak = sample.leak {
            if leak >= s.cpapLeakHigh {
                leakLowSince = nil
                let since = leakSince ?? t
                leakSince = since
                if t - since >= s.cpapLeakSeconds { known = .leaking }
            } else {
                leakSince = nil
                if known == .leaking, leak < s.cpapLeakHigh * Self.leakRecoverRatio {
                    let since = leakLowSince ?? t
                    leakLowSince = since
                    if t - since >= Self.leakRecoverSeconds {
                        known = .running
                        leakLowSince = nil
                    }
                } else {
                    leakLowSince = nil
                }
            }
        }
        return state
    }

    private mutating func updateBreathing(_ rr: Double?, at t: Double) {
        guard known == .running || known == .leaking else {
            noBreath = false
            rrLowSince = nil
            rrOkSince = nil
            return
        }
        guard let rr else { return }  // 沒有數值：不累積也不歸零
        let s = settings
        if rr < s.cpapRrLow {
            rrOkSince = nil
            let since = rrLowSince ?? t
            rrLowSince = since
            if t - since >= s.cpapRrLowSeconds { noBreath = true }
        } else {
            rrLowSince = nil
            if noBreath, rr >= s.cpapRrLow + Self.rrRecoverMargin {
                let since = rrOkSince ?? t
                rrOkSince = since
                if t - since >= Self.rrRecoverSeconds {
                    noBreath = false
                    rrOkSince = nil
                }
            } else {
                rrOkSince = nil
            }
        }
    }

    private mutating func resetTimers() {
        highSince = nil
        lowSince = nil
        leakSince = nil
        leakLowSince = nil
        rrLowSince = nil
        rrOkSince = nil
    }

    /// 每秒呼叫：判斷是否太久沒收到資料。
    @discardableResult
    public mutating func check(at t: Double) -> CpapState {
        let silent = t - (lastDataAt ?? startedAt)
        if known == .running || known == .leaking, lastDataAt != nil, silent >= 2 * settings.cpapStopSeconds {
            known = .stopped
            noBreath = false
            resetTimers()
        }
        if !unreachable, silent >= settings.cpapLostSeconds {
            unreachable = true
            resetTimers()
        }
        return state
    }
}
