import Foundation

/// 電腦回報的某台呼吸器狀態。紅燈 stub。
public enum HubStatus: String, Equatable, Sendable {
    case streaming, connecting, failed, offline
}

public struct HubBatch: Equatable, Sendable {
    public let t: Double
    public let samples: [CpapStreamSample]
}

public struct HubMachineState: Equatable, Sendable {
    public let tag: String
    public let name: String
    public let status: HubStatus
    public let statusText: String
    public let batches: [HubBatch]
    public let report: CpapReport?
    public let reportReadAt: Double?
}

public struct HubSnapshot: Equatable, Sendable {
    public let now: Double
    public let machines: [HubMachineState]
    public static func decode(_ json: Data) throws -> HubSnapshot { HubSnapshot(now: 0, machines: []) }
}

public struct HubLocation: Equatable, Sendable {
    public var tunnel: String?
    public var lan: String?
    public var at: Double
    public init(tunnel: String?, lan: String?, at: Double) { self.tunnel = tunnel; self.lan = lan; self.at = at }
    public static func decode(gistContent: String, keys: HubKeys) throws -> HubLocation { HubLocation(tunnel: nil, lan: nil, at: 0) }
    public static func gistFileContent(_ api: Data, file: String = "sleepguard_hub.json") -> String? { nil }
}
