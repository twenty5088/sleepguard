import Foundation

/// 連電腦要試的位址順序：記住的區網 → Gist 的區網（不同才加）→ Gist 的通道。
public enum HubRoute {
    public static func order(savedLAN: String?, location: HubLocation?) -> [String] {
        var out: [String] = []
        for raw in [savedLAN, location?.lan, location?.tunnel] {
            var u = (raw ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            while u.hasSuffix("/") { u.removeLast() }
            if !u.isEmpty, !out.contains(u) { out.append(u) }
        }
        return out
    }
}
