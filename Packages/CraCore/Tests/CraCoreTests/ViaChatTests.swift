import Testing
@testable import CraCore

struct ViaChatTests {
    private func required(_ request: ViaChat.Request?) throws -> ViaChat.Request { try #require(request) }

    @Test func localTurns() throws {
        var chat = ViaChat()
        #expect(chat.retry(model: .apple) == nil)
        #expect(chat.ask("　\n", model: .apple) == nil)
        #expect(chat.ask(String(repeating: "问", count: 1025), model: .apple) == nil)
        let first = try required(chat.ask("  subject\n", model: .qwen4))
        #expect(first.prompt == "subject" && first.context.isEmpty)
        #expect(chat.ask("duplicate", model: .qwen4) == nil)
        #expect(chat.retry(model: .qwen8) == nil)
        chat.finish(first, answer: "first")
        let second = try required(chat.ask("clarify", model: .qwen8))
        #expect(second.context.map(\.answer) == ["first"])
        #expect(second.context.first?.model == .qwen4)
        chat.finish(second, answer: "second")
        let retry = try required(chat.retry(model: .apple))
        #expect(retry.prompt == second.prompt && retry.model == .apple)
        #expect(retry.context == second.context)
        chat.finish(retry, answer: "revision")
        #expect(chat.turns.map(\.answer) == ["first", "revision"])
    }

    @Test func interruptedRequests() throws {
        var chat = ViaChat()
        let prompt = try required(chat.ask("local", model: .qwen4))
        chat.finish(prompt, answer: nil)
        let retry = try required(chat.retry(model: .qwen4))
        chat.finish(prompt, answer: "late")
        #expect(chat.turns.isEmpty && chat.pending == retry)
        chat.finish(retry, answer: "ok")
        let revision = try required(chat.retry(model: .apple))
        chat.finish(revision, answer: nil)
        #expect(chat.turns.map(\.answer) == ["ok"])
        let recovered = try required(chat.retry(model: .qwen8))
        #expect(recovered.context.isEmpty)
        chat.finish(recovered, answer: "better")
        #expect(chat.turns.map(\.answer) == ["better"])
        let followUp = try required(chat.ask("again", model: .apple))
        chat.finish(followUp, answer: nil)
        let next = try required(chat.ask("change topic", model: .apple))
        #expect(next.context.map(\.prompt) == ["local"])
        chat = ViaChat()
        chat.finish(next, answer: "old session")
        #expect(chat.turns.isEmpty && chat.retry(model: .apple) == nil)
    }

    @Test func boundedHistory() throws {
        var chat = ViaChat()
        for index in 0..<10 {
            let request = try required(chat.ask(String(index), model: .apple))
            #expect(request.context.map(\.prompt) == (max(0, index - 3)..<index).map(String.init))
            chat.finish(request, answer: "ok")
        }
        #expect(chat.turns.map(\.prompt) == ["4", "5", "6", "7", "8", "9"])
        let large = String(repeating: "问", count: 1024)
        let request = try required(chat.ask(large, model: .qwen4))
        chat.finish(request, answer: "ok")
        let followUp = try required(chat.ask(large, model: .qwen4))
        #expect(followUp.context.isEmpty)
    }

    @Test func templatesOnlyPrepareDrafts() throws {
        var templates = ViaChat.Templates()
        let builtins = templates.items
        #expect(builtins.count == 5)
        #expect(builtins.allSatisfy { ($0.title + $0.prompt).utf8.allSatisfy { $0 < 128 } })
        let chinese = ViaChat.Templates(chinese: true)
        #expect(chinese.items.count == ViaChat.Templates.customStart)
        #expect(chinese.items.first?.title == "提炼要点")
        #expect(chinese.filling(0, draft: "Draft") == "请把上一个回答提炼成三条要点，每条一句话。 Draft")
        #expect(!templates.canSave("  "))
        #expect(!templates.canSave(String(repeating: "文", count: 1025)))
        #expect(!templates.canSave(builtins[0].prompt))
        templates.save("  列为三步\n")
        templates.save("列为三步")
        let index = builtins.count
        #expect(templates.items.count == index + 1)
        #expect(templates.filling(index, draft: "") == "列为三步")
        #expect(templates.filling(index, draft: "已有草稿") == "列为三步 已有草稿")
        #expect(templates.filling(index, draft: "列为三步") == "列为三步")
        #expect(templates.filling(index, draft: String(repeating: "文", count: 1024)) == nil)
        templates.remove(0)
        templates.remove(index)
        #expect(templates.items == builtins)
        #expect(templates.filling(index, draft: "") == nil)
        for i in 0..<10 { templates.save("draft \(i)") }
        #expect(templates.items.count == index + 8)
        templates = ViaChat.Templates()
        #expect(templates.items == builtins)
    }
}
