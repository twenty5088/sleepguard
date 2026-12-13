/// 手機藍牙連呼吸器時，監控頁顯示的狀態用詞。
public enum CpapConnectText {
    public static let trying = ""

    /// 連線要求送出後等了 `seconds` 秒還沒連上：nil＝繼續顯示「嘗試連線中」。
    public static func afterWaiting(seconds: Double) -> String? { nil }
}
