import Foundation

/// 電腦回報的某台呼吸器連線狀態。
public enum HubStatus: String, Equatable, Sendable {
    case streaming, connecting, failed, offline
}

/// 電腦收到的一批串流（StreamData 原樣轉成樣本）；t＝電腦收到的時間（秒）。
public struct HubBatch: Equatable, Sendable {
    public let t: Double
    public let samples: [CpapStreamSample]
}

/// 電腦回報的某台呼吸器。
public struct HubMachineState: Equatable, Sendable {
    public let tag: String
    public let name: String
    public let status: HubStatus
    public let statusText: String
    public let batches: [HubBatch]
    public let report: CpapReport?
    public let reportReadAt: Double?
}

/// `GET /v1/state` 解密後的內容。
public struct HubSnapshot: Equatable, Sendable {
    public let now: Double
    public let machines: [HubMachineState]

    public static func decode(_ json: Data) throws -> HubSnapshot {
        guard let o = (try? JSONSerialization.jsonObject(with: json)) as? [String: Any],
              let now = o["now"].flatMap({ As11Message.number($0) }),
              let list = o["machines"] as? [Any] else { throw HubError.badReply }
        let machines: [HubMachineState] = list.compactMap { item in
            guard let m = item as? [String: Any], let tag = m["tag"] as? String, !tag.isEmpty else { return nil }
            let batches: [HubBatch] = (m["batches"] as? [Any] ?? []).compactMap { b in
                guard let b = b as? [String: Any], let t = b["t"].flatMap({ As11Message.number($0) }),
                      let p = b["params"] as? [String: Any] else { return nil }
                return HubBatch(t: t, samples: CpapStream.samples(fromParams: p))
            }
            let rep = m["report"] as? [String: Any]
            return HubMachineState(
                tag: tag,
                name: m["name"] as? String ?? tag,
                status: (m["status"] as? String).flatMap(HubStatus.init(rawValue:)) ?? .offline,
                statusText: m["statusText"] as? String ?? "",
                batches: batches,
                report: (rep?["result"] as? [String: Any]).flatMap { CpapReport(result: $0) },
                reportReadAt: rep?["readAt"].flatMap { As11Message.number($0) })
        }
        return HubSnapshot(now: now, machines: machines)
    }
}

/// Gist 裡的「怎麼連到電腦」（加密）。
public struct HubLocation: Equatable, Sendable {
    public var tunnel: String?
    public var lan: String?
    public var at: Double

    public init(tunnel: String?, lan: String?, at: Double) {
        self.tunnel = tunnel
        self.lan = lan
        self.at = at
    }

    /// gistContent＝`sleepguard_hub.json` 的內容 `{"v":1,"box":"<信封>"}`。
    public static func decode(gistContent: String, keys: HubKeys) throws -> HubLocation {
        guard let o = (try? JSONSerialization.jsonObject(with: Data(gistContent.utf8))) as? [String: Any],
              let box = o["box"] as? String else { throw HubError.badReply }
        let plain = try HubCrypto.open(box, keys: keys)
        guard let p = (try? JSONSerialization.jsonObject(with: plain)) as? [String: Any] else { throw HubError.badReply }
        return HubLocation(tunnel: p["tunnel"] as? String, lan: p["lan"] as? String,
                           at: p["at"].flatMap { As11Message.number($0) } ?? 0)
    }

    /// GitHub `GET /gists/<id>` 回覆中某個檔案的內容。
    public static func gistFileContent(_ api: Data, file: String = "sleepguard_hub.json") -> String? {
        guard let o = (try? JSONSerialization.jsonObject(with: api)) as? [String: Any],
              let files = o["files"] as? [String: Any],
              let f = files[file] as? [String: Any] else { return nil }
        return f["content"] as? String
    }
}
