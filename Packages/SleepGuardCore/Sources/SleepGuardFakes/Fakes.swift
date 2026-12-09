import SleepGuardCore

/// 假裝置腳本：單元測試與 App 的 UI 測試模式共用。時間單位秒、從 0 開始。
public enum FakeInput: Sendable, Equatable {
    case ring(RingReading)
    case ringLost
    case watts(Double?)
}

public struct FakeStep: Sendable, Equatable {
    public let time: Double
    public let input: FakeInput
}

public enum FakeScenario {
    public static let duration = 600

    static func reading(_ spo2: Int, hr: Int = 82) -> RingReading {
        RingReading(state: 1, spo2: spo2, motion: 10, heartRate: hr, battery: 80)
    }

    /// 每秒一筆戒指讀值（spo2(t)），每 5 秒一筆插座耗電（watts(t)）。
    static func build(spo2: (Int) -> Int, watts: (Int) -> Double?) -> [FakeStep] {
        var steps: [FakeStep] = []
        for t in 0...duration {
            steps.append(FakeStep(time: Double(t), input: .ring(reading(spo2(t)))))
            if t % 5 == 0 { steps.append(FakeStep(time: Double(t), input: .watts(watts(t)))) }
        }
        return steps
    }

    public static let normalNight = build(spo2: { 96 + $0 % 3 }, watts: { _ in 22.5 })
    /// 100 秒起血氧掉到 86，持續 120 秒後回升。
    public static let lowSpO2 = build(spo2: { (100..<220).contains($0) ? 86 : 97 }, watts: { _ in 22.5 })
    /// 120 秒起呼吸器耗電掉到待機（模擬拔面罩後 SmartStop 停機）。
    public static let maskOff = build(spo2: { _ in 97 }, watts: { $0 < 120 ? 22.5 : 3.0 })   // 停機後回到待機約 3 W（實測）

    public static func named(_ name: String) -> [FakeStep] {
        switch name {
        case "lowSpO2": lowSpO2
        case "maskOff": maskOff
        default: normalNight
        }
    }
}
