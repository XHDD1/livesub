import Foundation

/// 一条字幕（原文 + 译文）
struct SubtitleLine: Identifiable, Equatable {
    let id: UUID = UUID()
    var original: String
    var translation: String = ""
    var isTranslating: Bool = false
    var failed: Bool = false

    var isEmpty: Bool { original.isEmpty && translation.isEmpty }
}

/// 支持的语言（识别用的 BCP-47 标识）
struct SubtitleLanguage: Identifiable, Hashable {
    let id: String
    let title: String
    let short: String

    /// 给翻译模型的自然语言描述
    var promptName: String {
        switch id {
        case "ja-JP": return "日语"
        case "zh-CN": return "简体中文"
        case "zh-TW": return "繁体中文"
        case "en-US": return "英语"
        case "ko-KR": return "韩语"
        case "fr-FR": return "法语"
        case "de-DE": return "德语"
        case "es-ES": return "西班牙语"
        case "ru-RU": return "俄语"
        case "th-TH": return "泰语"
        case "vi-VN": return "越南语"
        case "it-IT": return "意大利语"
        case "pt-BR": return "葡萄牙语"
        case "ar-SA": return "阿拉伯语"
        default: return title
        }
    }

    static let ja = SubtitleLanguage(id: "ja-JP", title: "日语", short: "JA")
    static let zh = SubtitleLanguage(id: "zh-CN", title: "简体中文", short: "ZH")
    static let en = SubtitleLanguage(id: "en-US", title: "英语", short: "EN")
    static let ko = SubtitleLanguage(id: "ko-KR", title: "韩语", short: "KO")

    static let all: [SubtitleLanguage] = [
        .ja, .zh,
        SubtitleLanguage(id: "en-US", title: "英语", short: "EN"),
        SubtitleLanguage(id: "ko-KR", title: "韩语", short: "KO"),
        SubtitleLanguage(id: "fr-FR", title: "法语", short: "FR"),
        SubtitleLanguage(id: "de-DE", title: "德语", short: "DE"),
        SubtitleLanguage(id: "es-ES", title: "西班牙语", short: "ES"),
        SubtitleLanguage(id: "ru-RU", title: "俄语", short: "RU"),
        SubtitleLanguage(id: "th-TH", title: "泰语", short: "TH"),
        SubtitleLanguage(id: "vi-VN", title: "越南语", short: "VI"),
        SubtitleLanguage(id: "it-IT", title: "意大利语", short: "IT"),
        SubtitleLanguage(id: "pt-BR", title: "葡萄牙语", short: "PT"),
        SubtitleLanguage(id: "zh-TW", title: "繁体中文", short: "TW"),
        SubtitleLanguage(id: "ar-SA", title: "阿拉伯语", short: "AR")
    ]

    static func find(_ id: String) -> SubtitleLanguage {
        all.first { $0.id == id } ?? .ja
    }
}

/// 画中画 / 悬浮窗需要的「当前这一句」
struct PiPContent: Equatable {
    var original: String = ""
    var translation: String = ""
}

enum LiveSubError: LocalizedError {    case translationNotReady
    case remote(String)
    case cancelled

    var errorDescription: String? {
        switch self {
        case .translationNotReady:
            return "系统翻译未就绪，请确认已在「设置 > 通用 > 语言与地区 > 翻译语言」里下载该语言包"
        case .remote(let message):
            return message
        case .cancelled:
            return "已取消"
        }
    }
}
