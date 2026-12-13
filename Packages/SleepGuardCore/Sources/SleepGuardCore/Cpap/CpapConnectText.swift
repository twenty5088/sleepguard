/// 手機藍牙連呼吸器時，監控頁顯示的狀態用詞。
/// 「連線中」容易被看成「已連上」；iOS 的連線要求不會逾時，呼吸器被別的裝置連著時會一直等。
public enum CpapConnectText {
    public static let trying = "嘗試連線中…"
    public static let giveUpSeconds: Double = 30

    /// 連線要求送出後等了 `seconds` 秒還沒連上：nil＝繼續顯示「嘗試連線中」。
    public static func afterWaiting(seconds: Double) -> String? {
        seconds >= giveUpSeconds ? "連不上：呼吸器可能正被家裡電腦或其他手機連著" : nil
    }
}
