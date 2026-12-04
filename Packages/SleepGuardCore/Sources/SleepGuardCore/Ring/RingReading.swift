/// 戒指一次即時讀值（0x04 回覆酬載的前 14 bytes，位置從酬載開頭算）。
public struct RingReading: Equatable, Sendable {
    /// 0＝沒戴、1＝配戴中、3＝檔案開啟中（仍戴著）。
    public let state: UInt8
    public let spo2: Int
    public let motion: Int
    public let heartRate: Int
    public let battery: Int

    public init(state: UInt8, spo2: Int, motion: Int, heartRate: Int, battery: Int) {
        self.state = state
        self.spo2 = spo2
        self.motion = motion
        self.heartRate = heartRate
        self.battery = battery
    }

    public var isWorn: Bool { state == 1 || state == 3 }
    /// 手指移動或剛戴上時戒指會給 0、127、255 等無效值；只有 50…100 視為有效。
    public var spo2Valid: Bool { (50...100).contains(spo2) }

    public static func parse(livePayload p: [UInt8]) -> RingReading? {
        guard p.count >= 14 else { return nil }
        return RingReading(state: p[5], spo2: Int(p[6]), motion: Int(p[7]), heartRate: Int(p[8]), battery: Int(p[13]))
    }
}
