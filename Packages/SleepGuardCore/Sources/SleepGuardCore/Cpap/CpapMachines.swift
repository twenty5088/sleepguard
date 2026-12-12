import Foundation

/// 一台已配對的呼吸器（家裡最多 3 台：兒子、Kevin、太太）。
public struct CpapMachine: Codable, Equatable, Identifiable, Sendable {
    /// 手機看到的藍牙識別碼（UUID 字串，每支手機不同）。
    public let id: String
    /// 使用者取的名字（例如「兒子」）。
    public var name: String
    /// 機器廣播的藍牙名稱（例如「ResMed 791518」）。
    public var bleName: String
    /// 這台的狀況要不要響警報（最多一台）。
    public var alarms: Bool
    /// 這台的夜間紀錄要不要上傳到 Google Drive。
    public var upload: Bool

    public init(id: String, name: String, bleName: String, alarms: Bool = false, upload: Bool = false) {
        self.id = id
        self.name = name
        self.bleName = bleName
        self.alarms = alarms
        self.upload = upload
    }

    /// 檔名用的短代號（只有 0-9 a-z，1…12 字）：藍牙名稱裡的數字；沒有數字就用識別碼前 8 碼。
    public var tag: String {
        let digits = String(bleName.filter { $0.isASCII && $0.isNumber })
        if !digits.isEmpty { return String(digits.suffix(12)) }
        let alnum = id.lowercased().filter { ($0 >= "0" && $0 <= "9") || ($0 >= "a" && $0 <= "z") }
        return alnum.isEmpty ? "cpap" : String(alnum.prefix(8))
    }

    private enum CodingKeys: String, CodingKey { case id, name, bleName, alarms, upload }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        bleName = try c.decodeIfPresent(String.self, forKey: .bleName) ?? "ResMed"
        name = try c.decodeIfPresent(String.self, forKey: .name) ?? bleName
        alarms = try c.decodeIfPresent(Bool.self, forKey: .alarms) ?? false
        upload = try c.decodeIfPresent(Bool.self, forKey: .upload) ?? false
    }
}

/// 呼吸器清單：新增、改名、警報與上傳勾選（警報最多一台）。
public struct CpapMachines: Codable, Equatable, Sendable {
    public static let maxCount = 3
    public private(set) var list: [CpapMachine]

    public init(list: [CpapMachine] = []) { self.list = list }

    /// 配對成功時呼叫。新機器：第一台預設警報＋上傳，之後的都不警報、不上傳。
    /// 已在清單中：只更新藍牙名稱，保留名字與勾選。清單已滿回 false。
    @discardableResult
    public mutating func upsert(id: String, bleName: String) -> Bool {
        if let i = list.firstIndex(where: { $0.id == id }) {
            list[i].bleName = bleName
            return true
        }
        guard list.count < Self.maxCount else { return false }
        let first = list.isEmpty
        list.append(CpapMachine(id: id, name: bleName, bleName: bleName, alarms: first, upload: first))
        return true
    }

    /// 打開某台的警報時，其他台自動關掉。
    public mutating func setAlarms(_ id: String, on: Bool) {
        for i in list.indices {
            if list[i].id == id { list[i].alarms = on } else if on { list[i].alarms = false }
        }
    }

    public mutating func setUpload(_ id: String, on: Bool) {
        if let i = list.firstIndex(where: { $0.id == id }) { list[i].upload = on }
    }

    /// 前後空白去掉；空字串不接受。
    public mutating func rename(_ id: String, to name: String) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let i = list.firstIndex(where: { $0.id == id }) else { return }
        list[i].name = trimmed
    }

    public mutating func remove(_ id: String) {
        list.removeAll { $0.id == id }
    }

    public func machine(_ id: String) -> CpapMachine? { list.first { $0.id == id } }

    public var alarmMachine: CpapMachine? { list.first { $0.alarms } }

    public var recordOnly: [CpapMachine] { list.filter { !$0.alarms } }

    /// 監控用的實際設定：沒有勾選警報的呼吸器時，呼吸器藍牙相關警報一律關閉。
    public func effective(_ settings: AlarmSettings) -> AlarmSettings {
        var s = settings
        s.cpapEnabled = settings.cpapEnabled && alarmMachine != nil
        return s
    }
}

/// 夜間紀錄檔名：主檔 `yyyyMMdd-HHmm`；只記錄的呼吸器附檔 `yyyyMMdd-HHmm-<tag>`。
public enum NightFileName {
    static let baseLength = 13

    public static func extra(base: String, tag: String) -> String { base + "-" + tag }

    public static func isExtra(_ name: String) -> Bool {
        name.count > baseLength + 1 && name[name.index(name.startIndex, offsetBy: baseLength)] == "-"
    }

    public static func base(of name: String) -> String {
        isExtra(name) ? String(name.prefix(baseLength)) : name
    }
}
