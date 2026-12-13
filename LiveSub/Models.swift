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
        case "en-US": return "英语"
        case "ko-KR": return "韩语"
        default: return title
        }
    }

    static let ja = SubtitleLanguage(id: "ja-JP", title: "日语", short: "JA")
    static let zh = SubtitleLanguage(id: "zh-CN", title: "简体中文", short: "ZH")
    static let en = SubtitleLanguage(id: "en-US", title: "英语", short: "EN")
    static let ko = SubtitleLanguage(id: "ko-KR", title: "韩语", short: "KO")

    static let all: [SubtitleLanguage] = [.ja, .zh, .en, .ko]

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
