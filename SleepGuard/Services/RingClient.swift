import CoreBluetooth
import Foundation
import SleepGuardCore

/// 用 CoreBluetooth 連 O2Ring S（OxyII 協定），每收到一筆回覆就再要下一筆（由回覆驅動，背景也能持續）。
/// 安全：只會送 `OxyII.liveRequest`（0x04），不會送任何其他指令。
@MainActor
final class RingClient: NSObject, RingSource {
    var onReading: ((RingReading) -> Void)?
    var onConnected: (() -> Void)?
    var onDisconnected: (() -> Void)?
    private(set) var statusText = "準備中"

    static let savedIDKey = "ringPeripheralID"
    private let serviceUUID = CBUUID(string: OxyII.serviceUUID)
    private let writeUUID = CBUUID(string: OxyII.writeUUID)
    private let notifyUUID = CBUUID(string: OxyII.notifyUUID)

    private var central: CBCentralManager?
    private var peripheral: CBPeripheral?
    private var writeChar: CBCharacteristic?
    private var writeType: CBCharacteristicWriteType = .withoutResponse
    private var assembler = FrameAssembler()
    private var seq: UInt8 = 0
    private var running = false
    private var lastSent = Date.distantPast
    private var pollTask: Task<Void, Never>?
    private var scanFallback: Task<Void, Never>?

    func start() {
        running = true
        if central == nil {
            central = CBCentralManager(delegate: self, queue: nil)
        } else {
            connectOrScan()
        }
        pollTask?.cancel()
        pollTask = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(500))
                self?.pollIfIdle()
            }
        }
    }

    func stop() {
        running = false
        pollTask?.cancel(); pollTask = nil
        scanFallback?.cancel(); scanFallback = nil
        central?.stopScan()
        if let p = peripheral { central?.cancelPeripheralConnection(p) }
        peripheral = nil
        writeChar = nil
        statusText = "未連線"
    }

    // MARK: -

    private func connectOrScan() {
        guard running, let central, central.state == .poweredOn else { return }
        if let p = peripheral, p.state == .connected || p.state == .connecting { return }
        if let s = UserDefaults.standard.string(forKey: Self.savedIDKey), let id = UUID(uuidString: s),
           let p = central.retrievePeripherals(withIdentifiers: [id]).first {
            connect(p)
            // 記住的戒指 15 秒內沒連上（例如戒指換了位址），同時開始掃描。
            scanFallback?.cancel()
            scanFallback = Task { @MainActor [weak self] in
                try? await Task.sleep(for: .seconds(15))
                guard let self, !Task.isCancelled, self.writeChar == nil else { return }
                self.scan()
            }
        } else {
            scan()
        }
    }

    private func scan() {
        guard let central, central.state == .poweredOn, !central.isScanning else { return }
        statusText = "搜尋戒指中（請戴上戒指、關閉 ViHealth）"
        central.scanForPeripherals(withServices: nil, options: [CBCentralManagerScanOptionAllowDuplicatesKey: false])
    }

    private func connect(_ p: CBPeripheral) {
        peripheral = p
        p.delegate = self
        statusText = "連線中"
        central?.connect(p, options: nil)
    }

    private func pollIfIdle() {
        guard writeChar != nil, Date().timeIntervalSince(lastSent) >= 1.5 else { return }
        sendPoll()
    }

    private func sendPoll() {
        guard let p = peripheral, let c = writeChar, p.state == .connected else { return }
        seq &+= 1
        p.writeValue(Data(OxyII.liveRequest(seq: seq)), for: c, type: writeType)
        lastSent = Date()
    }

    private func handleDisconnect() {
        writeChar = nil
        assembler = FrameAssembler()
        onDisconnected?()
        guard running, let p = peripheral else { return }
        statusText = "斷線，重新連線中"
        // iOS 的連線請求不會逾時：戒指回到範圍內就會自動連上（背景也可以）。
        central?.connect(p, options: nil)
    }

    private func matches(name: String?, services: [CBUUID]) -> Bool {
        if services.contains(serviceUUID) { return true }
        guard let name else { return false }
        return OxyII.namePrefixes.contains { name.hasPrefix($0) }
    }
}

/// central 用 main queue 建立，回呼一定在主執行緒；用 @preconcurrency 讓方法直接屬於 MainActor。
extension RingClient: @preconcurrency CBCentralManagerDelegate {
    func centralManagerDidUpdateState(_ central: CBCentralManager) {
        let state = central.state
        if state != .poweredOn, writeChar != nil {
            // 關閉藍牙時 iOS 不會送斷線回呼，要自己清掉（審查 M2）。
            writeChar = nil
            assembler = FrameAssembler()
            onDisconnected?()
        }
        switch state {
        case .poweredOn: connectOrScan()
        case .poweredOff: statusText = "藍牙未開啟"
        case .unauthorized: statusText = "未允許使用藍牙（請到設定開啟）"
        case .unsupported: statusText = "此裝置不支援藍牙"
        default: statusText = "藍牙準備中"
        }
    }

    func centralManager(_ central: CBCentralManager, didDiscover peripheral: CBPeripheral,
                                    advertisementData: [String: Any], rssi RSSI: NSNumber) {
        let name = advertisementData[CBAdvertisementDataLocalNameKey] as? String ?? peripheral.name
        let services = advertisementData[CBAdvertisementDataServiceUUIDsKey] as? [CBUUID] ?? []
        guard running, matches(name: name, services: services) else { return }
        central.stopScan()
        scanFallback?.cancel()
        UserDefaults.standard.set(peripheral.identifier.uuidString, forKey: Self.savedIDKey)
        if let old = self.peripheral, old.identifier != peripheral.identifier { central.cancelPeripheralConnection(old) }
        connect(peripheral)
    }

    func centralManager(_ central: CBCentralManager, didConnect peripheral: CBPeripheral) {
        statusText = "已連線，讀取服務中"
        peripheral.discoverServices([serviceUUID])
    }

    func centralManager(_ central: CBCentralManager, didFailToConnect peripheral: CBPeripheral, error: Error?) {
        handleDisconnect()
    }

    func centralManager(_ central: CBCentralManager, didDisconnectPeripheral peripheral: CBPeripheral, error: Error?) {
        handleDisconnect()
    }
}

extension RingClient: @preconcurrency CBPeripheralDelegate {
    func peripheral(_ peripheral: CBPeripheral, didDiscoverServices error: Error?) {
        guard let s = peripheral.services?.first(where: { $0.uuid == serviceUUID }) else {
            statusText = "找不到戒指的資料服務"
            return
        }
        peripheral.discoverCharacteristics([writeUUID, notifyUUID], for: s)
    }

    func peripheral(_ peripheral: CBPeripheral, didDiscoverCharacteristicsFor service: CBService, error: Error?) {
        for c in service.characteristics ?? [] {
            if c.uuid == writeUUID {
                writeChar = c
                writeType = c.properties.contains(.writeWithoutResponse) ? .withoutResponse : .withResponse
            }
            if c.uuid == notifyUUID { peripheral.setNotifyValue(true, for: c) }
        }
        guard writeChar != nil else { statusText = "找不到戒指的寫入通道"; return }
        statusText = "已連線"
        onConnected?()
        sendPoll()
    }

    func peripheral(_ peripheral: CBPeripheral, didUpdateValueFor characteristic: CBCharacteristic, error: Error?) {
        guard let data = characteristic.value else { return }
        let bytes = [UInt8](data)
        var gotLive = false
        for frame in assembler.feed(bytes) where frame.opcode == OxyII.opLive {
            gotLive = true
            if let r = RingReading.parse(livePayload: frame.payload) { onReading?(r) }
        }
        // 一個回覆會拆成多段通知；收到完整的 0x04 封包才要下一筆，避免請求暴增（審查 I1）。
        if gotLive { sendPoll() }
    }
}
