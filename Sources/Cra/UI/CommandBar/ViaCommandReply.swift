import Foundation
import Observation

/// No search or navigation path. Closing the panel cancels work and discards the whole conversation.
@MainActor @Observable
final class ViaCommandReply {
    enum State: String { case idle, generating, ready, failed, stopped }
    private(set) var state = State.idle
    private(set) var text: String?
    private(set) var chat = ViaChat()
    private(set) var models: [ViaChat.Model] = []
    var model = ViaChat.Model.qwen4
    @ObservationIgnored private var task: Task<Void, Never>?
    @ObservationIgnored var onClear: (() -> Void)?

    func request(_ prompt: String) {
        clear()
        models = ViaChat.Model.allCases.filter(ViaLocalChat.installed)
        model = models.first ?? .qwen4
        if !send(prompt) {
            state = .failed
            text = "请输入问题，长度请控制在 3072 字节以内。"
        }
    }

    @discardableResult
    func send(_ prompt: String) -> Bool {
        guard let request = chat.ask(prompt, model: model) else { return false }
        generate(request)
        return true
    }

    func retry() {
        if let request = chat.retry(model: model) { generate(request) }
    }

    private func generate(_ request: ViaChat.Request) {
        state = .generating
        text = "正在本机生成回答…"
        task = Task { [weak self] in
            let result: Result<String, Error>
            do { result = .success(try await ViaLocalChat.answer(request)) }
            catch { result = .failure(error) }
            guard !Task.isCancelled, let self else { return }
            chat.finish(request, answer: try? result.get())
            switch result {
            case .success(let reply):
                state = .ready
                text = reply
            case .failure(let error):
                state = .failed
                text = error.localizedDescription
            }
            task = nil
        }
    }

    func stop() {
        guard let request = chat.pending else { return }
        task?.cancel()
        task = nil
        chat.finish(request, answer: nil)
        state = .stopped
        text = "已停止生成。"
    }

    func clear() {
        guard state != .idle else { return }
        task?.cancel()
        task = nil
        state = .idle
        text = nil
        chat = ViaChat()
        models = []
        model = .qwen4
        onClear?()
        onClear = nil
    }
}
