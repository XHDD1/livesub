import Foundation
import Combine

enum TranslatorKind: String, CaseIterable, Identifiable {
    case apple
    case remote

    var id: String { rawValue }

    var title: String {
        switch self {
        case .apple: return "系统离线翻译（免费）"
        case .remote: return "在线 API（自填密钥）"
        }
    }

    var detail: String {
        switch self {
        case .apple: return "用 Apple 内建的端侧翻译，无需联网、延迟最低，首次需下载语言包"
        case .remote: return "调用 OpenAI 兼容接口，译文更自然，需要网络和 API Key"
        }
    }
}

/// 译文风格（只对在线 API 生效，系统端侧翻译不支持调风格）
enum TranslationStyle: String, CaseIterable, Identifiable {
    case casual
    case literal
    case soften

    var id: String { rawValue }

    var title: String {
        switch self {
        case .casual: return "口语字幕（顺口）"
        case .literal: return "直译（保留语气）"
        case .soften: return "收敛成含蓄说法"
        }
    }

    var promptHint: String {
        switch self {
        case .casual: return "翻成自然的口语字幕，短句、顺口，像字幕组的手笔"
        case .literal: return "尽量直译，保留原文语气、语序和称呼"
        case .soften: return "把粗俗、脏话、露骨的字眼收敛成含蓄说法，但不要削弱事实与情绪强度"
        }
    }
}

/// 热词预设包
enum PhrasePreset: String, CaseIterable, Identifiable {
    case drama
    case intimate
    case clear

    var id: String { rawValue }

    var title: String {
        switch self {
        case .drama: return "日剧 / 电影"
        case .intimate: return "亲密场景"
        case .clear: return "清空"
        }
    }

    var phrases: [String] {
        switch self {
        case .drama:
            return ["お疲れ様", "承知しました", "課長", "部長", "先輩", "後輩",
                    "検事", "弁護士", "探偵", "容疑者", "取調べ", "事件", "現場",
                    "婚約", "離婚", "相続", "手術", "患者", "診察", "退院"]
        case .intimate:
            // 成人向内容里最难识别的是气声、拟声词和短促感叹，这些词进热词表能显著提高命中率
            return ["あっ", "んっ", "はぁ", "だめ", "やめて", "待って", "もっと",
                    "気持ちいい", "恥ずかしい", "痛い", "好き", "ずるい", "ばか",
                    "静かに", "聞こえる", "誰か来る", "もう無理"]
        case .clear:
            return []
        }
    }
}

/// 识别引擎：端侧更快，云端更准
enum RecognitionEngine: String, CaseIterable, Identifiable {
    case onDevice
    case server

    var id: String { rawValue }

    var title: String {
        switch self {
        case .onDevice: return "端侧识别（离线 / 最快）"
        case .server: return "在线识别（更准 / 要网）"
        }
    }
}

/// 音源：系统音频（要开屏幕广播）或麦克风
enum AudioSourceKind: String, CaseIterable, Identifiable {
    case system
    case microphone

    var id: String { rawValue }

    var title: String {
        switch self {
        case .system: return "系统音频"
        case .microphone: return "麦克风"
        }
    }

    var detail: String {
        switch self {
        case .system: return "直接抓 App 里播放的声音，戴耳机也能用，没有回声和环境噪音；需要先在控制中心开始屏幕广播"
        case .microphone: return "用手机麦克风听外放的声音，需要外放、音量够大，环境吵时会不稳"
        }
    }

    var feed: AudioFeed {
        self == .system ? .broadcast : .microphone
    }
}

/// 全局设置，落在 UserDefaults 里
@MainActor
final class AppSettings: ObservableObject {

    // 语言
    @Published var sourceLanguageID: String { didSet { persist("sourceLanguageID", sourceLanguageID) } }
    @Published var targetLanguageID: String { didSet { persist("targetLanguageID", targetLanguageID) } }

    // 翻译
    @Published var translatorKind: TranslatorKind { didSet { persist("translatorKind", translatorKind.rawValue) } }
    @Published var apiBaseURL: String { didSet { persist("apiBaseURL", apiBaseURL) } }
    @Published var apiModel: String { didSet { persist("apiModel", apiModel) } }
    @Published var apiKey: String { didSet { persist("apiKey", apiKey) } }
    @Published var translatePartialPreview: Bool { didSet { persist("translatePartialPreview", translatePartialPreview) } }
    @Published var translationStyle: TranslationStyle { didSet { persist("translationStyle", translationStyle.rawValue) } }

    // 追剧体验
    @Published var immersiveMode: Bool { didSet { persist("immersiveMode", immersiveMode) } }
    @Published var autoFadeSeconds: Double { didSet { persist("autoFadeSeconds", autoFadeSeconds) } }
    @Published var autoFadeHides: Bool { didSet { persist("autoFadeHides", autoFadeHides) } }
    @Published var gainBoost: Double { didSet { persist("gainBoost", gainBoost) } }
    @Published var typewriterEffect: Bool { didSet { persist("typewriterEffect", typewriterEffect) } }

    // 速度 / 准确度
    @Published var recognitionEngine: RecognitionEngine { didSet { persist("recognitionEngine", recognitionEngine.rawValue) } }
    @Published var audioSource: AudioSourceKind { didSet { persist("audioSource", audioSource.rawValue) } }
    @Published var cacheTranslations: Bool { didSet { persist("cacheTranslations", cacheTranslations) } }
    @Published var useContext: Bool { didSet { persist("useContext", useContext) } }

    // 主界面
    @Published var showOriginal: Bool { didSet { persist("showOriginal", showOriginal) } }
    @Published var fontSize: Double { didSet { persist("fontSize", fontSize) } }
    @Published var contextPhrases: String { didSet { persist("contextPhrases", contextPhrases) } }

    // 悬浮字幕窗（App 内，透明度可调）
    @Published var floatingEnabled: Bool { didSet { persist("floatingEnabled", floatingEnabled) } }
    @Published var floatingOpacity: Double { didSet { persist("floatingOpacity", floatingOpacity) } }
    @Published var floatingFontSize: Double { didSet { persist("floatingFontSize", floatingFontSize) } }
    @Published var floatingBilingual: Bool { didSet { persist("floatingBilingual", floatingBilingual) } }
    @Published var floatingWidth: Double { didSet { persist("floatingWidth", floatingWidth) } }
    @Published var floatingX: Double { didSet { persist("floatingX", floatingX) } }
    @Published var floatingY: Double { didSet { persist("floatingY", floatingY) } }
    @Published var floatingLines: Int { didSet { persist("floatingLines", floatingLines) } }

    // 画中画悬浮（可跨 App）
    @Published var pipEnabled: Bool { didSet { persist("pipEnabled", pipEnabled) } }
    @Published var pipFontScale: Double { didSet { persist("pipFontScale", pipFontScale) } }

    private static let shared = UserDefaults.standard

    init() {
        let d = AppSettings.shared
        sourceLanguageID = d.string(forKey: "sourceLanguageID") ?? "ja-JP"
        targetLanguageID = d.string(forKey: "targetLanguageID") ?? "zh-CN"
        translatorKind = TranslatorKind(rawValue: d.string(forKey: "translatorKind") ?? "") ?? .apple
        apiBaseURL = d.string(forKey: "apiBaseURL") ?? "https://api.openai.com/v1/chat/completions"
        apiModel = d.string(forKey: "apiModel") ?? "gpt-4o-mini"
        apiKey = d.string(forKey: "apiKey") ?? ""
        translatePartialPreview = d.object(forKey: "translatePartialPreview") as? Bool ?? true
        translationStyle = TranslationStyle(rawValue: d.string(forKey: "translationStyle") ?? "") ?? .casual

        immersiveMode = d.object(forKey: "immersiveMode") as? Bool ?? false
        let fade = d.object(forKey: "autoFadeSeconds") as? Double ?? -1
        autoFadeSeconds = fade >= 0 ? fade : 6
        autoFadeHides = d.object(forKey: "autoFadeHides") as? Bool ?? true
        typewriterEffect = d.object(forKey: "typewriterEffect") as? Bool ?? true
        let gain = d.object(forKey: "gainBoost") as? Double ?? 0
        gainBoost = gain > 0 ? min(max(gain, 1), 3) : 1

        recognitionEngine = RecognitionEngine(rawValue: d.string(forKey: "recognitionEngine") ?? "") ?? .onDevice
        audioSource = AudioSourceKind(rawValue: d.string(forKey: "audioSource") ?? "") ?? .microphone
        cacheTranslations = d.object(forKey: "cacheTranslations") as? Bool ?? true
        useContext = d.object(forKey: "useContext") as? Bool ?? true

        let size = d.object(forKey: "fontSize") as? Double ?? 0
        fontSize = size > 0 ? size : 30
        showOriginal = d.object(forKey: "showOriginal") as? Bool ?? true
        contextPhrases = d.string(forKey: "contextPhrases") ?? ""

        floatingEnabled = d.object(forKey: "floatingEnabled") as? Bool ?? true
        let opacity = d.object(forKey: "floatingOpacity") as? Double ?? 0
        floatingOpacity = opacity > 0 ? min(max(opacity, 0.2), 1) : 0.72
        let floatFont = d.object(forKey: "floatingFontSize") as? Double ?? 0
        floatingFontSize = floatFont > 0 ? floatFont : 24
        floatingBilingual = d.object(forKey: "floatingBilingual") as? Bool ?? false
        let floatWidth = d.object(forKey: "floatingWidth") as? Double ?? 0
        floatingWidth = floatWidth > 0 ? floatWidth : 300
        floatingX = d.double(forKey: "floatingX")
        floatingY = d.double(forKey: "floatingY")
        let lineCount = d.object(forKey: "floatingLines") as? Int ?? 0
        floatingLines = lineCount > 0 ? lineCount : 2

        pipEnabled = d.object(forKey: "pipEnabled") as? Bool ?? true
        let pipScale = d.object(forKey: "pipFontScale") as? Double ?? 0
        pipFontScale = pipScale > 0 ? pipScale : 1
    }

    private func persist(_ key: String, _ value: Any) {
        AppSettings.shared.set(value, forKey: key)
    }

    var sourceLanguage: SubtitleLanguage { SubtitleLanguage.find(sourceLanguageID) }
    var targetLanguage: SubtitleLanguage { SubtitleLanguage.find(targetLanguageID) }

    /// 识别用的热词：逗号 / 换行分隔，帮助模型认准专有名词
    var phrases: [String] {
        contextPhrases
            .split(whereSeparator: { ",，、\n;；".contains($0) })
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
    }

    /// 悬浮窗恢复默认位置与大小
    func resetFloatingFrame() {
        floatingX = 0
        floatingY = 0
        floatingWidth = 300
        floatingFontSize = 24
        floatingOpacity = 0.72
    }

    /// 套用热词预设（预设里的词会追加到现有热词后面，去重）
    func applyPreset(_ preset: PhrasePreset, replacing: Bool = false) {
        if preset == .clear || replacing {
            contextPhrases = preset.phrases.joined(separator: ", ")
            return
        }
        var merged = phrases
        for word in preset.phrases where !merged.contains(word) {
            merged.append(word)
        }
        contextPhrases = merged.joined(separator: ", ")
    }
}
