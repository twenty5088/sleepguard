import Foundation
import SleepGuardCore

/// 透過家中 Wi‑Fi 讀 Tapo P110M 的即時耗電（KLAP 協定）。只送讀取類方法，不會開關插座。
@MainActor
final class TapoClient: PlugSource {
    var onWatts: ((Double?) -> Void)?
    private(set) var lastError: String?
    private let transport: KlapTransport
    private let pollSeconds: Double
    private var method: TapoMethod = .getEnergyUsage
    private var task: Task<Void, Never>?

    init(host: String, email: String, password: String, pollSeconds: Double) {
        transport = KlapTransport(host: host, email: email, password: password)
        self.pollSeconds = min(max(pollSeconds, 2), 10)
    }

    func start() {
        task?.cancel()
        task = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                let w = await self.readOnce()
                self.onWatts?(w)
                try? await Task.sleep(for: .seconds(self.pollSeconds))
            }
        }
    }

    func stop() {
        task?.cancel()
        task = nil
    }

    /// 讀一次耗電（瓦）；失敗時重新 handshake 再試一次，仍失敗回 nil 並記錄原因。
    func readOnce() async -> Double? {
        for _ in 0..<2 {
            do {
                let w = try await read()
                lastError = nil
                return w
            } catch TapoError.missingPower where method == .getEnergyUsage {
                method = .getCurrentPower
            } catch {
                // 不在同一輪重試（避免拖長到 60 秒以上才回報）；下一輪會重新 handshake（審查 M5）。
                lastError = Self.describe(error)
                transport.reset()
                return nil
            }
        }
        return nil
    }

    private func read() async throws -> Double {
        let json = try await transport.call(method)
        return try TapoMessages.parsePowerWatts(json, method: method)
    }

    static func describe(_ error: Error) -> String {
        switch error {
        case TapoError.authFailed: "Tapo 帳號或密碼不對（或插座未開啟第三方相容性）"
        case TapoError.deviceError(let code): "插座回傳錯誤 \(code)"
        case TapoError.badJSON: "插座回應無法解讀"
        case TapoError.missingPower: "插座沒有提供耗電值"
        case let e as URLError where e.code == .timedOut: "連線逾時（請確認 IP 與 Wi‑Fi）"
        case let e as URLError: "網路錯誤：\(e.code.rawValue)"
        default: "未知錯誤"
        }
    }
}

/// KLAP 傳輸層：handshake1/2 取得 session，之後加密呼叫。session 24 小時內有效，這裡 20 小時就換新。
@MainActor
final class KlapTransport {
    private let base: URL?
    private let auth: [UInt8]
    private let urlSession: URLSession
    private var session: KlapSession?
    private var cookie: String?
    private var handshakeAt = Date.distantPast
    private let terminalUUID: String

    init(host: String, email: String, password: String) {
        base = URL(string: "http://\(host.trimmingCharacters(in: .whitespaces))/app")
        auth = Klap.authHash(email: email, password: password)
        let cfg = URLSessionConfiguration.ephemeral
        cfg.timeoutIntervalForRequest = 4
        cfg.httpCookieStorage = nil
        cfg.httpShouldSetCookies = false
        urlSession = URLSession(configuration: cfg)
        terminalUUID = Data((0..<16).map { _ in UInt8.random(in: 0...255) }).base64EncodedString()
    }

    func reset() { session = nil; cookie = nil }

    func call(_ m: TapoMethod) async throws -> [UInt8] {
        if session == nil || Date().timeIntervalSince(handshakeAt) > 20 * 3600 { try await handshake() }
        guard var s = session, let base else { throw TapoError.authFailed }
        let millis = Int64(Date().timeIntervalSince1970 * 1000)
        let (body, seq) = try s.encrypt(TapoMessages.request(m, timeMillis: millis, terminalUUID: terminalUUID))
        session = s
        var comps = URLComponents(url: base.appendingPathComponent("request"), resolvingAgainstBaseURL: false)
        comps?.queryItems = [URLQueryItem(name: "seq", value: String(seq))]
        guard let url = comps?.url else { throw TapoError.badJSON }
        let (data, status) = try await post(url, body: body)
        guard status == 200 else { session = nil; throw TapoError.deviceError(code: status) }
        return try s.decrypt(data, seq: seq)
    }

    private func handshake() async throws {
        guard let base else { throw TapoError.authFailed }
        cookie = nil
        let local = (0..<16).map { _ in UInt8.random(in: 0...255) }
        let (r1, s1, headers) = try await postWithHeaders(base.appendingPathComponent("handshake1"), body: local)
        guard s1 == 200, r1.count == 48 else { throw TapoError.authFailed }
        let remote = Array(r1[0..<16])
        guard Array(r1[16..<48]) == Klap.handshake1ServerHash(local: local, remote: remote, auth: auth) else {
            throw TapoError.authFailed
        }
        if let setCookie = headers, let range = setCookie.range(of: "TP_SESSIONID=") {
            let rest = setCookie[range.upperBound...]
            cookie = "TP_SESSIONID=" + String(rest.prefix { $0 != ";" && $0 != "," })
        }
        let (_, s2) = try await post(base.appendingPathComponent("handshake2"),
                                     body: Klap.handshake2Payload(local: local, remote: remote, auth: auth))
        guard s2 == 200 else { throw TapoError.authFailed }
        session = KlapSession(local: local, remote: remote, auth: auth)
        handshakeAt = Date()
    }

    private func post(_ url: URL, body: [UInt8]) async throws -> ([UInt8], Int) {
        let (d, s, _) = try await postWithHeaders(url, body: body)
        return (d, s)
    }

    private func postWithHeaders(_ url: URL, body: [UInt8]) async throws -> ([UInt8], Int, String?) {
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.httpBody = Data(body)
        req.setValue("application/octet-stream", forHTTPHeaderField: "Content-Type")
        if let cookie { req.setValue(cookie, forHTTPHeaderField: "Cookie") }
        let (data, resp) = try await urlSession.data(for: req)
        let http = resp as? HTTPURLResponse
        return ([UInt8](data), http?.statusCode ?? 0, http?.value(forHTTPHeaderField: "Set-Cookie"))
    }
}
