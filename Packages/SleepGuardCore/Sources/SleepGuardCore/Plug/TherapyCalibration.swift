import Foundation

/// 插座耗電校準：用「送氣中」的讀值推算門檻。
/// 以最低值為準（送氣中耗電起伏很大，實測 25–70 W），停止門檻至少 5 W（實測待機 2.5–3.6 W）。
public enum TherapyCalibration {
    public static let minStopWatts = 5.0

    public static func suggest(runningSamples: [Double]) -> (runWatts: Double, stopWatts: Double)? {
        guard let low = runningSamples.min() else { return nil }
        let stop = max(minStopWatts, round1(low * 0.2))
        let run = max(stop + 2, round1(low * 0.5))
        return (run, stop)
    }

    static func round1(_ x: Double) -> Double { (x * 10).rounded() / 10 }
}
