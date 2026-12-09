/// 可選的警報聲。音檔放在 App 的 Resources（scripts/make_alarm_options.py 產生），每個 3 秒、循環播放。
public enum AlarmSound: String, Codable, CaseIterable, Sendable {
    case classic, ring, beep, siren, hilo, bell, marimba, birds

    /// 讀不到選定的音檔時改播這個。
    public static let fallback = AlarmSound.classic

    public var title: String {
        switch self {
        case .classic: "原本的嗶聲"
        case .ring: "電話鈴"
        case .beep: "鬧鐘嗶嗶"
        case .siren: "消防警報"
        case .hilo: "雙音警笛"
        case .bell: "鐘聲（較柔和）"
        case .marimba: "木琴旋律（較柔和）"
        case .birds: "小鳥（較柔和）"
        }
    }

    /// Resources 裡的 .wav 檔名（不含副檔名）。
    public var fileName: String { self == .classic ? "alarm" : "alarm_\(rawValue)" }
}
