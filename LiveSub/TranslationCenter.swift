import Foundation
import SwiftUI
import Translation

/// 苹果端侧翻译（iOS 18+ Translation 框架）的调度器。
///
/// Translation 框架只允许在 SwiftUI 的 `.translationTask(...)` 里拿到 `TranslationSession`，
/// 所以这里把 session 缓存下来，再把「待翻译文本」排队串行处理，做到边听边译。
@MainActor
final class TranslationCenter: ObservableObject {

    /// 交给 ContentView 的 `.translationTask` 使用
    @Published private(set) var configuration: TranslationSession.Configuration?

    private var session: TranslationSession?
    private var currentKey: String = ""
    private var queue: [(text: String, continuation: CheckedContinuation<String, Error>)] = []
    private var pumping = false

    /// 语言对变了就重新配置，系统会加载 / 提示下载对应语言包
    func configure(source: String, target: String) {
        let key = "\(source)->\(target)"
        guard key != currentKey else { return }
        currentKey = key
        session = nil
        configuration = TranslationSession.Configuration(
            source: Locale.Language(identifier: source),
            target: Locale.Language(identifier: target)
        )
    }

    /// SwiftUI 在 `.translationTask` 里回调进来
    func attach(_ newSession: TranslationSession) {
        session = newSession
        pump()
    }

    func translate(_ text: String) async throws -> String {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "" }

        if session == nil {
            // 等 SwiftUI 把 session 交进来，最多 3 秒，避免界面卡死
            for _ in 0..<30 {
                if session != nil { break }
                try? await Task.sleep(nanoseconds: 100_000_000)
            }
        }
        guard session != nil else { throw LiveSubError.translationNotReady }

        return try await withCheckedThrowingContinuation { continuation in
            queue.append((trimmed, continuation))
            pump()
        }
    }

    private func pump() {
        guard !pumping, session != nil, !queue.isEmpty else { return }
        pumping = true

        Task { @MainActor [weak self] in
            guard let self else { return }
            while !self.queue.isEmpty {
                guard let session = self.session else { break }
                let job = self.queue.removeFirst()
                do {
                    let response = try await session.translate(job.text)
                    job.continuation.resume(returning: response.targetText)
                } catch {
                    job.continuation.resume(throwing: error)
                }
            }
            self.pumping = false
            if !self.queue.isEmpty { self.pump() }
        }
    }
}
