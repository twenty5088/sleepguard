import Foundation
import Security
import SleepGuardCore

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
    }

    private let folder: URL

    init(folderName: String) {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        folder = docs.appendingPathComponent(folderName, isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    func csvURL(_ name: String) -> URL { folder.appendingPathComponent(name + ".csv") }

    func save(_ log: NightLog, endedAt: Double, retention: Int) {
        let name = Self.name(for: log.startedAt)
        let raised = log.events.filter { if case .raised = $0.event { return true } else { return false } }.count
        let summary = Summary(name: name, startedAt: log.startedAt, endedAt: endedAt, minSpO2: log.minSpO2, eventCount: raised)
        try? Data(log.csv().utf8).write(to: csvURL(name), options: .atomic)
        if let data = try? JSONEncoder().encode(summary) {
            try? data.write(to: folder.appendingPathComponent(name + ".json"), options: .atomic)
        }
        prune(keep: retention)
    }

    func list() -> [Summary] {
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        return files.filter { $0.pathExtension == "json" }
            .compactMap { try? JSONDecoder().decode(Summary.self, from: Data(contentsOf: $0)) }
            .sorted { $0.startedAt > $1.startedAt }
    }

    private func prune(keep: Int) {
        for s in list().dropFirst(max(keep, 1)) {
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

/// Tapo 帳密存在 Keychain（只在本機、不進紀錄）；插座 IP 存在 UserDefaults。
@MainActor
final class CredentialStore {
    struct Credentials: Equatable {
        var host: String
        var email: String
        var password: String
        var isComplete: Bool { !host.isEmpty && !email.isEmpty && !password.isEmpty }
    }

    private let service = "sleepguard.tapo"
    private let hostKey = "tapoHost"

    func load() -> Credentials? {
        let host = UserDefaults.standard.string(forKey: hostKey) ?? ""
        let email = read("email") ?? ""
        let password = read("password") ?? ""
        if host.isEmpty && email.isEmpty && password.isEmpty { return nil }
        return Credentials(host: host, email: email, password: password)
    }

    func save(_ c: Credentials) {
        UserDefaults.standard.set(c.host.trimmingCharacters(in: .whitespaces), forKey: hostKey)
        write("email", c.email.trimmingCharacters(in: .whitespaces))
        write("password", c.password)
    }

    private func query(_ account: String) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: service,
         kSecAttrAccount as String: account]
    }

    private func read(_ account: String) -> String? {
        var q = query(account)
        q[kSecReturnData as String] = true
        q[kSecMatchLimit as String] = kSecMatchLimitOne
        var out: CFTypeRef?
        guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess, let data = out as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    private func write(_ account: String, _ value: String) {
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
}
