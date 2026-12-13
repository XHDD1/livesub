import Foundation
import SwiftUI
import UIKit

/// 把「听」和「译」串起来：麦克风 → 识别 → 断句 → 翻译 → 字幕
@MainActor
final class SubtitleEngine: ObservableObject {

    @Published private(set) var lines: [SubtitleLine] = []
    @Published private(set) var partialOriginal: String = ""
    @Published private(set) var partialTranslation: String = ""
    @Published private(set) var level: Float = 0
    @Published private(set) var isRunning: Bool = false
    /// 一段时间没有新字幕就自动淡下去，看片时不刺眼
    @Published private(set) var dimmed: Bool = false
    @Published var errorMessage: String?
    /// 引擎内部状态（画中画里也会显示，方便在迅雷里直接看到卡在哪）
    @Published private(set) var statusText: String = ""

    let translator = TranslationCenter()

    private let speech = SpeechEngine()
    private var settings: AppSettings?
    private var previewTask: Task<Void, Never>?
    private var fadeTask: Task<Void, Never>?
    private var lastFinalText: String = ""
    private var pipTimer: Timer?

    // MARK: - 绑定

    func bind(_ settings: AppSettings) {
        self.settings = settings
        translator.configure(source: settings.sourceLanguageID, target: settings.targetLanguageID)
    }

    func applyLanguageChange() {
        guard let settings else { return }
        translator.configure(source: settings.sourceLanguageID, target: settings.targetLanguageID)
        if isRunning {
            stop()
            start()
        }
    }

    // MARK: - 启停

    func start() {
        guard let settings else { return }
        guard !isRunning else { return }

        errorMessage = nil
        partialOriginal = ""
        lastFinalText = ""

        translator.configure(source: settings.sourceLanguageID, target: settings.targetLanguageID)

        speech.onPartial = { [weak self] text in
            Task { @MainActor in self?.handlePartial(text) }
        }
        speech.onFinal = { [weak self] text in
            Task { @MainActor in self?.handleFinal(text) }
        }
        speech.onLevel = { [weak self] value in
            Task { @MainActor in self?.level = value }
        }
        speech.onStatus = { [weak self] text in
            Task { @MainActor in
                self?.statusText = text
                PiPSubtitleController.shared.setStatus(text)
            }
        }
        speech.onError = { [weak self] message in
            Task { @MainActor in
                self?.errorMessage = message
                self?.finishRunning()
            }
        }

        speech.start(localeID: settings.sourceLanguageID,
                     phrases: settings.phrases,
                     gain: Float(settings.gainBoost),
                     preferOnDevice: settings.recognitionEngine == .onDevice,
                     feed: settings.audioSource.feed)
        isRunning = true
        UIApplication.shared.isIdleTimerDisabled = true
        bumpActivity()
        if settings.pipEnabled {
            PiPSubtitleController.shared.start()
            // 引擎层兜底心跳：不依赖界面刷新，App 在后台也每秒把当前字幕重新画一遍
            pipTimer?.invalidate()
            pipTimer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in
                Task { @MainActor in self?.pushPiP() }
            }
        }
    }

    func stop() {
        pipTimer?.invalidate()
        pipTimer = nil
        speech.stop()
        previewTask?.cancel()
        previewTask = nil
        fadeTask?.cancel()
        fadeTask = nil
        dimmed = false
        partialTranslation = ""
        PiPSubtitleController.shared.stop()
        finishRunning()
    }

    func restart() {
        guard isRunning else { return }
        stop()
        start()
    }

    private func finishRunning() {
        isRunning = false
        level = 0
        UIApplication.shared.isIdleTimerDisabled = false
    }

    func clear() {
        lines.removeAll()
        partialOriginal = ""
        partialTranslation = ""
    }

    // MARK: - 识别结果

    /// 每来一段新字幕就取消淡出并重新计时
    private func bumpActivity() {
        if dimmed { dimmed = false }
        fadeTask?.cancel()
        guard let settings, settings.autoFadeSeconds > 0 else { return }
        let seconds = settings.autoFadeSeconds
        fadeTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
            guard !Task.isCancelled else { return }
            self?.dimmed = true
        }
    }

    private func handlePartial(_ text: String) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        partialOriginal = trimmed
        schedulePreviewTranslation(for: trimmed)
        pushPiP()
        bumpActivity()
    }

    private func handleFinal(_ text: String) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        partialOriginal = ""
        partialTranslation = ""
        previewTask?.cancel()
        previewTask = nil

        guard !trimmed.isEmpty else { return }
        guard trimmed != lastFinalText else { return }
        lastFinalText = trimmed

        let line = SubtitleLine(original: trimmed, isTranslating: true)
        lines.append(line)
        if lines.count > 120 { lines.removeFirst(lines.count - 120) }
        pushPiP()
        bumpActivity()

        let id = line.id
        Task { [weak self] in
            guard let self else { return }
            let result = await self.translate(trimmed)
            guard let index = self.lines.firstIndex(where: { $0.id == id }) else { return }
            if let result {
                self.lines[index].translation = result
                self.lines[index].failed = false
            } else {
                self.lines[index].failed = true
            }
            self.lines[index].isTranslating = false
            self.pushPiP()
        }
    }

    /// 说话过程中，停顿 0.4 秒就给一段「预览译文」，让对方感觉几乎没有延迟
    private func schedulePreviewTranslation(for text: String) {
        guard let settings, settings.translatePartialPreview else {
            partialTranslation = ""
            return
        }
        previewTask?.cancel()
        previewTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 400_000_000)
            guard let self, !Task.isCancelled else { return }
            guard let mapped = await self.translate(text), !Task.isCancelled else { return }
            self.partialTranslation = mapped
            self.pushPiP()
        }
    }

    // MARK: - 翻译

    func translate(_ text: String) async -> String? {
        guard let settings else { return nil }

        let styleKey = "\(settings.translatorKind.rawValue)-\(settings.translationStyle.rawValue)"
        let cacheKey = TranslationCache.key(text,
                                            source: settings.sourceLanguageID,
                                            target: settings.targetLanguageID,
                                            style: styleKey)

        // 同一句台词第二次出现时直接命中，等于 0 延迟
        if settings.cacheTranslations, let cached = TranslationCache.shared.value(for: cacheKey) {
            return cached
        }

        let context = contextLines(for: text)
        var result: String? = nil

        switch settings.translatorKind {
        case .apple:
            do {
                result = try await translator.translate(text)
            } catch {
                if !settings.apiKey.isEmpty,
                   let fallback = try? await RemoteTranslator.translate(text, settings: settings, context: context) {
                    result = fallback
                } else {
                    errorMessage = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
                    result = nil
                }
            }
        case .remote:
            do {
                result = try await RemoteTranslator.translate(text, settings: settings, context: context)
            } catch {
                errorMessage = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
                result = nil
            }
        }

        if let result, settings.cacheTranslations {
            TranslationCache.shared.store(result, for: cacheKey)
        }
        return result
    }

    /// 上一两句原文（去掉当前这句），给在线翻译做上下文
    private func contextLines(for text: String) -> [String] {
        lines
            .filter { $0.original != text }
            .suffix(2)
            .map { $0.original }
    }

    // MARK: - 悬浮窗 / 画中画

    var pipContent: PiPContent {
        if !partialOriginal.isEmpty {
            return PiPContent(original: partialOriginal, translation: partialTranslation)
        }
        let last = lines.last
        return PiPContent(original: last?.original ?? "", translation: last?.translation ?? "")
    }

    private func pushPiP() {
        guard settings?.pipEnabled == true else { return }
        let content = pipContent
        PiPSubtitleController.shared.update(original: content.original, translation: content.translation)
    }

    // MARK: - 导出

    var plainTranscript: String {
        lines.map { line in
            let head = line.original
            let tail = line.translation.isEmpty ? "" : "\n\(line.translation)"
            return head + tail
        }.joined(separator: "\n\n")
    }
}
