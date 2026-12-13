import Foundation
import SleepGuardCore

/// 家裡電腦的連線設定：區網位址、Gist ID 存 UserDefaults；密碼只存這支手機的鑰匙圈（UI 測試只放記憶體）。
@MainActor
final class HubConfigStore {
    /// nil＝UI 測試（全部只放記憶體，不碰鑰匙圈）。
    private let defaults: UserDefaults?
    private let keychain = KeychainItems(service: "sleepguard.hub")
    private var memory: [String: String] = [:]
    private var cachedPassword: String??

    init(defaults: UserDefaults) { self.defaults = defaults }

    init(testLAN: String, testPassword: String?) {
        defaults = nil
        memory["hub.lan"] = testLAN
        cachedPassword = .some(testPassword)
    }

    var lanURL: String {
        get { defaults?.string(forKey: "hub.lan") ?? memory["hub.lan"] ?? "" }
        set { if let defaults { defaults.set(newValue, forKey: "hub.lan") } else { memory["hub.lan"] = newValue } }
    }

    var gistID: String {
        get { defaults?.string(forKey: "hub.gist") ?? memory["hub.gist"] ?? "" }
        set { if let defaults { defaults.set(newValue, forKey: "hub.gist") } else { memory["hub.gist"] = newValue } }
    }

    var password: String? {
        if let cachedPassword { return cachedPassword }
        let p = keychain.read("password")
        cachedPassword = .some(p)
        return p
    }

    var hasPassword: Bool { !(password ?? "").isEmpty }

    /// 空字串＝清掉密碼。
    func setPassword(_ p: String) {
        if defaults != nil {
            if p.isEmpty { keychain.delete("password") } else { keychain.write("password", p) }
        }
        cachedPassword = .some(p.isEmpty ? nil : p)
    }
}

/// 正式版：用 URLSession 抓網址內容（不用快取、逾時由呼叫端決定）。
@MainActor
final class URLSessionHubFetcher: HubFetching {
    private let session: URLSession = {
        let c = URLSessionConfiguration.ephemeral
        c.requestCachePolicy = .reloadIgnoringLocalCacheData
        c.waitsForConnectivity = false
        return URLSession(configuration: c)
    }()

    func get(_ url: URL, timeout: Double) async throws -> String {
        var req = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: timeout)
        req.setValue("sleepguard-app", forHTTPHeaderField: "User-Agent")
        let got: (Data, URLResponse)
        do {
            got = try await session.data(for: req)
        } catch let e as URLError {
            throw HubError.unreachable(Self.describe(e))
        } catch {
            throw HubError.unreachable("連線失敗")
        }
        guard let h = got.1 as? HTTPURLResponse else { throw HubError.unreachable("沒有回應") }
        guard h.statusCode == 200 else { throw HubError.unreachable("HTTP \(h.statusCode)") }
        return String(decoding: got.0, as: UTF8.self)
    }

    private static func describe(_ e: URLError) -> String {
        switch e.code {
        case .timedOut: "逾時"
        case .notConnectedToInternet: "手機沒有網路"
        case .cannotConnectToHost, .cannotFindHost: "電腦沒開或中繼程式沒在跑"
        case .cancelled: "已取消"
        default: "連線失敗（\(e.code.rawValue)）"
        }
    }
}

/// 電腦那邊某台呼吸器的一次更新（或整體連不到的原因）。
enum HubUpdate {
    /// nil＝電腦有回應，但沒有這台。
    case machine(HubMachineState?, samples: [CpapSample])
    case failure(String)
}

/// 向家裡電腦拿兩台呼吸器的狀態與數值：先走區網、不行再走 Gist 裡的外部通道。
/// 有人訂閱時才輪詢；全部取消訂閱就停。
@MainActor
final class HubClient {
    private let config: HubConfigStore
    private let fetcher: HubFetching
    private let pollInterval: Duration
    private var subscribers: [UUID: (tag: String, handler: @MainActor (HubUpdate) -> Void)] = [:]
    private var loop: Task<Void, Never>?
    private var feed = HubFeed()
    /// 已送過第一筆的台（第一次只送最新一筆，免得 10 分鐘的舊數值同時湧進來）。
    private var primed: Set<String> = []
    private var keys: (password: String, keys: HubKeys)?
    private var location: HubLocation?
    private var lastGistRead: Double?
    /// 上次讀 Gist 的結果（同一組密碼與 Gist ID）：冷卻期間沿用，密碼不對就一直說密碼不對。
    private var lastGistResult: (password: String, id: String, result: LocationRefresh)?
    private var lastGood: String?
    /// 最近一次成功走的路（給畫面看）。
    private(set) var routeText = "尚未連線"

    /// Gist 每次最少隔多久重讀（GitHub 沒登入每小時 60 次）。
    static let gistCooldown: Double = 90

    init(config: HubConfigStore, fetcher: HubFetching, pollInterval: Duration) {
        self.config = config
        self.fetcher = fetcher
        self.pollInterval = pollInterval
    }

    func subscribe(tag: String, _ handler: @escaping @MainActor (HubUpdate) -> Void) -> UUID {
        let id = UUID()
        subscribers[id] = (tag, handler)
        if loop == nil {
            loop = Task { [weak self] in
                while !Task.isCancelled {
                    guard let self else { return }
                    await self.pollOnce()
                    try? await Task.sleep(for: self.pollInterval)
                }
            }
        }
        return id
    }

    func unsubscribe(_ id: UUID) {
        subscribers[id] = nil
        guard subscribers.isEmpty else { return }
        loop?.cancel()
        loop = nil
        feed = HubFeed()
        primed = []
    }

    /// 設定頁「測試連線」：問電腦 /v1/ping（可以馬上重讀 Gist）。
    func test() async -> String {
        guard let keys = await currentKeys() else { return Self.noPasswordText }
        let r: Result<Bool, HubError> = await viaRoutes(keys: keys, gistCooldown: 0) { base in
            guard let url = URL(string: base + "/v1/ping") else { throw HubError.unreachable("位址格式不對") }
            let body = try await self.fetcher.get(url, timeout: Self.timeout(base))
            let data = try HubCrypto.open(body.trimmingCharacters(in: .whitespacesAndNewlines), keys: keys)
            guard let o = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any], o["now"] != nil else {
                throw HubError.badReply
            }
            return true
        }
        switch r {
        case .success: return "連線成功：\(routeText)"
        case .failure(let e): return Self.text(e)
        }
    }

    /// 呼吸器設定頁「電腦上的哪一台」：問電腦有哪幾台（不要數值）。
    func machineList() async -> (list: [HubMachineChoice], error: String?) {
        guard let keys = await currentKeys() else { return ([], Self.noPasswordText) }
        let r: Result<HubSnapshot, HubError> = await viaRoutes(keys: keys, gistCooldown: Self.gistCooldown) { base in
            // since 給很大的數：只要清單，不要緩衝區裡的數值。
            guard let url = URL(string: base + "/v1/state?since=9999999999") else { throw HubError.unreachable("位址格式不對") }
            let body = try await self.fetcher.get(url, timeout: Self.timeout(base))
            let data = try HubCrypto.open(body.trimmingCharacters(in: .whitespacesAndNewlines), keys: keys)
            return try HubSnapshot.decode(data)
        }
        switch r {
        case .success(let s):
            var seen: Set<String> = []
            let list = s.machines.filter { seen.insert($0.tag).inserted }.map { HubMachineChoice(tag: $0.tag, name: $0.name) }
            return (list, nil)
        case .failure(let e): return ([], Self.text(e))
        }
    }

    // MARK: -

    private func pollOnce() async {
        guard let keys = await currentKeys() else {
            broadcast(.failure(Self.noPasswordText))
            return
        }
        let since = feed.since
        let r: Result<HubSnapshot, HubError> = await viaRoutes(keys: keys, gistCooldown: Self.gistCooldown) { base in
            guard let url = URL(string: base + "/v1/state?since=\(since)") else { throw HubError.unreachable("位址格式不對") }
            let body = try await self.fetcher.get(url, timeout: Self.timeout(base))
            let data = try HubCrypto.open(body.trimmingCharacters(in: .whitespacesAndNewlines), keys: keys)
            return try HubSnapshot.decode(data)
        }
        guard !Task.isCancelled, loop != nil else { return }
        switch r {
        case .success(let snap):
            var fresh: [String: [CpapSample]] = [:]
            for (tag, list) in feed.accept(snap) {
                // 電腦緩衝區裡超過 10 秒的樣本（例如電腦正在重連、手機剛開始看）不當成現在的數值。
                let samples = HubFeed.recent(list, now: snap.now)
                if primed.contains(tag) {
                    fresh[tag] = samples
                } else if let last = samples.last {
                    fresh[tag] = [last]
                    primed.insert(tag)
                }
            }
            var states: [String: HubMachineState] = [:]
            for m in snap.machines where states[m.tag] == nil { states[m.tag] = m }
            for sub in Array(subscribers.values) {
                sub.handler(.machine(states[sub.tag], samples: fresh[sub.tag] ?? []))
            }
        case .failure(let e):
            broadcast(.failure(Self.text(e)))
        }
    }

    private func broadcast(_ u: HubUpdate) {
        for sub in Array(subscribers.values) { sub.handler(u) }
    }

    /// 依序試每條路（上次成功的先試）；都不行就重讀 Gist（有冷卻時間），有新位址再試一輪。
    private func viaRoutes<T>(keys: HubKeys, gistCooldown: Double,
                              _ op: (String) async throws -> T) async -> Result<T, HubError> {
        var tried: Set<String> = []
        var authFailed = false
        var lastError = HubError.unreachable("還沒設定家裡電腦的位址（區網位址或 Gist ID）")
        for pass in 0..<2 {
            if pass == 1 {
                switch await refreshLocation(keys: keys, cooldown: gistCooldown) {
                case .changed: break
                case .auth: authFailed = true
                case .unchanged(let why): if let why { lastError = why }
                }
                if authFailed { break }
            }
            var routes = HubRoute.order(savedLAN: Self.normalizedLAN(config.lanURL), location: location)
            if let g = lastGood, let i = routes.firstIndex(of: g) {
                routes.remove(at: i)
                routes.insert(g, at: 0)
            }
            for base in routes where !tried.contains(base) {
                tried.insert(base)
                do {
                    let v = try await op(base)
                    lastGood = base
                    routeText = base.lowercased().hasPrefix("https://") ? "走外部通道" : "走家裡 Wi-Fi"
                    return .success(v)
                } catch HubError.auth {
                    authFailed = true
                } catch let e as HubError {
                    lastError = e
                } catch {
                    lastError = .unreachable("連線失敗")
                }
            }
        }
        return .failure(authFailed ? .auth : lastError)
    }

    private enum LocationRefresh {
        case changed
        case auth
        case unchanged(HubError?)
    }

    private func refreshLocation(keys: HubKeys, cooldown: Double) async -> LocationRefresh {
        let id = Self.normalizedGist(config.gistID)
        guard !id.isEmpty else { return .unchanged(nil) }
        let now = Date().timeIntervalSince1970
        let pw = config.password ?? ""
        if let last = lastGistRead, now - last < cooldown {
            if let c = lastGistResult, c.password == pw, c.id == id {
                if case .changed = c.result { return .unchanged(nil) }   // 新位址上次已經用過了
                return c.result
            }
            if lastGistResult == nil { return .unchanged(nil) }
        }
        lastGistRead = now
        let result = await readGist(id: id, keys: keys)
        lastGistResult = (pw, id, result)
        return result
    }

    private func readGist(id: String, keys: HubKeys) async -> LocationRefresh {
        guard let url = URL(string: "https://api.github.com/gists/\(id)") else {
            return .unchanged(.unreachable("Gist ID 格式不對"))
        }
        do {
            let body = try await fetcher.get(url, timeout: 10)
            guard let content = HubLocation.gistFileContent(Data(body.utf8)) else {
                return .unchanged(.unreachable("Gist 裡沒有電腦的位址"))
            }
            let loc = try HubLocation.decode(gistContent: content, keys: keys)
            let changed = loc.tunnel != location?.tunnel || loc.lan != location?.lan
            location = loc
            return changed ? .changed : .unchanged(nil)
        } catch HubError.auth {
            return .auth
        } catch let e as HubError {
            return .unchanged(e)
        } catch {
            return .unchanged(.unreachable("讀不到 Gist"))
        }
    }

    private func currentKeys() async -> HubKeys? {
        guard let p = config.password, !p.isEmpty else { return nil }
        if let k = keys, k.password == p { return k.keys }
        // PBKDF2 十萬次：放到背景算，算一次就記住。
        let made = await Task.detached { HubKeys(password: p) }.value
        keys = (p, made)
        return made
    }

    static let noPasswordText = "尚未設定家裡電腦密碼（設定 → 家裡電腦）"

    static func text(_ e: HubError) -> String {
        switch e {
        case .auth: "家裡電腦密碼不對"
        case .unreachable(let why): "連不到家裡電腦：\(why)"
        case .format, .badReply: "連不到家裡電腦：回覆格式不對"
        }
    }

    /// 區網比較快失敗、外部通道給久一點。
    static func timeout(_ base: String) -> Double { base.lowercased().hasPrefix("https://") ? 8 : 3 }

    /// 「192.168.1.10:8765」補成「http://192.168.1.10:8765」。
    static func normalizedLAN(_ s: String) -> String? {
        let t = s.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return nil }
        return t.contains("://") ? t : "http://" + t
    }

    /// 貼整個 Gist 網址也可以：取最後一段。
    static func normalizedGist(_ s: String) -> String {
        let t = s.trimmingCharacters(in: .whitespacesAndNewlines)
        let last = t.split(separator: "/").last.map(String.init) ?? ""
        return last.filter { $0.isASCII && ($0.isLetter || $0.isNumber) }
    }
}

/// 電腦上的一台（設定頁選「這台是電腦上的哪一台」用）。
struct HubMachineChoice: Identifiable, Hashable {
    let tag: String
    let name: String
    var id: String { tag }
    var label: String { name == tag || name.isEmpty ? tag : "\(name)（\(tag)）" }
}

/// 電腦那台呼吸器：數值與報告從家裡電腦來，介面跟藍牙那台一樣。
/// 連不到電腦時不送數值，照原本的斷線規則警報。
@MainActor
final class HubCpapSource: CpapSource {
    var onSample: ((CpapSample) -> Void)?
    var onReport: ((CpapReport) -> Void)?
    private(set) var statusText = "連線到家裡電腦中"
    private let tag: String
    private let hub: HubClient
    private var subscription: UUID?
    private var reportAt: Double?

    init(tag: String, hub: HubClient) {
        self.tag = tag
        self.hub = hub
    }

    func start() {
        guard subscription == nil else { return }
        subscription = hub.subscribe(tag: tag) { [weak self] u in self?.receive(u) }
    }

    func stop() {
        if let s = subscription { hub.unsubscribe(s) }
        subscription = nil
    }

    private func receive(_ u: HubUpdate) {
        switch u {
        case .failure(let text):
            statusText = text
        case .machine(.none, _):
            statusText = "家裡電腦沒有這台（序號 \(tag)）"
        case .machine(let m?, let samples):
            let s = m.statusText.isEmpty ? (m.status == .streaming ? "電腦已連線" : "電腦連線中") : m.statusText
            statusText = "\(s)（\(hub.routeText)）"
            for x in samples { onSample?(x) }
            if let r = m.report, let at = m.reportReadAt, at != reportAt {
                reportAt = at
                onReport?(r)
            }
        }
    }
}
