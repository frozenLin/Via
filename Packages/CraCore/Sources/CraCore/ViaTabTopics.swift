import Foundation

/// Deterministic, in-memory classification when the system model cannot provide a useful plan.
/// The classifier receives only HTTP(S) page titles and hosts, never a page body or a tab's URL.
public enum ViaTabTopics {
    private struct Topic {
        let en, zh: String
        let words, names: Set<String>
        let phrases, sites: [String]

        init(_ en: String, _ zh: String, _ words: String, _ phrases: String, _ sites: String = "", aliases: [String] = []) {
            self.en = en
            self.zh = zh
            self.names = Set(([en, zh] + aliases).map(TidyTabs.key))
            self.words = Set(words.components(separatedBy: " "))
            self.phrases = phrases.split(separator: "|").map(String.init)
            self.sites = sites.split(separator: " ").map(String.init)
        }
    }

    // More specific topics win ties. E.g. "ROS2 in Ubuntu" belongs with the robot project.
    private static let topics = [
        Topic("Robotics", "机器人与 ROS", "ros ros2 rosbag rosbag2 rclcpp rclpy robotics robot slam lidar nav2 rviz rviz2 gazebo urdf xacro tf2 mcap moveit colcon rosdep rosidl ament roslaunch ros2cli",
              "机器人|機器人|点云|建图|激光雷达|雷射雷達|ロボット", "ros.org ros2.org robotics.stackexchange.com",
              aliases: ["ROS", "ROS2", "ROS 2", "机器人", "機器人"]),
        Topic("Linux", "Linux", "linux ubuntu debian archlinux fedora centos systemd wayland bash zsh posix grub kernel apt pacman systemctl journalctl dmesg modprobe udev",
              "内核|内核模块|软件包|命令行|伺服器管理", "kernel.org debian.org ubuntu.com archlinux.org"),
        Topic("AI & ML", "人工智能", "llm gpt chatgpt openai claude gemini huggingface pytorch tensorflow llama mlx transformers",
              "machine learning|deep learning|人工智能|大模型|机器学习|深度学习|機械学習", "huggingface.co openai.com pytorch.org"),
        Topic("Design", "设计", "figma sketch typography design illustrator photoshop blender ui ux wireframe",
              "设计|設計|原型图|调色板|调色盘|排版|デザイン", "figma.com dribbble.com behance.net"),
        Topic("Infrastructure", "基础设施", "docker kubernetes k8s nginx terraform ansible redis devops grafana aws gcp",
              "容器化|云服务|数据库|运维|部署", "docker.com kubernetes.io"),
        Topic("Development", "开发", "swift swiftui python rust javascript typescript cpp clang git cmake xcode react vue npm compiler kotlin",
              "c++|编程|编译|源代码|调试|程序开发|程式設計|プログラミング", "github.com gitlab.com stackoverflow.com developer.apple.com"),
        Topic("Research", "论文与研究", "arxiv doi pubmed journal thesis preprint",
              "论文|論文|文献|学术", "arxiv.org scholar.google.com"),
        Topic("Travel", "旅行", "travel flights itinerary hotels hotel airfare booking train",
              "旅行|酒店|住宿|机票|旅遊|航空券|ホテル", "booking.com airbnb.com"),
        Topic("Shopping", "购物", "shopping toaster wirecutter amazon marketplace",
              "购物|購物|比价|商品详情|购物车|買い物", "amazon.com taobao.com jd.com"),
        Topic("Media", "影音", "movie movies film cinema theater spotify netflix podcast music youtube",
              "电影|音乐|視聴|動画|映画|视频", "youtube.com bilibili.com spotify.com"),
        Topic("Calendar", "日程", "calendar appointments schedule meetings",
              "日历|会议|行程|日程|カレンダー", "calendar.google.com")
    ]

    /// Exclude common sign-in, credential and checkout pages. This is a best-effort filter, not a
    /// guarantee a web page's title is public. No title or URL is logged, cached or sent to a service.
    private static let sensitive = try! NSRegularExpression(pattern: #"(?i)(?:\b(?:sign[\s_-]?in|log[\s_-]?in|accounts?|passwords?|passkeys?|credentials?|auth|oauth2?|sso|otp|checkout|payment|banking|bearer|access_token|refresh_token|token|api[_-]?key|one[\s-]?time[\s-]?(?:code|password))\b|登录|登入|密码|密碼|验证码|驗證碼|银行|銀行|支付|付款|認証)"#)
    private static let privateText = try! NSRegularExpression(pattern: #"(?:@|://|(?:^|\s)[~/]|[?&]\S+=|\b\d{6,}\b|[\w-]{38,})"#)

    private static func matches(_ expression: NSRegularExpression, _ text: String) -> Bool {
        expression.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) != nil
    }

    public static func candidate(id: UUID, title: String, url: String) -> TidyTabs.Tab? {
        guard url.utf8.count <= 8192, title.utf8.count <= 2048,
              let parsed = URLComponents(string: url), let scheme = parsed.scheme?.lowercased(),
              scheme == "https" || scheme == "http", let host = parsed.host?.lowercased(), !host.isEmpty,
              parsed.user == nil, parsed.password == nil,
              !matches(sensitive, url.removingPercentEncoding ?? url), isSafeLabel(title) else { return nil }
        return .init(id: id, title: title, host: host)
    }

    public static func isSafeLabel(_ title: String) -> Bool {
        !matches(sensitive, title) && !matches(privateText, title)
    }

    public static func proposals(_ request: TidyTabs.Request, chinese: Bool) -> [TidyTabs.Proposal] {
        let existing = Dictionary(grouping: request.existingGroups) { TidyTabs.key($0.name) }
        var buckets: [String: [Int]] = [:]
        for (index, tab) in request.tabs.enumerated() {
            let host = tab.host.lowercased()
            let site = host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
            if let topic = classify(tab.title, host: site) {
                // A duplicate label or two aliases could identify different projects. Leave those tabs loose.
                let matches = topic.names.flatMap { existing[$0] ?? [] }
                guard matches.count <= 1 else { continue }
                let name = matches.first?.name ?? (chinese ? topic.zh : topic.en)
                buckets[name, default: []].append(index)
            } else if useful(site), (existing[TidyTabs.key(site)]?.count ?? 0) <= 1 {
                buckets[site, default: []].append(index)
            }
        }
        // Leave singletons alone unless a suitable group already exists. Use the same matching
        // policy as the store, including its unambiguous existing-group match.
        let all = buckets.map { TidyTabs.Proposal(name: $0.key, tabs: $0.value) }
        let joins = Set(request.plan(all).joins.values.flatMap { $0 })
        return all.filter { $0.tabs.count >= 2 || joins.contains($0.tabs[0]) }
            .sorted { $0.tabs[0] < $1.tabs[0] }
    }

    private static func classify(_ title: String, host: String) -> Topic? {
        let text = TidyTabs.key(title)
        // Separate ASCII terms from adjacent CJK text. Keep digits so ROS2导航 matches ROS2 but ROS20 does not.
        let tokens = Set(text.split(whereSeparator: { !$0.isASCII || (!$0.isLetter && !$0.isNumber) }).map(String.init))
        var best: Topic?, score = 0
        for topic in topics {
            let term = topic.words.intersection(tokens).count + (topic.phrases.contains(where: text.contains) ? 1 : 0)
            let site = topic.sites.contains { host == $0 || host.hasSuffix("." + $0) }
            let value = term * 3 + (site ? 1 : 0)
            if value > score { best = topic; score = value }
        }
        return best
    }

    private static func useful(_ host: String) -> Bool {
        guard host.contains("."), host.count <= 32, host.last?.isLetter == true,
              host.allSatisfy({ $0.isLetter || $0.isNumber || $0 == "." || $0 == "-" }),
              !host.hasSuffix(".local"), !host.hasSuffix(".internal"), isSafeLabel(host) else { return false }
        return !["google.com", "google.com.hk", "bing.com", "baidu.com", "duckduckgo.com"].contains(host)
    }
}
