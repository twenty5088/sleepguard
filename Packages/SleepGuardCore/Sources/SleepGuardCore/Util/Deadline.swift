import Foundation

/// 有時限的等待（紅燈階段的暫時實作：還沒有時限）。
public enum Deadline {
    public static func race<T: Sendable>(seconds: Double, fallback: T,
                                         _ operation: @escaping @Sendable () async -> T) async -> T {
        await operation()
    }
}
