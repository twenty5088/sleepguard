import AVFoundation
import Foundation
import SleepGuardCore
import UIKit

/// 開始監控前的檢查清單，以及主畫面常駐警告。
@MainActor
final class DeviceChecks: DeviceChecking {
    private let audio: AlarmPlayer
    private let credentials: CredentialStore
    private let cpapStore: CpapPairingStore

    init(audio: AlarmPlayer, credentials: CredentialStore, cpapStore: CpapPairingStore) {
        self.audio = audio
        self.credentials = credentials
        self.cpapStore = cpapStore
        UIDevice.current.isBatteryMonitoringEnabled = true
    }

    func preflight(settings: AlarmSettings) -> [PreflightItem] {
        var items: [PreflightItem] = []
        let battery = phoneBattery()
        items.append(PreflightItem(id: "charging", title: "手機接上充電器",
                                   detail: "整晚監控很耗電", ok: battery.map(\.charging)))
        let vol = audio.outputVolume
        items.append(PreflightItem(id: "volume", title: "媒體音量 50% 以上",
                                   detail: "目前 \(Int((vol * 100).rounded()))%，警報聲跟著媒體音量", ok: vol >= 0.5))
        items.append(PreflightItem(id: "speaker", title: "聲音從手機喇叭播放",
                                   detail: "接了藍牙耳機或喇叭時，警報會跑到那裡", ok: audio.outputIsBuiltInSpeaker))
        items.append(PreflightItem(id: "notify", title: "允許通知",
                                   detail: "看門狗（App 被關掉時的提醒）靠通知；請到 iOS 設定開啟", ok: audio.notificationsAllowed))
        if settings.plugEnabled {
            let ok = credentials.load()?.isComplete == true
            items.append(PreflightItem(id: "plugconfig", title: "插座連線已設定",
                                       detail: ok ? "IP 與 Tapo 帳密已填" : "尚未填 IP 或帳密：插座無法監控，會出現「插座連不上」警報", ok: ok))
        }
        let machines = cpapStore.machines
        if !machines.list.isEmpty {
            let names = machines.list.map { $0.alarms ? "\($0.name)（警報）" : "\($0.name)（只記錄）" }.joined(separator: "、")
            items.append(PreflightItem(id: "cpappair", title: "呼吸器藍牙已配對",
                                       detail: "\(names)（myAir App 要保持解除配對）", ok: true))
            // 配對資料不見的機器：響警報的會整晚響斷線（擋下）；只記錄的只會缺紀錄（提醒）。
            for m in machines.list where cpapStore.credentials(for: m.id) == nil {
                items.append(PreflightItem(id: "cpapcred-\(m.id)", title: "「\(m.name)」可以連線",
                                           detail: m.alarms ? "配對資料不見了，請重新配對，否則整晚會響「\(m.name)：呼吸器藍牙斷線」"
                                               : "配對資料不見了，請重新配對（只記錄，今晚不會有這台的紀錄）",
                                           ok: m.alarms ? false : nil))
            }
        }
        if !settings.anyAlarmOn(machines: machines) {
            items.append(PreflightItem(id: "noalarm", title: "今晚不會響任何警報",
                                       detail: "戒指、插座與每台呼吸器都設成只記錄（設定 → 裝置）", ok: nil))
        }
        if let days = Self.daysUntilProfileExpiry() {
            items.append(PreflightItem(id: "profile", title: "App 簽章有效",
                                       detail: "還有 \(days) 天到期（Sideloadly 會自動續簽）", ok: days > 2))
        }
        if settings.ringEnabled {
            items.append(PreflightItem(id: "vihealth", title: "手機 ViHealth App 已關閉",
                                       detail: "戒指同時只能連一台裝置", ok: nil))
        }
        if settings.plugEnabled {
            items.append(PreflightItem(id: "smartstop", title: "呼吸器 SmartStop 已開啟",
                                       detail: "拔面罩後機器要自動停機，插座才偵測得到", ok: nil))
        }
        items.append(PreflightItem(id: "focus", title: "睡眠專注模式允許「睡眠守護」",
                                   detail: "否則通知可能沒有聲音；警報音不受影響", ok: nil))
        items.append(PreflightItem(id: "swipe", title: "不要從多工畫面把 App 滑掉",
                                   detail: "滑掉後就無法監控；看門狗會在 3 分鐘後通知", ok: nil))
        return items
    }

    func warnings() -> [String] {
        var w: [String] = []
        if !audio.outputIsBuiltInSpeaker { w.append("聲音目前不是從手機喇叭播放，警報可能聽不到") }
        if let days = Self.daysUntilProfileExpiry(), days <= 2 {
            w.append("App 簽章 \(days) 天內到期，請用 Sideloadly 重新簽章，否則 App 會打不開")
        }
        return w
    }

    func phoneBattery() -> (level: Double, charging: Bool)? {
        let d = UIDevice.current
        guard d.batteryLevel >= 0 else { return nil }
        return (Double(d.batteryLevel), d.batteryState == .charging || d.batteryState == .full)
    }

    /// 讀取 embedded.mobileprovision 的 ExpirationDate（Sideloadly 簽章才有；模擬器沒有）。
    static func daysUntilProfileExpiry() -> Int? {
        guard let url = Bundle.main.url(forResource: "embedded", withExtension: "mobileprovision"),
              let raw = try? Data(contentsOf: url),
              let text = String(data: raw, encoding: .isoLatin1),
              let start = text.range(of: "<?xml"),
              let end = text.range(of: "</plist>") else { return nil }
        let xml = Data(text[start.lowerBound..<end.upperBound].utf8)
        guard let plist = try? PropertyListSerialization.propertyList(from: xml, format: nil) as? [String: Any],
              let expiry = plist["ExpirationDate"] as? Date else { return nil }
        return Int(expiry.timeIntervalSinceNow / 86400)
    }
}
