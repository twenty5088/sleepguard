import Foundation
import Security
import SleepGuardCore

/// 某台呼吸器最後一次讀到的前一晚報告與讀取時間。
struct CpapReportRecord: Codable, Equatable {
    let report: CpapReport
    let readAt: Double
}

/// 每台呼吸器最後一次的前一晚報告（UserDefaults，只在手機、不上傳）。
final class CpapReportStore {
    private let defaults: UserDefaults
    private let key = "cpapReports"

    init(defaults: UserDefaults = .standard) { self.defaults = defaults }

    func load() -> [String: CpapReportRecord] {
        guard let data = defaults.data(forKey: key),
              let r = try? JSONDecoder().decode([String: CpapReportRecord].self, from: data) else { return [:] }
        return r
    }

    func save(_ r: [String: CpapReportRecord]) {
        if let data = try? JSONEncoder().encode(r) { defaults.set(data, forKey: key) }
    }

    func reset() { defaults.removeObject(forKey: key) }
}

/// 警報設定存在 UserDefaults（JSON）。
@MainActor
final class SettingsStore {
    static let key = "alarmSettings"
    private let defaults: UserDefaults

    init(defaults: UserDefaults) { self.defaults = defaults }

    func load() -> AlarmSettings {
        guard let data = defaults.data(forKey: Self.key),
              let s = try? JSONDecoder().decode(AlarmSettings.self, from: data) else { return AlarmSettings() }
        return s
    }

    func save(_ s: AlarmSettings) {
        if let data = try? JSONEncoder().encode(s) { defaults.set(data, forKey: Self.key) }
    }

    func reset() { defaults.removeObject(forKey: Self.key) }
}

/// 每晚紀錄：Documents/<folder>/<yyyyMMdd-HHmm>.csv ＋同名 .json 摘要。只存在本機。
@MainActor
final class LogStore {
    struct Summary: Codable, Identifiable, Equatable {
        var id: String { name }
        let name: String
        let startedAt: Double
        let endedAt: Double
        let minSpO2: Int?
        let eventCount: Int
        /// 只記錄的呼吸器附檔：配對時取的名字（例如「Kevin」）；主檔為 nil。
        var machineName: String? = nil
        /// 這份有沒有呼吸器數值（舊紀錄沒有這欄＝nil）。
        var hasCpap: Bool? = nil
        /// 今晚誰戴血氧戒指（舊紀錄、沒開戒指＝nil）。
        var ringWearer: String? = nil
    }

    private let folder: URL

    init(folderName: String) {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        folder = docs.appendingPathComponent(folderName, isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    func csvURL(_ name: String) -> URL { folder.appendingPathComponent(name + ".csv") }

    /// `machine` 有值：只記錄的呼吸器附檔（檔名 `<主檔名>-<tag>`）。
    func save(_ log: NightLog, endedAt: Double, retention: Int, machine: CpapMachine? = nil, ringWearer: String? = nil) {
        let base = Self.name(for: log.startedAt)
        let name = machine.map { NightFileName.extra(base: base, tag: $0.tag) } ?? base
        let raised = log.events.filter { if case .raised = $0.event { return true } else { return false } }.count
        let summary = Summary(name: name, startedAt: log.startedAt, endedAt: endedAt, minSpO2: log.minSpO2, eventCount: raised,
                              machineName: machine?.name, hasCpap: log.rows.contains { $0.cpap != nil },
                              ringWearer: ringWearer)
        try? Data(log.csv().utf8).write(to: csvURL(name), options: .atomic)
        if let data = try? JSONEncoder().encode(summary) {
            try? data.write(to: folder.appendingPathComponent(name + ".json"), options: .atomic)
        }
        prune(keep: retention)
    }

    /// 在紀錄檔尾端補一列（例如意外中斷標記）；檔案不存在就不做。
    func appendLine(_ name: String, _ line: String) {
        guard let h = try? FileHandle(forWritingTo: csvURL(name)) else { return }
        defer { try? h.close() }
        _ = try? h.seekToEnd()
        try? h.write(contentsOf: Data(line.utf8))
    }

    /// 每晚的主檔（不含只記錄的呼吸器附檔）。
    func list() -> [Summary] { listAll().filter { !NightFileName.isExtra($0.name) } }

    /// 某晚的附檔（只記錄的呼吸器各一個）。
    func extras(of base: String) -> [Summary] {
        listAll().filter { NightFileName.isExtra($0.name) && NightFileName.base(of: $0.name) == base }
            .sorted { $0.name < $1.name }
    }

    /// 主檔＋附檔。
    func listAll() -> [Summary] {
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        return files.filter { $0.pathExtension == "json" }
            .compactMap { try? JSONDecoder().decode(Summary.self, from: Data(contentsOf: $0)) }
            .sorted { $0.startedAt > $1.startedAt }
    }

    /// 只保留最近 keep 晚；刪掉的那晚，附檔一起刪。
    private func prune(keep: Int) {
        let dropped = Set(list().dropFirst(max(keep, 1)).map(\.name))
        guard !dropped.isEmpty else { return }
        for s in listAll() where dropped.contains(NightFileName.base(of: s.name)) {
            try? FileManager.default.removeItem(at: csvURL(s.name))
            try? FileManager.default.removeItem(at: folder.appendingPathComponent(s.name + ".json"))
        }
    }

    static func name(for t: Double) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyyMMdd-HHmm"
        return f.string(from: Date(timeIntervalSince1970: t))
    }
}

/// 監控進行中的紀錄名稱：按開始時寫入、按停止時清掉。App 重開還留著，就代表上次監控被意外中斷。
@MainActor
final class ActiveNightStore {
    private let defaults: UserDefaults
    private let key = "monitoringNight"

    init(defaults: UserDefaults = .standard) { self.defaults = defaults }

    var name: String? {
        get { defaults.string(forKey: key) }
        set { defaults.set(newValue, forKey: key) }
    }

    func reset() { defaults.removeObject(forKey: key) }
}

/// Tapo 帳密存在 Keychain（只在本機、不進紀錄）；插座 IP 存在 UserDefaults。
@MainActor
final class CredentialStore {
    struct Credentials: Equatable {
        var host: String
        var email: String
        var password: String
        var isComplete: Bool { !host.isEmpty && !email.isEmpty && !password.isEmpty }
    }

    private let keychain = KeychainItems(service: "sleepguard.tapo")
    private let hostKey = "tapoHost"

    func load() -> Credentials? {
        let host = UserDefaults.standard.string(forKey: hostKey) ?? ""
        let email = keychain.read("email") ?? ""
        let password = keychain.read("password") ?? ""
        if host.isEmpty && email.isEmpty && password.isEmpty { return nil }
        return Credentials(host: host, email: email, password: password)
    }

    func save(_ c: Credentials) {
        UserDefaults.standard.set(c.host.trimmingCharacters(in: .whitespaces), forKey: hostKey)
        keychain.write("email", c.email.trimmingCharacters(in: .whitespaces))
        keychain.write("password", c.password)
    }
}

/// 呼吸器藍牙配對（最多 3 台）：每台的 clientId 與配對金鑰存 Keychain（account `<藍牙識別碼>.clientId`／`.key`，
/// 只在這支手機、不進紀錄、不上傳）；清單（名字、警報、上傳勾選）存 UserDefaults。
@MainActor
final class CpapPairingStore {
    private let keychain = KeychainItems(service: "sleepguard.cpap")
    private let defaults: UserDefaults
    private let listKey = "cpapMachines"
    // v48 單台版的舊資料（開 App 時轉成清單第一台）。
    private let legacyIDKey = "cpapPeripheralID"
    private let legacyNameKey = "cpapPeripheralName"

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        migrateLegacy()
    }

    var machines: CpapMachines {
        get {
            guard let data = defaults.data(forKey: listKey),
                  let m = try? JSONDecoder().decode(CpapMachines.self, from: data) else { return CpapMachines() }
            return m
        }
        set {
            if let data = try? JSONEncoder().encode(newValue) { defaults.set(data, forKey: listKey) }
        }
    }

    /// 已配對（清單內且 Keychain 有金鑰）的機器。
    var paired: [CpapMachine] { machines.list.filter { credentials(for: $0.id) != nil } }

    func update(_ change: (inout CpapMachines) -> Void) {
        var m = machines
        change(&m)
        machines = m
    }

    func credentials(for id: String) -> As11Credentials? {
        Self.decode(clientId: keychain.read(id + ".clientId"), keyHex: keychain.read(id + ".key"))
    }

    func save(_ c: As11Credentials, for id: String) {
        keychain.write(id + ".clientId", c.clientId)
        keychain.write(id + ".key", As11Hex.encode(c.key))
    }

    /// 配對成功時加入清單（已在清單只更新藍牙名稱）。清單已滿回 false。
    @discardableResult
    func addPaired(id: UUID, bleName: String) -> Bool {
        var m = machines
        let ok = m.upsert(id: id.uuidString, bleName: bleName)
        machines = m
        return ok
    }

    /// 只刪手機上的配對資料，不對機器送任何指令。
    func forget(_ id: String) {
        keychain.delete(id + ".clientId")
        keychain.delete(id + ".key")
        update { $0.remove(id) }
    }

    /// UI 測試用：直接放入清單（假機器不需要金鑰）。
    func replaceForUITest(_ m: CpapMachines) { machines = m }

    /// 轉移成功（新位置讀得回同一組金鑰）或確定沒有舊金鑰，才刪舊資料；
    /// Keychain 暫時讀不到（例如重開機後還沒解鎖）就留著，下次開 App 再試（審查 I2）。
    private func migrateLegacy() {
        guard let idString = defaults.string(forKey: legacyIDKey), let uuid = UUID(uuidString: idString) else { return }
        if let c = Self.decode(clientId: keychain.read("clientId"), keyHex: keychain.read("key")) {
            let name = defaults.string(forKey: legacyNameKey) ?? "ResMed"
            guard addPaired(id: uuid, bleName: name) else { return }
            save(c, for: uuid.uuidString)
            guard let back = credentials(for: uuid.uuidString), back.clientId == c.clientId, back.key == c.key else { return }
        } else if keychain.status("clientId") != errSecItemNotFound || keychain.status("key") != errSecItemNotFound {
            return
        }
        keychain.delete("clientId")
        keychain.delete("key")
        defaults.removeObject(forKey: legacyIDKey)
        defaults.removeObject(forKey: legacyNameKey)
    }

    private static func decode(clientId: String?, keyHex: String?) -> As11Credentials? {
        guard let clientId, !clientId.isEmpty, let keyHex,
              let key = As11Hex.decode(keyHex), key.count == 32 else { return nil }
        return As11Credentials(clientId: clientId, key: key)
    }
}

/// 一組 Keychain 項目（同一個 service，只存在這支手機、不同步到 iCloud）。
struct KeychainItems {
    let service: String

    private func query(_ account: String) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: service,
         kSecAttrAccount as String: account]
    }

    func read(_ account: String) -> String? {
        var q = query(account)
        q[kSecReturnData as String] = true
        q[kSecMatchLimit as String] = kSecMatchLimitOne
        var out: CFTypeRef?
        guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess, let data = out as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    func write(_ account: String, _ value: String) {
        let data = Data(value.utf8)
        let q = query(account)
        let status = SecItemUpdate(q as CFDictionary, [kSecValueData as String: data] as CFDictionary)
        if status == errSecItemNotFound {
            var add = q
            add[kSecValueData as String] = data
            add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
            SecItemAdd(add as CFDictionary, nil)
        }
    }

    func delete(_ account: String) {
        SecItemDelete(query(account) as CFDictionary)
    }

    /// 只查有沒有這個項目（不讀內容）：errSecItemNotFound＝確定沒有；其他錯誤＝暫時讀不到。
    func status(_ account: String) -> OSStatus {
        var q = query(account)
        q[kSecMatchLimit as String] = kSecMatchLimitOne
        return SecItemCopyMatching(q as CFDictionary, nil)
    }
}

/// 上傳到 Google Drive 的設定：網址與金鑰存 Keychain；開關、已上傳紀錄、狀態文字存 UserDefaults。
@MainActor
final class UploadStore {
    static let neverUploaded = "尚未上傳"
    private let keychain = KeychainItems(service: "sleepguard.upload")
    private let defaults: UserDefaults
    private let enabledKey = "uploadEnabled"
    private let uploadedKey = "uploadedNights"
    private let statusKey = "uploadStatus"
    private let methodKey = "uploadMethod"
    private let folderKey = "uploadFolderName"

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    /// 沒存過方式（v53 以前）：已填網址的沿用 Apps Script，其他人預設資料夾方式。
    func load() -> UploadConfig {
        let url = keychain.read("url") ?? ""
        let method = defaults.string(forKey: methodKey).flatMap(UploadMethod.init(rawValue:))
            ?? (url.isEmpty ? .folder : .appsScript)
        return UploadConfig(enabled: defaults.bool(forKey: enabledKey), method: method,
                            url: url, key: keychain.read("key") ?? "",
                            folderName: defaults.string(forKey: folderKey) ?? "")
    }

    func save(_ c: UploadConfig) {
        defaults.set(c.enabled, forKey: enabledKey)
        defaults.set(c.method.rawValue, forKey: methodKey)
        defaults.set(c.folderName, forKey: folderKey)
        keychain.write("url", c.url)
        keychain.write("key", c.key)
    }

    /// 紀錄名稱 → 上次成功上傳的時間（只留最新 30 筆）。
    var uploaded: [String: Double] {
        get { defaults.dictionary(forKey: uploadedKey) as? [String: Double] ?? [:] }
        set {
            let kept = newValue.sorted { $0.value > $1.value }.prefix(30)
            defaults.set(Dictionary(uniqueKeysWithValues: kept.map { ($0.key, $0.value) }), forKey: uploadedKey)
        }
    }

    var status: String {
        get { defaults.string(forKey: statusKey) ?? Self.neverUploaded }
        set { defaults.set(newValue, forKey: statusKey) }
    }

    func reset() {
        for k in [enabledKey, uploadedKey, statusKey, methodKey, folderKey, FolderWriter.bookmarkKey] {
            defaults.removeObject(forKey: k)
        }
        keychain.delete("url")
        keychain.delete("key")
    }
}
