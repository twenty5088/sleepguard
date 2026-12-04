import Foundation

/// 允許送給插座的方法（型別本身就是白名單：沒有任何能開關插座的方法）。
public enum TapoMethod: String, CaseIterable, Sendable {
    case getEnergyUsage = "get_energy_usage"
    case getCurrentPower = "get_current_power"
    case getDeviceInfo = "get_device_info"
}

public enum TapoError: Error, Equatable, Sendable {
    case deviceError(code: Int)
    case missingPower
    case badJSON
    case authFailed
}

public enum TapoMessages {
    public static func request(_ method: TapoMethod, timeMillis: Int64, terminalUUID: String) -> [UInt8] {
        // 手動組字串以固定欄位順序。terminalUUID 是 base64，只保留 base64 字元，避免破壞 JSON。
        let uuid = terminalUUID.filter { $0.isASCII && ($0.isLetter || $0.isNumber || "+/=".contains($0)) }
        return Array(#"{"method":"\#(method.rawValue)","request_time_milis":\#(timeMillis),"terminal_uuid":"\#(uuid)"}"#.utf8)
    }

    /// 解析耗電（瓦）。`get_energy_usage` 的 current_power 單位是 mW；`get_current_power` 的單位是 W。
    public static func parsePowerWatts(_ json: [UInt8], method: TapoMethod) throws -> Double {
        guard let obj = try? JSONSerialization.jsonObject(with: Data(json)) as? [String: Any] else {
            throw TapoError.badJSON
        }
        let code = (obj["error_code"] as? NSNumber)?.intValue ?? 0
        guard code == 0 else { throw TapoError.deviceError(code: code) }
        guard let result = obj["result"] as? [String: Any],
              let power = (result["current_power"] as? NSNumber)?.doubleValue else {
            throw TapoError.missingPower
        }
        return method == .getEnergyUsage ? power / 1000 : power
    }
}
