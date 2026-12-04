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
        p.writeValue(Data(OxyII.liveRequest(seq: seq)), for: c, type: .withoutResponse)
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

extension RingClient: CBCentralManagerDelegate {
    nonisolated func centralManagerDidUpdateState(_ central: CBCentralManager) {
        let state = central.state
        MainActor.assumeIsolated {
            switch state {
            case .poweredOn: connectOrScan()
            case .poweredOff: statusText = "藍牙未開啟"
            case .unauthorized: statusText = "未允許使用藍牙（請到設定開啟）"
            case .unsupported: statusText = "此裝置不支援藍牙"
            default: statusText = "藍牙準備中"
            }
        }
    }

    nonisolated func centralManager(_ central: CBCentralManager, didDiscover peripheral: CBPeripheral,
                                    advertisementData: [String: Any], rssi RSSI: NSNumber) {
        let name = advertisementData[CBAdvertisementDataLocalNameKey] as? String ?? peripheral.name
        let services = advertisementData[CBAdvertisementDataServiceUUIDsKey] as? [CBUUID] ?? []
        MainActor.assumeIsolated {
            guard running, matches(name: name, services: services) else { return }
            central.stopScan()
            scanFallback?.cancel()
            UserDefaults.standard.set(peripheral.identifier.uuidString, forKey: Self.savedIDKey)
            if let old = self.peripheral, old.identifier != peripheral.identifier { central.cancelPeripheralConnection(old) }
            connect(peripheral)
        }
    }

    nonisolated func centralManager(_ central: CBCentralManager, didConnect peripheral: CBPeripheral) {
        MainActor.assumeIsolated {
            statusText = "已連線，讀取服務中"
            peripheral.discoverServices([serviceUUID])
        }
    }

    nonisolated func centralManager(_ central: CBCentralManager, didFailToConnect peripheral: CBPeripheral, error: Error?) {
        MainActor.assumeIsolated { handleDisconnect() }
    }

    nonisolated func centralManager(_ central: CBCentralManager, didDisconnectPeripheral peripheral: CBPeripheral, error: Error?) {
        MainActor.assumeIsolated { handleDisconnect() }
    }
}

extension RingClient: CBPeripheralDelegate {
    nonisolated func peripheral(_ peripheral: CBPeripheral, didDiscoverServices error: Error?) {
        MainActor.assumeIsolated {
            guard let s = peripheral.services?.first(where: { $0.uuid == serviceUUID }) else {
                statusText = "找不到戒指的資料服務"
                return
            }
            peripheral.discoverCharacteristics([writeUUID, notifyUUID], for: s)
        }
    }

    nonisolated func peripheral(_ peripheral: CBPeripheral, didDiscoverCharacteristicsFor service: CBService, error: Error?) {
        MainActor.assumeIsolated {
            for c in service.characteristics ?? [] {
                if c.uuid == writeUUID { writeChar = c }
                if c.uuid == notifyUUID { peripheral.setNotifyValue(true, for: c) }
            }
            guard writeChar != nil else { statusText = "找不到戒指的寫入通道"; return }
            statusText = "已連線"
            onConnected?()
            sendPoll()
        }
    }

    nonisolated func peripheral(_ peripheral: CBPeripheral, didUpdateValueFor characteristic: CBCharacteristic, error: Error?) {
        guard let data = characteristic.value else { return }
        let bytes = [UInt8](data)
        MainActor.assumeIsolated {
            for frame in assembler.feed(bytes) where frame.opcode == OxyII.opLive {
                if let r = RingReading.parse(livePayload: frame.payload) { onReading?(r) }
            }
            sendPoll()
        }
    }
}
