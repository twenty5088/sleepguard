import Foundation

/// 呼吸器由誰連：手機藍牙或家裡電腦。
public enum CpapLink: String, Codable, Sendable {
    case phone, hub
}

/// 一台已配對的呼吸器（家裡最多 3 台：兒子、Kevin、太太）。
public struct CpapMachine: Codable, Equatable, Identifiable, Sendable {
    /// 手機看到的藍牙識別碼（UUID 字串，每支手機不同）。
    public let id: String
    /// 使用者取的名字（例如「兒子」）。
    public var name: String
    /// 機器廣播的藍牙名稱（例如「ResMed 791518」）。
    public var bleName: String
    /// 這台的狀況要不要響警報（可以多台）。
    public var alarms: Bool
    /// 這台的夜間紀錄要不要上傳到 Google Drive。
    public var upload: Bool
    /// 這台的警報聲；nil＝沿用設定頁的預設聲音。
    public var urgentSound: AlarmSound?
    public var warningSound: AlarmSound?
    /// 用手機藍牙連，還是由家裡電腦連（舊資料＝手機）。
    public var link: CpapLink = .phone
    /// 家裡電腦上的哪一台（電腦 machines.txt 的序號數字）；nil＝用 `tag`。
    /// iPhone 有時只看到「ResMed Device」，藍牙名稱沒有序號，就要手動指定。
    public var hubTag: String?

    public init(id: String, name: String, bleName: String, alarms: Bool = false, upload: Bool = false) {
        self.id = id
        self.name = name
        self.bleName = bleName
        self.alarms = alarms
        self.upload = upload
    }

    /// 這台實際的警報設定（沒選聲音的用 `defaults` 的緊急／注意聲音）。
    public func alarm(defaults: AlarmSettings) -> SourceAlarm {
        SourceAlarm(alarms: alarms, urgentSound: urgentSound ?? defaults.urgentSound,
                    warningSound: warningSound ?? defaults.warningSound)
    }

    /// 只記錄的機器：它的呼吸器警報都不響。
    public var mutedKinds: Set<AlarmKind> { alarms ? [] : AlarmKind.cpapKinds }

    /// 向家裡電腦要資料時用的代號。
    public var hubKey: String { hubTag ?? tag }

    /// 檔名用的短代號（只有 0-9 a-z，1…12 字）：藍牙名稱裡的數字；沒有數字就用識別碼前 8 碼。
    public var tag: String {
        let digits = String(bleName.filter { $0.isASCII && $0.isNumber })
        if !digits.isEmpty { return String(digits.suffix(12)) }
        let alnum = id.lowercased().filter { ($0 >= "0" && $0 <= "9") || ($0 >= "a" && $0 <= "z") }
        return alnum.isEmpty ? "cpap" : String(alnum.prefix(8))
    }

    private enum CodingKeys: String, CodingKey { case id, name, bleName, alarms, upload, urgentSound, warningSound, link, hubTag }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        bleName = try c.decodeIfPresent(String.self, forKey: .bleName) ?? "ResMed"
        name = try c.decodeIfPresent(String.self, forKey: .name) ?? bleName
        alarms = try c.decodeIfPresent(Bool.self, forKey: .alarms) ?? false
        upload = try c.decodeIfPresent(Bool.self, forKey: .upload) ?? false
        urgentSound = try? c.decodeIfPresent(AlarmSound.self, forKey: .urgentSound)
        link = (try? c.decodeIfPresent(CpapLink.self, forKey: .link)) ?? .phone
        hubTag = try? c.decodeIfPresent(String.self, forKey: .hubTag)
        warningSound = try? c.decodeIfPresent(AlarmSound.self, forKey: .warningSound)
    }
}

/// 呼吸器清單：新增、改名、警報、聲音與上傳勾選。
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

    /// 各台獨立：打開某台的警報不影響其他台。
    public mutating func setAlarms(_ id: String, on: Bool) {
        if let i = list.firstIndex(where: { $0.id == id }) { list[i].alarms = on }
    }

    public mutating func setSounds(_ id: String, urgent: AlarmSound, warning: AlarmSound) {
        guard let i = list.firstIndex(where: { $0.id == id }) else { return }
        list[i].urgentSound = urgent
        list[i].warningSound = warning
    }

    public mutating func setUpload(_ id: String, on: Bool) {
        if let i = list.firstIndex(where: { $0.id == id }) { list[i].upload = on }
    }

    /// 指定這台對應電腦上的哪一台（只留英數字；空白＝取消指定）。
    public mutating func setHubTag(_ id: String, to tag: String?) {
        guard let i = list.firstIndex(where: { $0.id == id }) else { return }
        let clean = String((tag ?? "").filter { $0.isASCII && ($0.isLetter || $0.isNumber) }.prefix(12))
        list[i].hubTag = clean.isEmpty ? nil : clean
    }

    /// 連線方式：手機藍牙或家裡電腦。
    public mutating func setLink(_ id: String, to link: CpapLink) {
        guard let i = list.firstIndex(where: { $0.id == id }) else { return }
        list[i].link = link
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

    public var alarmMachines: [CpapMachine] { list.filter(\.alarms) }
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
