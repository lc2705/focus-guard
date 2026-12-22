import Foundation

public struct LLMJudgeVerdict: Equatable, Codable {
    public let category: ActivityCategory
    public let confidence: Double
    public let reason: String
    public let nudge: String?

    public init(category: ActivityCategory, confidence: Double, reason: String, nudge: String? = nil) {
        self.category = category
        self.confidence = confidence
        self.reason = reason
        self.nudge = nudge
    }
}

public actor LLMJudgeService {
    private struct CacheEntry {
        let verdict: LLMJudgeVerdict
        let expiresAt: Date
    }

    private var cache: [String: CacheEntry] = [:]
    private let session: URLSession

    public init(session: URLSession? = nil) {
        if let session {
            self.session = session
        } else {
            let cfg = URLSessionConfiguration.ephemeral
            cfg.timeoutIntervalForRequest = 12
            cfg.timeoutIntervalForResource = 15
            self.session = URLSession(configuration: cfg)
        }
    }

    public func clearCache() {
        cache.removeAll()
    }

    public func shouldInvoke(
        config: LLMConfig,
        ruleResult: ClassificationResult,
        activeGoal: String?,
        snapshot: ActivitySnapshot
    ) -> Bool {
        guard config.enabled else { return false }
        guard !snapshot.isIdle else { return false }
        guard ruleResult.source != .temporaryAllow && ruleResult.source != .customRule && ruleResult.source != .profileBlocked else { return false }
        guard snapshot.appName != "FocusGuard" else { return false }

        let trimmedURL = config.baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedModel = config.model.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedURL.isEmpty, !trimmedModel.isEmpty else { return false }

        switch config.triggerMode {
        case .neutralOrUnknownOnly:
            guard let goal = activeGoal, !goal.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                return false
            }
            return ruleResult.category == .neutral || ruleResult.source == .fallback
        case .allInFocusSession:
            guard let goal = activeGoal, !goal.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                return false
            }
            return true
        case .always:
            return ruleResult.category == .neutral || ruleResult.source == .fallback || (activeGoal != nil)
        }
    }

    public func judge(
        snapshot: ActivitySnapshot,
        currentGoal: String?,
        config: LLMConfig
    ) async throws -> LLMJudgeVerdict {
        let goalText = (currentGoal ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let cacheKey = "\(goalText.lowercased())||\(snapshot.contextKey)"
        let now = Date()

        if let entry = cache[cacheKey], entry.expiresAt > now {
            return entry.verdict
        }

        let endpoint = Self.chatCompletionsURL(baseURL: config.baseURL)
        guard let url = URL(string: endpoint) else {
            throw NSError(domain: "LLMJudge", code: 100, userInfo: [NSLocalizedDescriptionKey: "无效的 API Base URL: \(config.baseURL)"])
        }

        let systemPrompt = """
        你是一个温和、敏锐、懂 ADHD 的电脑专注监督助手。
        用户会告诉你他【当前专注任务】以及他正在看的【应用/网页/窗口标题】。
        请你判断用户当前行为是否偏离了任务，并严格返回纯 JSON（不要输出 markdown 代码块或其他废话）：
        {
          "verdict": "focused" | "neutral" | "distracted",
          "confidence": 0.0 到 1.0 之间的小数,
          "reason": "不超过25字的简短中文判断理由",
          "nudge": "如果为 distracted，写一句不超过30字的温和拉回提醒；否则为空字符串"
        }
        判断原则：
        1. 如果用户正在看 B站/YouTube/知乎/论坛，但标题明显与当前任务强相关（例如教程、查错、查文档），应判为 focused！
        2. 如果用户开着无关社交媒体、短视频、购物、娱乐新闻或与当前任务明显无关的内容，判为 distracted。
        3. 简短切换查看飞书/微信/Finder/系统设置，如果看不出明显摸鱼，判为 neutral。
        """

        let userPrompt = """
        当前专注任务：\(goalText.isEmpty ? "（未设置具体任务，请按常规工作/学习效率判断）" : goalText)
        当前应用：\(snapshot.appName) (\(snapshot.bundleId))
        窗口标题：\(snapshot.windowTitle.isEmpty ? "（无）" : String(snapshot.windowTitle.prefix(160)))
        网页域名：\(snapshot.domain ?? "（非网页）")
        网页链接：\(snapshot.url.map { String($0.prefix(200)) } ?? "（无）")
        """

        let body: [String: Any] = [
            "model": config.model,
            "temperature": 0.1,
            "max_tokens": 180,
            "messages": [
                ["role": "system", "content": systemPrompt],
                ["role": "user", "content": userPrompt]
            ]
        ]

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        if !config.apiKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            request.setValue("Bearer \(config.apiKey.trimmingCharacters(in: .whitespacesAndNewlines))", forHTTPHeaderField: "Authorization")
        }
        request.httpBody = try JSONSerialization.data(withJSONObject: body)

        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw NSError(domain: "LLMJudge", code: 101, userInfo: [NSLocalizedDescriptionKey: "未收到有效 HTTP 响应"])
        }
        guard (200...299).contains(http.statusCode) else {
            let errText = String(data: data, encoding: .utf8) ?? ""
            throw NSError(domain: "LLMJudge", code: http.statusCode, userInfo: [
                NSLocalizedDescriptionKey: "LLM 接口返回 HTTP \(http.statusCode): \(String(errText.prefix(200)))"
            ])
        }

        let content = try Self.extractContentFromChatCompletion(data: data)
        let verdict = try Self.parseVerdictJSON(from: content)

        let ttl = TimeInterval(max(30, config.cacheTTLSeconds))
        cache[cacheKey] = CacheEntry(verdict: verdict, expiresAt: now.addingTimeInterval(ttl))
        return verdict
    }

    public func testConnection(config: LLMConfig) async -> Result<String, Error> {
        do {
            let sample = ActivitySnapshot(
                appName: "Google Chrome",
                bundleId: "com.google.Chrome",
                windowTitle: "SwiftUI 教程 - YouTube",
                url: "https://www.youtube.com/watch?v=test",
                domain: "youtube.com"
            )
            let verdict = try await judge(snapshot: sample, currentGoal: "学习 SwiftUI 开发", config: config)
            return .success("连接成功！测试判断：\(verdict.category.displayName)（\(verdict.reason)）")
        } catch {
            return .failure(error)
        }
    }

    // MARK: - Pure Static Helpers (Testable)

    public static func chatCompletionsURL(baseURL: String) -> String {
        var trimmed = baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        while trimmed.hasSuffix("/") {
            trimmed.removeLast()
        }
        if trimmed.hasSuffix("/chat/completions") {
            return trimmed
        }
        return trimmed + "/chat/completions"
    }

    public static func extractContentFromChatCompletion(data: Data) throws -> String {
        guard let root = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let choices = root["choices"] as? [[String: Any]],
              let first = choices.first,
              let message = first["message"] as? [String: Any],
              let content = message["content"] as? String else {
            throw NSError(domain: "LLMJudge", code: 102, userInfo: [NSLocalizedDescriptionKey: "无法从响应中解析 choices[0].message.content"])
        }
        return content
    }

    public static func parseVerdictJSON(from rawContent: String) throws -> LLMJudgeVerdict {
        var cleaned = rawContent.trimmingCharacters(in: .whitespacesAndNewlines)

        // Strip <think>...</think> blocks from reasoning models if present
        if let thinkStart = cleaned.range(of: "<think>"), let thinkEnd = cleaned.range(of: "</think>") {
            if thinkStart.lowerBound < thinkEnd.upperBound {
                cleaned.removeSubrange(thinkStart.lowerBound..<thinkEnd.upperBound)
                cleaned = cleaned.trimmingCharacters(in: .whitespacesAndNewlines)
            }
        }

        // Extract JSON substring between first { and last }
        if let firstBrace = cleaned.firstIndex(of: "{"),
           let lastBrace = cleaned.lastIndex(of: "}"),
           firstBrace <= lastBrace {
            cleaned = String(cleaned[firstBrace...lastBrace])
        }

        guard let jsonData = cleaned.data(using: .utf8),
              let dict = try JSONSerialization.jsonObject(with: jsonData) as? [String: Any] else {
            throw NSError(domain: "LLMJudge", code: 103, userInfo: [NSLocalizedDescriptionKey: "AI 返回内容不是有效 JSON: \(String(rawContent.prefix(120)))"])
        }

        let verdictRaw = (dict["verdict"] as? String ?? "neutral").lowercased()
        let category: ActivityCategory
        switch verdictRaw {
        case "focused", "focus", "on_topic", "productive":
            category = .focused
        case "distracted", "distraction", "off_topic":
            category = .distracted
        default:
            category = .neutral
        }

        let confidence = (dict["confidence"] as? Double) ?? 0.7
        let reason = (dict["reason"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "AI 语义判定"
        let nudgeRaw = (dict["nudge"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        let nudge = (nudgeRaw?.isEmpty == false) ? nudgeRaw : nil

        return LLMJudgeVerdict(category: category, confidence: confidence, reason: reason, nudge: nudge)
    }
}
