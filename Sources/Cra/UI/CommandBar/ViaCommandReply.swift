import Foundation
import Observation

/// No search or navigation path. Closing the panel cancels work and discards the whole conversation.
@MainActor @Observable
final class ViaCommandReply {
    enum State: String { case idle, generating, ready, failed, stopped }
    private(set) var state = State.idle
    private(set) var text: String?
    private(set) var chat = ViaChat()
    private(set) var remote = false
    private var consent = -1
    private(set) var models: [ViaChat.Model] = []
    var model = ViaChat.Model.qwen4
    @ObservationIgnored private var task: Task<Void, Never>?
    @ObservationIgnored var onClear: (() -> Void)?

    func request(_ prompt: String) {
        clear()
        let ai = ViaAI.shared
        guard ai.mode == .device || ai.mode == .api else { return }
        consent = ai.revision
        remote = ai.mode == .api
        models = remote ? [] : ViaChat.Model.allCases.filter(ViaLocalChat.installed)
        model = models.first ?? .qwen4
        if !send(prompt) {
            state = .failed
            text = L10n.via("Enter a question of up to 3,072 bytes.", "请输入问题，长度请控制在 3072 字节以内。")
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
        let api = remote, revision = consent
        guard ViaAI.shared.revision == revision, ViaAI.shared.mode == (api ? .api : .device) else { clear(); return }
        state = .generating
        text = api ? L10n.via("Waiting for your API…", "正在等待自定义 API 回答…") : L10n.via("Generating a reply on this Mac…", "正在本机生成回答…")
        task = Task { [weak self] in
            let result: Result<String, Error>
            guard !Task.isCancelled, ViaAI.shared.revision == revision else { return }
            do {
                let answer = try await (api ? ViaAIProvider.shared.answer(request) : ViaLocalChat.answer(request))
                result = .success(answer)
            }
            catch { result = .failure(error) }
            guard !Task.isCancelled, ViaAI.shared.revision == revision, let self else { return }
            chat.finish(request, answer: try? result.get())
            switch result {
            case .success(let reply):
                state = .ready
                text = reply
            case .failure(let error):
                state = .failed
                text = api ? L10n.via("The API request failed. Check the endpoint, model, and permissions.", "API 请求未完成，请检查服务地址、模型及权限。") : error.localizedDescription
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
        text = L10n.via("Generation stopped.", "已停止生成。")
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
