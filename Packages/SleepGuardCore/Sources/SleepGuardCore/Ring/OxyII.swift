/// O2Ring S（Wellue T8520）OxyII 藍牙協定的封包編解碼。
/// 參考 nglessner/o2ring-s-protocol（MIT）。封包：`A5 cmd ~cmd flag seq len_lo len_hi payload crc8`。
///
/// 安全：只允許送 `0x04`（讀即時值）。`0xE3` 會清除戒指所有紀錄、`0xEE` 會讓戒指關機到插 USB 才醒，
/// 其他指令也可能改變戒指設定，所以一律禁止。
public enum OxyII {
    public static let opLive: UInt8 = 0x04
    public static let allowedOpcodes: Set<UInt8> = [opLive]

    public static let serviceUUID = "E8FB0001-A14B-98F9-831B-4E2941D01248"
    public static let writeUUID = "E8FB0002-A14B-98F9-831B-4E2941D01248"
    public static let notifyUUID = "E8FB0003-A14B-98F9-831B-4E2941D01248"
    public static let namePrefixes = ["S8-AW", "T8520"]

    /// CRC-8，多項式 0x07、初值 0、不反轉、不 xorout。
    public static func crc8(_ bytes: [UInt8]) -> UInt8 {
        var crc: UInt8 = 0
        for b in bytes {
            crc ^= b
            for _ in 0..<8 {
                crc = (crc & 0x80) != 0 ? (crc << 1) ^ 0x07 : crc << 1
            }
        }
        return crc
    }

    /// 讀即時血氧／心率的請求封包。
    public static func liveRequest(seq: UInt8) -> [UInt8] {
        // opLive 一定在白名單內，不會丟錯。
        (try? encode(opcode: opLive, seq: seq)) ?? []
    }

    /// 組 App→裝置 的請求封包（空酬載）。白名單以外的指令丟 `OxyIIError.forbiddenOpcode`。
    public static func encode(opcode: UInt8, seq: UInt8) throws -> [UInt8] {
        guard allowedOpcodes.contains(opcode) else { throw OxyIIError.forbiddenOpcode(opcode) }
        let header: [UInt8] = [0xA5, opcode, ~opcode, 0x00, seq, 0x00, 0x00]
        return header + [crc8(header)]
    }
}

public enum OxyIIError: Error, Equatable, Sendable {
    case forbiddenOpcode(UInt8)
}

public struct OxyFrame: Equatable, Sendable {
    public let opcode: UInt8
    public let seq: UInt8
    public let payload: [UInt8]
}

/// 把藍牙通知（可能被切成多段、可能一次多個、前面可能有雜訊）組回完整封包。
public struct FrameAssembler: Sendable {
    /// 宣告長度超過這個值視為雜訊（實測 0x04 回覆約數百 bytes）。
    static let maxPayload = 4096
    private var buffer: [UInt8] = []
    public private(set) var badFrames = 0

    public init() {}

    public mutating func feed(_ bytes: [UInt8]) -> [OxyFrame] {
        buffer += bytes
        var frames: [OxyFrame] = []
        while true {
            guard let start = buffer.firstIndex(of: 0xA5) else { buffer.removeAll(); break }
            if start > 0 { buffer.removeFirst(start) }
            guard buffer.count >= 7 else { break }
            let opcode = buffer[1]
            let length = Int(buffer[5]) | Int(buffer[6]) << 8
            if buffer[2] != ~opcode || length > Self.maxPayload {
                // 標頭不可信：丟掉這個 0xA5，往後找下一個開頭。
                badFrames += 1
                buffer.removeFirst()
                continue
            }
            let total = 7 + length + 1
            guard buffer.count >= total else { break }
            let frame = Array(buffer[0..<total])
            buffer.removeFirst(total)
            if frame[total - 1] == OxyII.crc8(Array(frame[0..<(total - 1)])) {
                frames.append(OxyFrame(opcode: opcode, seq: frame[4], payload: Array(frame[7..<(7 + length)])))
            } else {
                badFrames += 1
            }
        }
        return frames
    }
}
