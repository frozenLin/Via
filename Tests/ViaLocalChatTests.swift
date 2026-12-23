import Foundation

/// Standalone, opt-in smoke test with synthetic prompts. See docs/Via/CHAT.md.
@main @MainActor
enum ViaLocalChatTests {
    static func main() async throws {
        let reply = ViaCommandReply()
        reply.request(String(repeating: "问", count: 1025))
        precondition(reply.state == .failed && reply.chat.pending == nil)
        reply.clear()
        precondition(reply.state == .idle && reply.text == nil)
        print("PASS oversized prompt rejected before inference")
        let models = ViaChat.Model.allCases.filter(ViaLocalChat.installed)
        guard !models.isEmpty else {
            print("SKIP no supported model installed")
            return
        }
        func waitForReply() async throws {
            for _ in 0..<900 where reply.state == .generating {
                try await Task.sleep(for: .milliseconds(100))
            }
            precondition(reply.state == .ready && reply.text?.isEmpty == false)
        }
        let question = "Remember the word ORCHID for my next question. Reply with OK."
        reply.request(question)
        try await Task.sleep(for: .milliseconds(250))
        reply.stop()
        precondition(reply.state == .stopped && reply.chat.turns.isEmpty)
        reply.retry()
        try await waitForReply()
        precondition(reply.chat.turns.count == 1 && reply.model == models[0])
        print("PASS stop, retry and first reply")
        let followUp = "What is the word I asked you to remember? Return just that word."
        for (index, model) in models.enumerated() {
            reply.model = model
            if index == 0 { precondition(reply.send(followUp)) } else { reply.retry() }
            try await waitForReply()
            precondition(reply.chat.turns.count == 2 && reply.chat.turns.last?.model == model)
            precondition(reply.text?.uppercased().contains("ORCHID") == true)
            print("PASS \(model) follow-up with bounded context")
        }
        precondition(reply.send("Write a long story about a cloud."))
        try await Task.sleep(for: .milliseconds(500))
        reply.clear()
        try await Task.sleep(for: .seconds(4))
        precondition(reply.state == .idle && reply.chat.turns.isEmpty && reply.text == nil)
        print("PASS close during inference discards all turns")
    }
}
