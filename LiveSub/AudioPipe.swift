import Foundation

/// 主 App 与「屏幕广播扩展」之间的音频管道。
///
/// 扩展进程（ReplayKit Broadcast Upload）把系统音频重采样成 16kHz 单声道 Int16，
/// 每 100ms 写一个分片文件进 App Group 目录；主 App 定时把分片取走、删掉，喂给识别器。
/// 用「分片文件 + 原子写」代替自建共享内存，避免两个进程读写同一个环形缓冲时的竞争。
enum AudioPipe {

    /// 需要与 entitlements 里的 App Group 完全一致
    static let appGroupID = "group.com.livesub.subtitle"
    /// 管道里的采样率（扩展侧已经重采样，主 App 直接按这个格式还原 buffer）
    static let sampleRate: Double = 16_000

    private static let activeName = "broadcast.active"
    private static let dirName = "Pipe"

    // MARK: - 路径

    static var containerURL: URL? {
        FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: appGroupID)
    }

    static var directoryURL: URL? {
        guard let base = containerURL else { return nil }
        let url = base.appendingPathComponent(dirName, isDirectory: true)
        if !FileManager.default.fileExists(atPath: url.path) {
            try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        }
        return url
    }

    private static var activeURL: URL? {
        containerURL?.appendingPathComponent(activeName)
    }

    // MARK: - 广播状态（主 App 用来判断「有没有接上系统音频」）

    static var isBroadcastActive: Bool {
        guard let url = activeURL else { return false }
        return FileManager.default.fileExists(atPath: url.path)
    }

    static func markActive(_ on: Bool) {
        guard let url = activeURL else { return }
        if on {
            FileManager.default.createFile(atPath: url.path, contents: Data("1".utf8))
        } else {
            try? FileManager.default.removeItem(at: url)
        }
    }

    // MARK: - 写入（扩展侧调用）

    static func write(samples: [Int16]) {
        guard !samples.isEmpty, let dir = directoryURL else { return }
        let name = String(format: "c-%013.0f.pcm", Date().timeIntervalSince1970 * 1000)
        var data = Data(capacity: samples.count * 2)
        for sample in samples {
            var little = sample.littleEndian
            withUnsafeBytes(of: &little) { data.append(contentsOf: $0) }
        }
        try? data.write(to: dir.appendingPathComponent(name), options: .atomic)
    }

    // MARK: - 读取（主 App 侧调用）

    /// 取出目前所有分片并按时间顺序拼成一整段采样，读完即删
    static func drain() -> [Int16] {
        guard let dir = directoryURL,
              let names = try? FileManager.default.contentsOfDirectory(atPath: dir.path) else { return [] }
        let files = names.filter { $0.hasSuffix(".pcm") }.sorted()
        guard !files.isEmpty else { return [] }

        var result: [Int16] = []
        for name in files {
            let url = dir.appendingPathComponent(name)
            defer { try? FileManager.default.removeItem(at: url) }
            guard let data = try? Data(contentsOf: url), data.count >= 2 else { continue }
            let count = data.count / 2
            var buffer = [Int16](repeating: 0, count: count)
            _ = buffer.withUnsafeMutableBytes { data.copyBytes(to: $0) }
            // arm64 是小端，与扩展写入时的 Int16.littleEndian 一致，不需要再翻转
            result.append(contentsOf: buffer)
        }
        return result
    }

    static func purge() {
        guard let dir = directoryURL,
              let names = try? FileManager.default.contentsOfDirectory(atPath: dir.path) else { return }
        for name in names {
            try? FileManager.default.removeItem(at: dir.appendingPathComponent(name))
        }
    }
}
