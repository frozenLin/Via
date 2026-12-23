import CraCore
import Foundation
import Testing

struct ViaTabTopicsTests {
    private func request(_ titles: [String], groups: [String] = []) throws -> TidyTabs.Request {
        let tabs = titles.enumerated().map { TidyTabs.Tab(id: UUID(), title: $0.element, host: "example\($0.offset).test") }
        return try #require(TidyTabs.request(tabs: tabs, existingGroups: groups.map { .init(id: UUID(), name: $0) }))
    }

    @Test func crossSiteThemesAndLanguages() throws {
        let r = try request(["ROS 2 Navigation", "Debian package management", "Figma components",
                             "机器人激光雷达与建图", "Linux 服务配置", "界面设计"])
        let groups = ViaTabTopics.proposals(r, chinese: true)
        #expect(groups.map(\.name) == ["机器人与 ROS", "Linux", "设计"])
        #expect(groups.map(\.tabs) == [[0, 3], [1, 4], [2, 5]])
        #expect(ViaTabTopics.proposals(r, chinese: false).map(\.name) == ["Robotics", "Linux", "Design"])
    }

    @Test func avoidsFalseMatchesAndSingles() throws {
        let r = try request(["Cross compilation", "Microscope", "Microsoft", "Get the Rusty bike",
                             "Page 12", "python primer", "Docker manual", "New Tab"])
        #expect(ViaTabTopics.proposals(r, chinese: true).isEmpty)
    }

    @Test func siteFallbackExcludesSearchAndPrivateNames() throws {
        let hosts = ["example.dev", "www.example.dev", "google.com", "www.google.com", "alpha.example.dev",
                     "test.local", "test.local", "127.0.0.1", "127.0.0.1", "localhost", "localhost"]
        let r = try #require(TidyTabs.request(tabs: hosts.map { .init(id: UUID(), title: "Index", host: $0) }, existingGroups: []))
        #expect(ViaTabTopics.proposals(r, chinese: true) == [.init(name: "example.dev", tabs: [0, 1])])
    }

    @Test func joinsExistingTopicsWithoutMakingAnotherGroup() throws {
        let r = try request(["调试机器人导航", "unknown"], groups: ["Robotics"])
        let result = r.plan(ViaTabTopics.proposals(r, chinese: true))
        #expect(result.newGroups.isEmpty)
        #expect(result.joins == [r.existingGroups[0].id: [0]])
    }

    @Test func recognizedHostsAndSpecificTitles() throws {
        let tabs = [("Quick start", "docs.ros.org"), ("Ubuntu + ROS2 setup", "github.com"),
                    ("How to run systemd", "github.com"), ("Debian packages", "packages.debian.org")]
        let r = try #require(TidyTabs.request(tabs: tabs.map { .init(id: UUID(), title: $0.0, host: $0.1) }, existingGroups: []))
        #expect(ViaTabTopics.proposals(r, chinese: false).map(\.tabs) == [[0, 1], [2, 3]])
    }

    @Test func rejectsSensitiveAndNonWebInputs() {
        for url in ["file:///tmp/demo.md", "mia-preview://synthetic", "via-preview://synthetic",
                    "data:text/plain,Hello", "about:blank", "chrome://settings",
                    "https://user:pass@example.test/", "https://login.example.test/", "https://example.test/oauth/authorize",
                    "https://example.test/a?access_token=synthetic", "https://example.test/reset-password"] {
            #expect(ViaTabTopics.candidate(id: UUID(), title: "Welcome", url: url) == nil)
        }
        for title in ["Sign in", "确认支付", "重置密码", "One-time code", "person@example.test",
                      "https://example.test/?token=synthetic", "Bearer synthetic", "account settings",
                      "/Users/example/test.txt", "verify 123456"] {
            #expect(ViaTabTopics.candidate(id: UUID(), title: title, url: "https://example.test/") == nil)
        }
    }

    @Test func noQueryPathOrFragmentInModelInput() throws {
        let id = UUID()
        let url = "https://www.example.dev/secret-doc?q=secret-query#secret-fragment"
        let tab = try #require(ViaTabTopics.candidate(id: id, title: "Linux guide", url: url))
        #expect(tab.id == id && tab.title == "Linux guide" && tab.host == "www.example.dev")
        let r = try #require(TidyTabs.request(tabs: [tab], existingGroups: []))
        #expect(!r.prompt.contains("secret"))
    }
}
