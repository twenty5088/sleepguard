import Foundation
import SleepGuardCore
import UIKit

/// 把當晚紀錄寫進 Kevin 在「檔案」App 選的資料夾（通常是 Google Drive App 裡的一個資料夾，由 Google Drive App 同步到雲端與電腦）。
/// 只記住資料夾的書籤（UserDefaults `uploadFolderBookmark`），不需要網址或金鑰。
@MainActor
final class FolderWriter: NightFolderWriting {
    nonisolated static let bookmarkKey = "uploadFolderBookmark"
    nonisolated static let reselect = "請重新選擇資料夾"
    nonisolated static let timedOut = "寫入逾時（Google Drive App 沒有回應，請打開它確認已登入）"
    static let timeoutSeconds = 20.0
    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    func choose(_ url: URL) -> Result<String, FolderError> {
        let ok = url.startAccessingSecurityScopedResource()
        defer { if ok { url.stopAccessingSecurityScopedResource() } }
        do {
            let data = try url.bookmarkData(options: [], includingResourceValuesForKeys: nil, relativeTo: nil)
            defaults.set(data, forKey: Self.bookmarkKey)
            return .success(url.lastPathComponent)
        } catch {
            return .failure(FolderError(message: "無法記住這個資料夾（\(error.localizedDescription)）"))
        }
    }

    func write(name: String, csv: String) async -> UploadReply {
        guard let bookmark = defaults.data(forKey: Self.bookmarkKey) else { return .failed(Self.reselect) }
        // 寫檔時 App 可能剛好被切到背景：申請一點背景時間，寫完（或時間到）就歸還。
        let time = BackgroundTime(name: "sleepguard.folderWrite")
        defer { time.end() }
        let data = Data(csv.utf8)
        // Google Drive App 沒回應時檔案協調會一直等：最多等 20 秒就回報失敗，讓之後的上傳照常排程。
        let fileName = name + ".csv"
        let outcome = await Deadline.race(seconds: Self.timeoutSeconds,
                                          fallback: Outcome(reply: .failed(Self.timedOut), refreshedBookmark: nil)) {
            await Task.detached(priority: .utility) {
                Self.writeFile(bookmark: bookmark, fileName: fileName, contents: data)
            }.value
        }
        if let refreshed = outcome.refreshedBookmark { defaults.set(refreshed, forKey: Self.bookmarkKey) }
        return outcome.reply
    }

    func writeTest() async -> UploadReply {
        let iso = NightLog.isoString(Date().timeIntervalSince1970, tzOffsetSeconds: TimeZone.current.secondsFromGMT())
        return await write(name: "sleepguard-test", csv: "睡眠守護寫入測試,\(iso)\n")
    }

    private struct Outcome: Sendable {
        let reply: UploadReply
        let refreshedBookmark: Data?
    }

    /// 解析書籤 → 取得資料夾權限 → 用 NSFileCoordinator 覆寫 `<name>.csv`（讓 Google Drive 的檔案提供者知道有新內容）。
    nonisolated private static func writeFile(bookmark: Data, fileName: String, contents: Data) -> Outcome {
        var stale = false
        guard let folder = try? URL(resolvingBookmarkData: bookmark, options: [], relativeTo: nil,
                                    bookmarkDataIsStale: &stale) else {
            return Outcome(reply: .failed(reselect), refreshedBookmark: nil)
        }
        guard folder.startAccessingSecurityScopedResource() else {
            return Outcome(reply: .failed(reselect), refreshedBookmark: nil)
        }
        defer { folder.stopAccessingSecurityScopedResource() }
        // 書籤過期（資料夾被搬動等）但還找得到：重建一份新的。
        let refreshed = stale ? try? folder.bookmarkData(options: [], includingResourceValuesForKeys: nil, relativeTo: nil) : nil
        let target = folder.appendingPathComponent(fileName)
        var coordError: NSError?
        var writeError: Error?
        NSFileCoordinator().coordinate(writingItemAt: target, options: .forReplacing, error: &coordError) { url in
            do { try contents.write(to: url, options: .atomic) } catch { writeError = error }
        }
        if let e = coordError ?? writeError.map({ $0 as NSError }) {
            if e.domain == NSCocoaErrorDomain, [NSFileNoSuchFileError, NSFileWriteNoPermissionError, NSFileReadNoSuchFileError].contains(e.code) {
                return Outcome(reply: .failed(reselect), refreshedBookmark: refreshed)
            }
            return Outcome(reply: .failed("寫入失敗（\(e.localizedDescription)）"), refreshedBookmark: refreshed)
        }
        return Outcome(reply: .ok, refreshedBookmark: refreshed)
    }
}

struct FolderError: Error, Equatable {
    let message: String
}

/// 背景時間：系統要收回時也會正確歸還，避免 App 被系統關掉。
@MainActor
private final class BackgroundTime {
    private var id: UIBackgroundTaskIdentifier = .invalid

    init(name: String) {
        id = UIApplication.shared.beginBackgroundTask(withName: name) { [weak self] in
            MainActor.assumeIsolated { self?.end() }
        }
    }

    func end() {
        guard id != .invalid else { return }
        UIApplication.shared.endBackgroundTask(id)
        id = .invalid
    }
}
