import Foundation

/// 有時限的等待：時間到就回 `fallback`，不等工作做完（工作可能卡在不理會取消的同步呼叫裡）。
public enum Deadline {
    public static func race<T: Sendable>(seconds: Double, fallback: T,
                                         _ operation: @escaping @Sendable () async -> T) async -> T {
        let once = ResumeOnce<T>()
        return await withCheckedContinuation { (cont: CheckedContinuation<T, Never>) in
            once.set(cont)
            Task { once.resume(await operation()) }
            Task {
                try? await Task.sleep(for: .seconds(seconds))
                once.resume(fallback)
            }
        }
    }
}

/// 先到的那個結果才算數，後到的忽略。
private final class ResumeOnce<T: Sendable>: @unchecked Sendable {
    private let lock = NSLock()
    private var cont: CheckedContinuation<T, Never>?

    func set(_ c: CheckedContinuation<T, Never>) {
        lock.lock(); cont = c; lock.unlock()
    }

    func resume(_ value: T) {
        lock.lock(); let c = cont; cont = nil; lock.unlock()
        c?.resume(returning: value)
    }
}
