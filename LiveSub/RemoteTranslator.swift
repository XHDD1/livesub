import Foundation

/// 在线翻译：任何 OpenAI 兼容的 /chat/completions 接口（OpenAI、DeepSeek、Moonshot、自建网关都行）
struct RemoteTranslator {

    @MainActor
    static func translate(_ text: String, settings: AppSettings, context: [String] = []) async throws -> String {
        guard let url = URL(string: settings.apiBaseURL.trimmingCharacters(in: .whitespacesAndNewlines)),
              url.scheme?.hasPrefix("http") == true else {
            throw LiveSubError.remote("API 地址不合法，请在设置里检查")
        }
        guard !settings.apiKey.isEmpty else {
            throw LiveSubError.remote("还没填 API Key")
        }

        let source = settings.sourceLanguage.promptName
        let target = settings.targetLanguage.promptName
        let style = settings.translationStyle.promptHint
        let system = """
        你是实时字幕翻译引擎。把用户给的\(source)文本翻译成\(target)。\(style)。\
        只输出译文，不要解释、不要加引号、不要重复原文。专业名词保留原文时可加括号。
        """

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = 4.5
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("Bearer \(settings.apiKey)", forHTTPHeaderField: "Authorization")

        // 日语句子爱省略主语，把上一两句原文一起给它，代词和语气才不容易拧
        let cleanContext = context
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
            .suffix(2)

        let userContent: String
        if settings.useContext, !cleanContext.isEmpty {
            userContent = """
            上文（只用来理解指代和语气，不要翻译它）：
            \(cleanContext.joined(separator: "\n"))
            要翻译的句子：
            \(text)
            """
        } else {
            userContent = text
        }

        let payload: [String: Any] = [
            "model": settings.apiModel,
            "temperature": 0,
            "stream": false,
            "messages": [
                ["role": "system", "content": system],
                ["role": "user", "content": userContent]
            ]
        ]
        request.httpBody = try JSONSerialization.data(withJSONObject: payload)

        let (data, response) = try await URLSession.shared.data(for: request)
        if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            let body = String(data: data.prefix(200), encoding: .utf8) ?? ""
            throw LiveSubError.remote("翻译接口返回 \(http.statusCode)：\(body)")
        }

        if let json = try? JSONSerialization.jsonObject(with: data),
           let object = json as? [String: Any],
           let choices = object["choices"] as? [[String: Any]],
           let message = choices.first?["message"] as? [String: Any],
           let content = message["content"] as? String {
            return content.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        // 兼容部分返回纯文本译文的自建接口
        if let plain = String(data: data, encoding: .utf8), !plain.isEmpty, !plain.hasPrefix("{") {
            return plain.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        throw LiveSubError.remote("无法解析翻译结果")
    }
}
