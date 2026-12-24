import Foundation

// Compiled as a standalone harness. No app bundle, preferences, or sign-in Keychain.
enum ViaBuild { static let local = false }

@main @MainActor
enum ViaAIProviderTests {
    static let api = ViaAIProvider.shared
    static let sample = "fixture-only"

    static func reject(_ action: () async throws -> Void) async {
        do { try await action(); fatalError("Expected refusal") }
        catch {
            precondition(!error.localizedDescription.contains(sample))
            precondition(!error.localizedDescription.contains("reflected"))
        }
    }

    static func main() async throws {
        let root = "http://127.0.0.1:" + CommandLine.arguments[1]
        var chat = ViaChat()
        let ask = chat.ask("One", model: .apple)!
        precondition(!api.isEnabled && !api.hasSavedConfiguration)
        await reject { _ = try await api.answer(ask) }
        await reject { try await api.resume() }
        for url in ["", "http://example.test", "http://localhost.example.test", "file:///tmp",
                    "https://example.test/?secret=bad", "https://example.test/#id",
                    "https://someone@example.test", "https://example.test/v1/../", "https://example.test/%2f"] {
            await reject { try await api.configure(baseURL: url, token: sample) }
        }
        await reject { try await api.configure(baseURL: root, token: "first\nsecond") }
        await reject { try await api.configure(baseURL: root, token: "") }
        precondition(!api.hasSavedConfiguration)
        print("PASS off by default, unavailable credentials and invalid endpoint or token")

        try await api.configure(baseURL: root + "/", token: sample)
        precondition(api.baseURL == root + "/v1" && api.isEnabled && api.model.isEmpty)
        let first = try await api.answer(ask)
        precondition(first == "Two")
        chat.finish(ask, answer: first)
        let second = try await api.answer(chat.ask("Three", model: .apple)!)
        precondition(second == "Four")
        let titles = ["ROS2", "Navigation", "Sign in", ""]
        let request = TidyTabs.request(tabs: titles.map { .init(id: UUID(), title: $0, host: "private.test") },
                                       existingGroups: [.init(id: UUID(), name: "Secret group")])!
        let answer = try await api.tidy(request)
        precondition(answer.request.tabIDs == Array(request.tabIDs.prefix(2)))
        precondition(answer.proposals == [.init(name: "Robot", tabs: [0, 1])])
        print("PASS model discovery, two-turn Chat and scoped Tidy titles")

        api.suspend()
        precondition(!api.isEnabled && api.hasSavedConfiguration)
        await reject { _ = try await api.answer(ask) }
        try await api.resume()
        precondition(api.isEnabled)
        try await api.configure(baseURL: root + "/custom/v1/", token: sample, model: "manual")
        let manual = try await api.answer(ask)
        precondition(manual == "Two")
        for route in ["blocked", "redirect", "large", "echo", "malformed"] {
            try await api.configure(baseURL: root + "/" + route, token: sample, model: "manual")
            await reject { _ = try await api.answer(ask) }
        }
        try await api.configure(baseURL: root + "/no-model", token: sample)
        await reject { _ = try await api.answer(ask) }
        print("PASS suspend/resume, manual override, redirect refusal, bounded and redacted errors")

        try await api.configure(baseURL: root + "/slow", token: sample, model: "manual")
        let pending = Task { try await api.answer(ask) }
        try await Task.sleep(for: .milliseconds(300))
        api.suspend()
        await reject { _ = try await pending.value }
        try await api.disable()
        precondition(!api.isEnabled && !api.hasSavedConfiguration && api.baseURL.isEmpty && api.model.isEmpty)
        await reject { try await api.resume() }
        print("PASS cancel during generation and forget credentials")
    }
}
