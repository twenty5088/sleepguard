import CoreBluetooth
import Foundation
import Observation
import SleepGuardCore

/// ResMed Air11（AirCurve 11）藍牙服務與特徵值。
@MainActor
enum As11Gatt {
    static let service = CBUUID(string: "FD56")
    static let tx = CBUUID(string: "A6220002-35F1-4B20-AFAE-CB089D2044AA")   // 手機 → 機器
    static let rx = CBUUID(string: "A6220003-35F1-4B20-AFAE-CB089D2044AA")   // 機器 → 手機（通知）
    static let namePrefix = "ResMed"
}

/// 用 CoreBluetooth 連呼吸器、讀即時治療數值（每 2 秒一筆）。
/// 安全：握手與指令都由 Core 的 As11Link 產生，只會送出白名單內的讀取類指令，不會改機器設定或啟停治療。
/// 模式：monitor＝監控時用已存的配對恢復連線；pair＝設定頁配對（等使用者輸入機器螢幕上的 4 位數）。
@MainActor
final class CpapClient: NSObject, CpapSource {
    enum Mode: Equatable {
        case monitor(device: UUID)
        case pair(device: UUID)
    }

    var onSample: ((CpapSample) -> Void)?
    var onReport: ((CpapReport) -> Void)?
    /// 這次連線上次要求前一晚報告的時間（nil＝還沒要過）。
    private var reportAskedAt: Date?
    static let reportInterval: TimeInterval = 600
    /// 握手階段變化（設定頁顯示「請輸入密碼」「配對成功」）。
    var onPhase: ((As11Link.Phase) -> Void)?
    private(set) var statusText = "準備中"

    private let store: CpapPairingStore
    private let mode: Mode
    private var central: CBCentralManager?
    private var peripheral: CBPeripheral?
    private var txChar: CBCharacteristic?
    private var writeType: CBCharacteristicWriteType = .withoutResponse
    private var writeQueue: [Data] = []
    private var link = As11Link(credentials: nil)
    private var running = false
    /// 配對確定失效時不再自動重連（避免整晚對機器送 RequestSession）。
    private var blocked = false
    /// 連續驗證失敗次數：偶發錯誤會重試，連續 3 次才認定配對失效（審查 I6）。
    private var authFailures = 0
    /// 連線失敗的連續次數，用來拉長重試間隔（審查 I4）。
    private var connectFailures = 0
    private var retryTask: Task<Void, Never>?
    private var connectedAt: Date?
    private var lastDataAt: Date?
    private var watchTask: Task<Void, Never>?
    /// 送出連線要求的時間（還沒連上）；等太久要說明可能被別的裝置連著。
    private var connectingSince: Date?

    init(store: CpapPairingStore, mode: Mode) {
        self.store = store
        self.mode = mode
    }

    func start() {
        running = true
        blocked = false
        authFailures = 0
        connectFailures = 0
        if isMonitor, store.credentials(for: targetID.uuidString) == nil {
            statusText = "尚未配對（設定 → 呼吸器藍牙）"
            blocked = true
        }
        if central == nil {
            central = CBCentralManager(delegate: self, queue: nil)
        } else {
            connectOrScan()
        }
        watchTask?.cancel()
        watchTask = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(5))
                self?.watch()
            }
        }
    }

    func stop() {
        running = false
        watchTask?.cancel(); watchTask = nil
        connectingSince = nil
        retryTask?.cancel(); retryTask = nil
        central?.stopScan()
        if let p = peripheral { central?.cancelPeripheralConnection(p) }
        peripheral = nil
        txChar = nil
        writeQueue = []
        statusText = "未連線"
    }

    /// 設定頁：使用者輸入機器螢幕上的 4 位數。
    func submitPasskey(_ code: String) {
        handle(link.submitPasskey(code))
    }

    // MARK: - 連線

    private var targetID: UUID {
        switch mode {
        case .monitor(let id), .pair(let id): id
        }
    }

    private var isMonitor: Bool {
        if case .monitor = mode { return true }
        return false
    }

    private func connectOrScan() {
        guard running, !blocked, let central, central.state == .poweredOn else { return }
        if let p = peripheral, p.state == .connected || p.state == .connecting { return }
        let id = targetID
        if let p = central.retrievePeripherals(withIdentifiers: [id]).first {
            connect(p)
        } else {
            statusText = "搜尋呼吸器中"
            central.scanForPeripherals(withServices: nil, options: nil)
        }
    }

    private func connect(_ p: CBPeripheral) {
        peripheral = p
        p.delegate = self
        statusText = CpapConnectText.trying
        connectedAt = nil
        connectingSince = Date()
        central?.connect(p, options: nil)
    }

    /// 每 5 秒：握手卡住 40 秒或串流中 30 秒沒資料，就斷線重連（監控模式）。
    private func watch() {
        if running, !blocked, let p = peripheral, p.state != .connected, let since = connectingSince,
           let text = CpapConnectText.afterWaiting(seconds: Date().timeIntervalSince(since)) {
            statusText = text
        }
        guard running, !blocked, let p = peripheral, p.state == .connected else { return }
        let now = Date()
        // 等使用者輸入配對碼時不算卡住。
        let stuck = link.phase != .streaming && link.phase != .awaitingPasskey
            && now.timeIntervalSince(connectedAt ?? now) > 40
        let silent = isMonitor && link.phase == .streaming && now.timeIntervalSince(lastDataAt ?? now) > 30
        if isMonitor, link.phase == .streaming, let asked = reportAskedAt,
           now.timeIntervalSince(asked) >= Self.reportInterval {
            askReport()
        }
        if stuck || silent {
            statusText = stuck ? "呼吸器沒有回應，重新連線" : "呼吸器停止傳送數值，重新連線"
            central?.cancelPeripheralConnection(p)
        }
    }

    /// failed＝連線請求被拒（不是連上後斷線）：要等一下再試，不能立刻重連。
    private func handleDisconnect(error: Error?, failed: Bool) {
        txChar = nil
        writeQueue = []
        connectedAt = nil
        let lastPhase = link.phase
        link = As11Link(credentials: nil)
        guard running, let p = peripheral else { return }
        if (error as? CBError)?.code == .peerRemovedPairingInformation {
            // 手機與機器的藍牙綁定被移除（例如 myAir 重新配對）：重試沒用，要重新配對。
            blocked = true
            statusText = "呼吸器已和別的裝置配對，請到設定重新配對"
        } else if case .failed(let msg) = lastPhase {
            statusText = msg
        } else {
            statusText = "斷線，重新連線中"
        }
        if case .pair = mode {
            onPhase?(.failed(blocked ? statusText : "連線中斷，請重新搜尋"))
            return
        }
        guard !blocked else { return }
        if failed {
            connectFailures += 1
            let delay = min(120.0, 5 * pow(2, Double(min(connectFailures - 1, 5))))
            retryTask?.cancel()
            retryTask = Task { @MainActor [weak self] in
                try? await Task.sleep(for: .seconds(delay))
                guard let self, !Task.isCancelled, self.running, !self.blocked, let p = self.peripheral else { return }
                if self.connectingSince == nil { self.connectingSince = Date() }
                self.central?.connect(p, options: nil)
            }
        } else {
            // iOS 的連線請求不會逾時：機器回到範圍內就會自動連上（背景也可以）。
            connectingSince = Date()
            central?.connect(p, options: nil)
        }
    }

    // MARK: - 握手與資料

    private func beginLink() {
        switch mode {
        case .monitor(let id): link = As11Link(credentials: store.credentials(for: id.uuidString))
        case .pair: link = As11Link(credentials: nil, pair: true)
        }
        lastDataAt = Date()
        reportAskedAt = nil
        handle(link.begin())
    }

    /// 讀前一晚報告（唯讀 Get）；回答會在 handle 裡交給 onReport。
    private func askReport() {
        reportAskedAt = Date()
        handle(link.requestReport())
    }

    private func handle(_ out: As11Link.Output) {
        if let c = out.paired {
            // 清單已滿（3 台）時不存：設定頁只讓已在清單的機器重新配對，這裡是第二道防線。
            if store.addPaired(id: targetID, bleName: peripheral?.name ?? "ResMed") {
                store.save(c, for: targetID.uuidString)
            }
        }
        for frame in out.send { enqueue(frame) }
        if !out.samples.isEmpty {
            lastDataAt = Date()
            for s in out.samples { onSample?(s.sample) }
        }
        if let r = out.report { onReport?(r) }
        if link.phase == .streaming {
            authFailures = 0
            connectFailures = 0
            if isMonitor, reportAskedAt == nil { askReport() }
        }
        if out.needsPairing, isMonitor {
            authFailures += 1
            if authFailures >= 3 {
                blocked = true
            } else if let p = peripheral {
                // 偶發的驗證錯誤：斷線後等重連再試一次。
                central?.cancelPeripheralConnection(p)
            }
        }
        statusText = Self.text(link.phase, last: out.samples.last?.sample)
        onPhase?(link.phase)
    }

    private static func text(_ phase: As11Link.Phase, last: CpapSample?) -> String {
        switch phase {
        case .idle: "準備中"
        case .pairing: "配對中"
        case .awaitingPasskey: "請輸入呼吸器螢幕上的 4 位數"
        case .resuming: "驗證配對中"
        case .starting: "開始讀取數值"
        case .streaming: last.map { "已連線：\($0.displayText)" } ?? "已連線"
        case .failed(let msg): msg
        }
    }

    /// 依連線允許的長度切段寫入；不需回應的寫入要等系統說可以送才送（避免丟資料）。
    private func enqueue(_ frame: [UInt8]) {
        guard let p = peripheral else { return }
        let size = max(20, p.maximumWriteValueLength(for: writeType))
        var i = 0
        while i < frame.count {
            writeQueue.append(Data(frame[i..<min(i + size, frame.count)]))
            i += size
        }
        flush()
    }

    private func flush() {
        guard let p = peripheral, let c = txChar, p.state == .connected else { return }
        while !writeQueue.isEmpty {
            if writeType == .withoutResponse, !p.canSendWriteWithoutResponse { return }
            p.writeValue(writeQueue.removeFirst(), for: c, type: writeType)
        }
    }
}

/// central 用 main queue 建立，回呼一定在主執行緒；用 @preconcurrency 讓方法直接屬於 MainActor。
extension CpapClient: @preconcurrency CBCentralManagerDelegate {
    func centralManagerDidUpdateState(_ central: CBCentralManager) {
        let state = central.state
        if state != .poweredOn, txChar != nil {
            txChar = nil
            writeQueue = []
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
        guard running, peripheral.identifier == targetID else { return }
        central.stopScan()
        connect(peripheral)
    }

    func centralManager(_ central: CBCentralManager, didConnect peripheral: CBPeripheral) {
        statusText = "已連線，讀取服務中"
        connectedAt = Date()
        connectingSince = nil
        peripheral.discoverServices([As11Gatt.service])
    }

    func centralManager(_ central: CBCentralManager, didFailToConnect peripheral: CBPeripheral, error: Error?) {
        handleDisconnect(error: error, failed: true)
    }

    func centralManager(_ central: CBCentralManager, didDisconnectPeripheral peripheral: CBPeripheral, error: Error?) {
        handleDisconnect(error: error, failed: false)
    }
}

extension CpapClient: @preconcurrency CBPeripheralDelegate {
    func peripheral(_ peripheral: CBPeripheral, didDiscoverServices error: Error?) {
        guard let s = peripheral.services?.first(where: { $0.uuid == As11Gatt.service }) else {
            statusText = "找不到呼吸器的資料服務（FD56）"
            return
        }
        peripheral.discoverCharacteristics([As11Gatt.tx, As11Gatt.rx], for: s)
    }

    func peripheral(_ peripheral: CBPeripheral, didDiscoverCharacteristicsFor service: CBService, error: Error?) {
        var rx: CBCharacteristic?
        for c in service.characteristics ?? [] {
            if c.uuid == As11Gatt.tx {
                txChar = c
                writeType = c.properties.contains(.writeWithoutResponse) ? .withoutResponse : .withResponse
            }
            if c.uuid == As11Gatt.rx { rx = c }
        }
        guard txChar != nil, let rx else { statusText = "找不到呼吸器的通訊通道"; return }
        peripheral.setNotifyValue(true, for: rx)
    }

    func peripheral(_ peripheral: CBPeripheral, didUpdateNotificationStateFor characteristic: CBCharacteristic,
                    error: Error?) {
        guard characteristic.uuid == As11Gatt.rx else { return }
        if let error {
            statusText = "無法訂閱呼吸器通知（\(error.localizedDescription)）"
            return
        }
        beginLink()
    }

    func peripheral(_ peripheral: CBPeripheral, didUpdateValueFor characteristic: CBCharacteristic, error: Error?) {
        guard characteristic.uuid == As11Gatt.rx, let data = characteristic.value else { return }
        handle(link.receive([UInt8](data)))
    }

    func peripheralIsReady(toSendWriteWithoutResponse peripheral: CBPeripheral) {
        flush()
    }
}

/// 設定頁：掃描附近的 ResMed 呼吸器（只看廣播，不連線）。
@Observable
@MainActor
final class CpapScanner: NSObject {
    struct Found: Identifiable, Equatable {
        let id: UUID
        let name: String
        var rssi: Int
    }

    private(set) var devices: [Found] = []
    private(set) var statusText = "準備中"
    private var central: CBCentralManager?

    func start() {
        devices = []
        if central == nil {
            central = CBCentralManager(delegate: self, queue: nil)
        } else {
            scan()
        }
    }

    func stop() {
        central?.stopScan()
        statusText = "已停止搜尋"
    }

    private func scan() {
        guard let central, central.state == .poweredOn else { return }
        statusText = "搜尋中…"
        central.scanForPeripherals(withServices: nil, options: [CBCentralManagerScanOptionAllowDuplicatesKey: true])
    }
}

extension CpapScanner: @preconcurrency CBCentralManagerDelegate {
    func centralManagerDidUpdateState(_ central: CBCentralManager) {
        switch central.state {
        case .poweredOn: scan()
        case .poweredOff: statusText = "藍牙未開啟"
        case .unauthorized: statusText = "未允許使用藍牙（請到設定開啟）"
        default: statusText = "藍牙準備中"
        }
    }

    func centralManager(_ central: CBCentralManager, didDiscover peripheral: CBPeripheral,
                        advertisementData: [String: Any], rssi RSSI: NSNumber) {
        let name = advertisementData[CBAdvertisementDataLocalNameKey] as? String ?? peripheral.name ?? ""
        let services = advertisementData[CBAdvertisementDataServiceUUIDsKey] as? [CBUUID] ?? []
        guard name.hasPrefix(As11Gatt.namePrefix) || services.contains(As11Gatt.service) else { return }
        let display = name.isEmpty ? "ResMed（沒有名稱）" : name
        if let i = devices.firstIndex(where: { $0.id == peripheral.identifier }) {
            devices[i].rssi = RSSI.intValue
        } else {
            devices.append(Found(id: peripheral.identifier, name: display, rssi: RSSI.intValue))
        }
    }
}
