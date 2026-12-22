import Foundation

public final class RuleEngine {
    public private(set) var rules: [ClassificationRule]
    private var temporaryAllows: [String: Date] = [:]

    public init(rules: [ClassificationRule]? = nil) {
        self.rules = rules ?? Self.builtInRules()
    }

    public func replaceRules(_ newRules: [ClassificationRule]) {
        self.rules = newRules
    }

    public func addOrUpdateRule(_ rule: ClassificationRule) {
        let normalizedPattern = rule.pattern.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !normalizedPattern.isEmpty else { return }

        if let idx = rules.firstIndex(where: {
            $0.matchType == rule.matchType &&
            $0.pattern.lowercased() == normalizedPattern &&
            $0.isBuiltIn == rule.isBuiltIn
        }) {
            rules[idx] = rule
        } else {
            // Custom rules go first so they take priority
            if rule.isBuiltIn {
                rules.append(rule)
            } else {
                rules.insert(rule, at: 0)
            }
        }
    }

    public func removeRule(id: UUID) {
        rules.removeAll { $0.id == id }
    }

    public func allowTemporarily(targetKey: String, duration: TimeInterval, now: Date = Date()) {
        let key = targetKey.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !key.isEmpty else { return }
        temporaryAllows[key] = now.addingTimeInterval(duration)
    }

    public func clearExpiredTemporaryAllows(now: Date = Date()) {
        temporaryAllows = temporaryAllows.filter { $0.value > now }
    }

    public func isTemporarilyAllowed(snapshot: ActivitySnapshot, now: Date = Date()) -> Bool {
        clearExpiredTemporaryAllows(now: now)
        if let dom = snapshot.domain?.lowercased(), !dom.isEmpty {
            if let exp = temporaryAllows[dom], exp > now { return true }
        }
        let appKey = snapshot.appName.lowercased()
        if let exp = temporaryAllows[appKey], exp > now { return true }
        let bundleKey = snapshot.bundleId.lowercased()
        if let exp = temporaryAllows[bundleKey], exp > now { return true }
        return false
    }

    public func classify(
        _ snapshot: ActivitySnapshot,
        activeProfile: FocusProfile? = nil,
        now: Date = Date()
    ) -> ClassificationResult {
        if snapshot.isIdle {
            return ClassificationResult(category: .idle, source: .idle, reason: "超过闲置阈值，暂停计时")
        }

        if snapshot.appName == "FocusGuard" {
            return ClassificationResult(category: .neutral, source: .defaultRule, reason: "专注监督工具")
        }

        if isTemporarilyAllowed(snapshot: snapshot, now: now) {
            return ClassificationResult(category: .focused, source: .temporaryAllow, reason: "已临时放行（与当前任务相关）")
        }

        // Scene / FocusProfile evaluation takes top precedence when active
        if let profile = activeProfile {
            if let dom = snapshot.domain, !dom.isEmpty,
               let blockedDom = matchDomain(dom, in: profile.blockedDomains) {
                return ClassificationResult(
                    category: .distracted,
                    source: .profileBlocked,
                    reason: "「\(profile.name)」场景屏蔽域名：\(blockedDom)"
                )
            }

            if let blockedApp = matchApp(snapshot, in: profile.blockedApps) {
                return ClassificationResult(
                    category: .distracted,
                    source: .profileBlocked,
                    reason: "「\(profile.name)」场景屏蔽应用：\(blockedApp)"
                )
            }

            if let dom = snapshot.domain, !dom.isEmpty,
               let allowedDom = matchDomain(dom, in: profile.allowedDomains) {
                return ClassificationResult(
                    category: .focused,
                    source: .profileAllowed,
                    reason: "「\(profile.name)」场景允许域名：\(allowedDom)"
                )
            }

            if let allowedApp = matchApp(snapshot, in: profile.allowedApps) {
                return ClassificationResult(
                    category: .focused,
                    source: .profileAllowed,
                    reason: "「\(profile.name)」场景允许工具：\(allowedApp)"
                )
            }

            if profile.policy == .strictAllowlist {
                return ClassificationResult(
                    category: .distracted,
                    source: .profileBlocked,
                    reason: "不在「\(profile.name)」白名单范围内"
                )
            }
        }

        // Priority: custom rules first, then built-in rules.
        // Within each group: domain > titleKeyword > bundleId > appName.
        let custom = rules.filter { !$0.isBuiltIn && $0.enabled }
        if let matched = matchInGroup(custom, snapshot: snapshot) {
            return ClassificationResult(
                category: matched.category,
                source: .customRule,
                reason: "命中自定义规则：\(matched.matchType.displayName)「\(matched.pattern)」"
            )
        }

        let builtIn = rules.filter { $0.isBuiltIn && $0.enabled }
        if let matched = matchInGroup(builtIn, snapshot: snapshot) {
            return ClassificationResult(
                category: matched.category,
                source: .defaultRule,
                reason: matched.note.isEmpty ? "命中内置规则：\(matched.pattern)" : matched.note
            )
        }

        return ClassificationResult(category: .neutral, source: .fallback, reason: "未匹配规则，归类为中性")
    }

    private func matchDomain(_ domain: String, in patterns: [String]) -> String? {
        let lowerDom = domain.lowercased()
        for raw in patterns {
            let p = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            guard !p.isEmpty else { continue }
            if lowerDom == p || lowerDom.hasSuffix("." + p) {
                return raw
            }
        }
        return nil
    }

    private func matchApp(_ snapshot: ActivitySnapshot, in patterns: [String]) -> String? {
        let appLower = snapshot.appName.lowercased()
        let bundleLower = snapshot.bundleId.lowercased()
        for raw in patterns {
            let p = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            guard !p.isEmpty else { continue }
            if appLower.contains(p) || bundleLower.contains(p) {
                return raw
            }
        }
        return nil
    }

    private func matchInGroup(_ group: [ClassificationRule], snapshot: ActivitySnapshot) -> ClassificationRule? {
        let order: [RuleMatchType] = [.domain, .titleKeyword, .bundleId, .appName]
        for type in order {
            for rule in group where rule.matchType == type {
                if matches(rule: rule, snapshot: snapshot) {
                    return rule
                }
            }
        }
        return nil
    }

    private func matches(rule: ClassificationRule, snapshot: ActivitySnapshot) -> Bool {
        let p = rule.pattern.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !p.isEmpty else { return false }

        switch rule.matchType {
        case .domain:
            guard let domain = snapshot.domain?.lowercased(), !domain.isEmpty else { return false }
            return domain == p || domain.hasSuffix("." + p)
        case .appName:
            return snapshot.appName.lowercased().contains(p)
        case .bundleId:
            return snapshot.bundleId.lowercased() == p || snapshot.bundleId.lowercased().contains(p)
        case .titleKeyword:
            let title = snapshot.windowTitle.lowercased()
            let url = (snapshot.url ?? "").lowercased()
            return title.contains(p) || url.contains(p)
        }
    }

    public static func extractDomain(from urlString: String?) -> String? {
        guard let urlString, !urlString.isEmpty else { return nil }
        guard let url = URL(string: urlString), var host = url.host?.lowercased(), !host.isEmpty else {
            return nil
        }
        if host.hasPrefix("www.") {
            host = String(host.dropFirst(4))
        }
        return host
    }

    public static func builtInRules() -> [ClassificationRule] {
        var list: [ClassificationRule] = []
        func add(_ type: RuleMatchType, _ pattern: String, _ cat: ActivityCategory, _ note: String) {
            list.append(ClassificationRule(matchType: type, pattern: pattern, category: cat, note: note, isBuiltIn: true))
        }

        // Focused: Developer & Productivity Tools
        let focusedApps: [(String, String)] = [
            ("Xcode", "开发工具"),
            ("Visual Studio Code", "代码编辑器"),
            ("Code", "代码编辑器"),
            ("Cursor", "AI 编程工具"),
            ("CLion", "C++ IDE"),
            ("IntelliJ IDEA", "开发 IDE"),
            ("PyCharm", "Python IDE"),
            ("GoLand", "Go IDE"),
            ("WebStorm", "前端 IDE"),
            ("Android Studio", "开发 IDE"),
            ("Zed", "代码编辑器"),
            ("Sublime Text", "代码编辑器"),
            ("Terminal", "终端工具"),
            ("iTerm", "终端工具"),
            ("Warp", "终端工具"),
            ("Ghostty", "终端工具"),
            ("Alacritty", "终端工具"),
            ("Kitty", "终端工具"),
            ("Obsidian", "知识管理/笔记"),
            ("Notion", "文档与笔记"),
            ("Figma", "设计工具"),
            ("Linear", "项目管理"),
            ("Postman", "API 调试"),
            ("TablePlus", "数据库工具"),
            ("DataGrip", "数据库工具"),
            ("Docker", "容器开发"),
            ("Keynote", "演示文稿"),
            ("Pages", "文档写作"),
            ("Numbers", "电子表格"),
            ("Microsoft Word", "办公文档"),
            ("Microsoft Excel", "办公表格"),
            ("Microsoft PowerPoint", "办公演示"),
            ("Typora", "Markdown 写作"),
            ("Preview", "文档阅读"),
            ("PDF", "文档阅读")
        ]
        for (app, note) in focusedApps {
            add(.appName, app, .focused, note)
        }

        // Focused: Web Domains
        let focusedDomains: [(String, String)] = [
            ("github.com", "代码仓库"),
            ("gitlab.com", "代码仓库"),
            ("stackoverflow.com", "技术问答"),
            ("developer.apple.com", "Apple 官方文档"),
            ("docs.swift.org", "Swift 文档"),
            ("developer.mozilla.org", "MDN 技术文档"),
            ("docs.python.org", "Python 文档"),
            ("arxiv.org", "学术论文"),
            ("scholar.google.com", "学术检索"),
            ("notion.so", "工作文档"),
            ("feishu.cn", "飞书文档/协作"),
            ("larkoffice.com", "飞书文档/协作"),
            ("figma.com", "设计协作"),
            ("linear.app", "任务管理"),
            ("jira", "项目管理"),
            ("leetcode.com", "算法练习"),
            ("leetcode.cn", "算法练习"),
            ("localhost", "本地开发调试"),
            ("127.0.0.1", "本地开发调试"),
            ("claude.ai", "AI 助手"),
            ("chatgpt.com", "AI 助手"),
            ("gemini.google.com", "AI 助手")
        ]
        for (dom, note) in focusedDomains {
            add(.domain, dom, .focused, note)
        }

        // Distracted: Entertainment, Social Media, Short Videos, Shopping
        let distractedDomains: [(String, String)] = [
            ("bilibili.com", "视频娱乐网站"),
            ("youtube.com", "视频娱乐网站"),
            ("youtu.be", "视频娱乐网站"),
            ("douyin.com", "短视频平台"),
            ("tiktok.com", "短视频平台"),
            ("xiaohongshu.com", "社交种草平台"),
            ("weibo.com", "社交媒体"),
            ("x.com", "社交媒体"),
            ("twitter.com", "社交媒体"),
            ("reddit.com", "社区论坛"),
            ("zhihu.com", "内容社区"),
            ("v2ex.com", "技术摸鱼论坛"),
            ("hupu.com", "娱乐论坛"),
            ("nga.cn", "游戏论坛"),
            ("douban.com", "影音书社区"),
            ("netflix.com", "流媒体娱乐"),
            ("twitch.tv", "游戏直播"),
            ("huya.com", "游戏直播"),
            ("douyu.com", "游戏直播"),
            ("taobao.com", "网购平台"),
            ("tmall.com", "网购平台"),
            ("jd.com", "网购平台"),
            ("pinduoduo.com", "网购平台"),
            ("amazon.com", "网购平台"),
            ("instagram.com", "社交媒体"),
            ("facebook.com", "社交媒体"),
            ("tieba.baidu.com", "娱乐论坛"),
            ("news.ycombinator.com", "资讯刷屏")
        ]
        for (dom, note) in distractedDomains {
            add(.domain, dom, .distracted, note)
        }

        let distractedApps: [(String, String)] = [
            ("Steam", "游戏平台"),
            ("Epic Games", "游戏平台"),
            ("WeGame", "游戏平台"),
            ("League of Legends", "游戏"),
            ("Bilibili", "视频客户端"),
            ("QQMusic", "娱乐影音"),
            ("NeteaseMusic", "娱乐影音"),
            ("TV", "视频娱乐"),
            ("Chess", "游戏")
        ]
        for (app, note) in distractedApps {
            add(.appName, app, .distracted, note)
        }

        // Neutral: Communication & System utilities
        let neutralApps: [(String, String)] = [
            ("WeChat", "即时通讯"),
            ("微信", "即时通讯"),
            ("Feishu", "办公沟通/文档"),
            ("Lark", "办公沟通/文档"),
            ("Slack", "团队沟通"),
            ("Discord", "社区/沟通"),
            ("Mail", "邮件"),
            ("Calendar", "日历"),
            ("Finder", "访达文件管理"),
            ("System Settings", "系统设置"),
            ("Spotlight", "快捷搜索"),
            ("FocusGuard", "专注监督工具")
        ]
        for (app, note) in neutralApps {
            add(.appName, app, .neutral, note)
        }

        return list
    }

    public static func builtInProfiles() -> [FocusProfile] {
        [
            FocusProfile(
                name: "代码开发 / Review",
                icon: "chevron.left.forwardslash.chevron.right",
                policy: .strictAllowlist,
                allowedApps: [
                    "Visual Studio Code", "Code", "Cursor", "CLion", "Xcode",
                    "Terminal", "iTerm", "Warp", "Ghostty", "Alacritty", "Kitty",
                    "Codex", "Antigravity", "Docker", "OrbStack"
                ],
                allowedDomains: ["github.com", "gitlab.com", "localhost", "127.0.0.1"],
                blockedApps: ["Feishu", "Lark", "WeChat", "微信", "Slack", "Discord"],
                blockedDomains: [],
                isBuiltIn: true
            ),
            FocusProfile(
                name: "技术调研",
                icon: "magnifyingglass",
                policy: .strictAllowlist,
                allowedApps: [
                    "Google Chrome", "Safari", "Arc", "Microsoft Edge", "Brave", "Firefox",
                    "Feishu", "Lark", "Notion", "Obsidian", "Preview",
                    "Terminal", "iTerm", "Warp", "Ghostty",
                    "Visual Studio Code", "Code", "Cursor", "Codex", "Antigravity"
                ],
                allowedDomains: [],
                blockedApps: ["WeChat", "微信", "Steam"],
                blockedDomains: [
                    "bilibili.com", "douyin.com", "tiktok.com", "xiaohongshu.com",
                    "weibo.com", "taobao.com", "tmall.com", "jd.com", "pinduoduo.com",
                    "hupu.com", "nga.cn", "douban.com", "netflix.com", "twitch.tv"
                ],
                isBuiltIn: true
            ),
            FocusProfile(
                name: "文档与方案写作",
                icon: "doc.text",
                policy: .strictAllowlist,
                allowedApps: [
                    "Feishu", "Lark", "Notion", "Obsidian", "Typora",
                    "Pages", "Keynote", "Figma", "Preview", "Codex", "Antigravity"
                ],
                allowedDomains: ["feishu.cn", "larkoffice.com", "notion.so", "figma.com", "docs.google.com"],
                blockedApps: ["WeChat", "微信", "Steam"],
                blockedDomains: [],
                isBuiltIn: true
            ),
            FocusProfile(
                name: "专注学习",
                icon: "book",
                policy: .blocklistOnly,
                allowedApps: [
                    "Google Chrome", "Safari", "Arc", "Preview", "Obsidian", "Notion",
                    "Visual Studio Code", "Code", "Cursor", "Terminal", "iTerm", "Codex", "Antigravity"
                ],
                allowedDomains: ["arxiv.org", "scholar.google.com", "github.com", "huggingface.co"],
                blockedApps: ["WeChat", "微信", "Steam"],
                blockedDomains: [
                    "douyin.com", "tiktok.com", "xiaohongshu.com", "weibo.com",
                    "taobao.com", "tmall.com", "jd.com", "pinduoduo.com",
                    "hupu.com", "nga.cn", "netflix.com", "twitch.tv"
                ],
                isBuiltIn: true
            )
        ]
    }
}
