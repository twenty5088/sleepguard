/// 插座連線錯誤的白話說明（監控頁「呼吸器」那列）。
/// 插座只在家裡網路直接讀，用行動網路時一定讀不到，所以這幾種都說成「要連家裡 Wi‑Fi」。
public enum PlugErrorText {
    /// `code` 是 URLError 的代碼（例如 -1004）。
    public static func network(code: Int) -> String {
        switch code {
        case -1004, -1003, -1009, -1005: "讀不到插座：手機要連家裡 Wi‑Fi"
        case -1001: "讀不到插座（逾時）：請確認家裡 Wi‑Fi 與插座 IP"
        default: "讀不到插座（代碼 \(code)）"
        }
    }
}
