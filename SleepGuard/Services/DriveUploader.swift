import Foundation
import SleepGuardCore
import UIKit

/// 把夜間紀錄 POST 到 Kevin 的 Apps Script 網頁應用程式（Apps Script 存進 Google Drive）。
/// Apps Script 回 302 轉址到結果頁，URLSession 會自動跟過去。失敗只回報原因，不重試（下一輪再傳）。
@MainActor
final class DriveUploader: NightUploading {
    func ping(url: String, key: String) async -> UploadReply {
        await post(url, body: DriveUpload.pingBody(key: key))
    }

    func upload(url: String, key: String, name: String, csv: String) async -> UploadReply {
        // 停止監控後切到背景時，請系統讓上傳做完；時間到一定要結束，否則系統會終止 App。
        let token = BackgroundTaskToken()
        token.id = UIApplication.shared.beginBackgroundTask(withName: "night-upload") {
            Task { @MainActor in token.end() }
        }
        let reply = await post(url, body: DriveUpload.uploadBody(key: key, name: name, csv: csv))
        token.end()
        return reply
    }

    private func post(_ url: String, body: Data) async -> UploadReply {
        guard let u = URL(string: url) else { return .failed("網址格式不對") }
        var req = URLRequest(url: u, timeoutInterval: DriveUpload.timeoutSeconds)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = body
        do {
            let (data, resp) = try await URLSession.shared.data(for: req)
            return DriveUpload.reply(status: (resp as? HTTPURLResponse)?.statusCode, body: data)
        } catch {
            return DriveUpload.reply(status: nil, body: nil)
        }
    }
}

/// 背景工作的識別碼：正常結束或系統時間到，兩條路都只結束一次。
@MainActor
private final class BackgroundTaskToken {
    var id: UIBackgroundTaskIdentifier = .invalid

    func end() {
        guard id != .invalid else { return }
        UIApplication.shared.endBackgroundTask(id)
        id = .invalid
    }
}
