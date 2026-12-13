import Foundation

/// 译文缓存。
/// 成人片 / 短剧的台词重复率极高（同样的短句、同样的感叹反复出现），
/// 命中缓存时直接返回，等于零延迟；也顺便省掉在线 API 的钱。
final class TranslationCache {

    static let shared = TranslationCache()

    private var storage: [String: String] = [:]
    private var order: [String] = []
    private let limit = 400
    private let lock = NSLock()
    private(set) var hits = 0
    private(set) var misses = 0

    private init() {}

    /// 归一化：去掉标点、空白、长音符，日文全角半角统一，避免「同一句话不同标点」漏命中
    static func key(_ text: String, source: String, target: String, style: String) -> String {
        var normalized = text
            .replacingOccurrences(of: "　", with: "")
            .replacingOccurrences(of: " ", with: "")
            .replacingOccurrences(of: "\n", with: "")
        let dropables = "。、，．,.！!？?…‥「」『』（）()〜~ー-—"
        normalized.removeAll { dropables.contains($0) }
        return "\(source)>\(target)#\(style)#\(normalized)"
    }

    func value(for key: String) -> String? {
        lock.lock()
        defer { lock.unlock() }
        if let value = storage[key] {
            hits += 1
            return value
        }
        misses += 1
        return nil
    }

    func store(_ value: String, for key: String) {
        guard !value.isEmpty else { return }
        lock.lock()
        defer { lock.unlock() }
        if storage[key] == nil {
            order.append(key)
        }
        storage[key] = value
        while order.count > limit {
            let oldest = order.removeFirst()
            storage.removeValue(forKey: oldest)
        }
    }

    func clear() {
        lock.lock()
        defer { lock.unlock() }
        storage.removeAll()
        order.removeAll()
        hits = 0
        misses = 0
    }

    var count: Int {
        lock.lock()
        defer { lock.unlock() }
        return storage.count
    }
}
