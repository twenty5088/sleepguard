import SleepGuardCore

/// 一晚假紀錄（2 小時，純計算、無個資）：UI 測試種資料與單元測試共用。
/// - 血氧平時 95～97，第 45～47 分鐘掉到 84。
/// - 插座平時 18 W，第 46～50 分鐘降到 3 W（呼吸器停止）。
public enum FakeNight {
    /// `ring: false`：整晚沒有戒指讀值（戒指關閉或沒電），只有插座耗電與呼吸器警報。
    /// `cpap: true`：加上呼吸器藍牙數值（每 2 秒）：第 40～45 分鐘大量漏氣、第 46～50 分鐘停止送氣。
    public static func make(startedAt s: Double, ring: Bool = true, cpap: Bool = false) -> NightLog {
        var log = NightLog(startedAt: s)
        for i in 0..<7200 {
            let t = s + Double(i)
            let spo2 = (2700..<2880).contains(i) ? 84 : 95 + i % 3
            if ring {
                log.append(reading: RingReading(state: 1, spo2: spo2, motion: 0, heartRate: 80, battery: 80), at: t)
            }
            if i % 5 == 0 { log.append(watts: (2760..<3000).contains(i) ? 3 : 18, at: t) }
            if cpap, i % 2 == 0 {
                let stopped = (2760..<3000).contains(i)
                let leak = (2400..<2700).contains(i) ? 1.5 : 0.1
                log.append(cpap: stopped ? CpapSample(maskPressure: 0)
                                         : CpapSample(maskPressure: 8, leak: leak, respRate: 14 + Double(i % 3),
                                                      tidalVolume: 0.45, minuteVent: 6.3), at: t)
            }
            if cpap {
                switch i {
                case 2420: log.append(event: .raised(.cpapMaskOff, detail: ""), at: t)
                case 2700: log.append(event: .recovered(.cpapMaskOff), at: t)
                default: break
                }
            }
            switch i {
            case 2705 where ring: log.append(event: .raised(.spo2Crit, detail: "SpO2 84%"), at: t)
            case 2780: log.append(event: .raised(.therapyStop, detail: ""), at: t)
            case 2885 where ring: log.append(event: .recovered(.spo2Crit), at: t)
            case 3010: log.append(event: .recovered(.therapyStop), at: t)
            default: break
            }
        }
        return log
    }
}
