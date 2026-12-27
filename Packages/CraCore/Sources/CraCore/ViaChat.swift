import Foundation

/// Only explicitly submitted questions and completed answers in this panel are context.
public struct ViaChat: Sendable {
    public enum Model: CaseIterable, Sendable { case apple, qwen4, qwen8 }

    public struct Turn: Equatable, Sendable {
        public let prompt: String
        public let answer: String
        public let model: Model
    }

    public struct Request: Equatable, Sendable {
        fileprivate let id = UUID()
        public let prompt: String
        public let model: Model
        public let context: [Turn]
        fileprivate let replacesLast: Bool
    }

    public private(set) var turns: [Turn] = []
    public private(set) var pending: Request?
    public private(set) var interrupted: Request?
    public init() {}

    private static func validated(_ text: String) -> String? {
        let prompt = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return !prompt.isEmpty && prompt.utf8.count <= 3072 ? prompt : nil
    }

    public mutating func ask(_ text: String, model: Model) -> Request? {
        guard let prompt = Self.validated(text) else { return nil }
        return begin(prompt, model: model, replacesLast: false)
    }

    public mutating func retry(model: Model) -> Request? {
        guard let prompt = interrupted?.prompt ?? turns.last?.prompt else { return nil }
        return begin(prompt, model: model, replacesLast: interrupted?.replacesLast ?? true)
    }

    private mutating func begin(_ prompt: String, model: Model, replacesLast: Bool) -> Request? {
        guard pending == nil else { return nil }
        var available = 6000 - prompt.utf8.count
        var context: [Turn] = []
        for turn in turns.dropLast(replacesLast ? 1 : 0).suffix(3).reversed() {
            available -= turn.prompt.utf8.count + turn.answer.utf8.count
            guard available >= 0 else { break }
            context.insert(turn, at: 0)
        }
        interrupted = nil
        pending = Request(prompt: prompt, model: model, context: context, replacesLast: replacesLast)
        return pending
    }

    /// A cancelled retry preserves the previous answer. Late replies cannot commit to a new request.
    public mutating func finish(_ request: Request, answer: String?) {
        guard pending?.id == request.id else { return }
        pending = nil
        guard let answer else { interrupted = request; return }
        if request.replacesLast { turns.removeLast() }
        turns.append(Turn(prompt: request.prompt, answer: answer, model: request.model))
        if turns.count > 6 { turns.removeFirst() }
    }
}

extension ViaChat {
    /// The editor owns templates. They have no access to requests or conversation history.
    public struct Templates: Sendable {
        public struct Item: Equatable, Sendable {
            public let title: String
            public let prompt: String
        }

        private static let defaults = [
            Item(title: "Summarize", prompt: "Summarize the last answer in three bullet points, one sentence each."),
            Item(title: "Translate to Chinese", prompt: "Translate the last answer into Simplified Chinese. Preserve formatting and code."),
            Item(title: "Translate to English", prompt: "Translate the last answer into English. Preserve formatting and code."),
            Item(title: "Give an example", prompt: "Illustrate the last answer with one concrete example and explain it step by step."),
            Item(title: "Rewrite", prompt: "Make the last answer clearer and shorter. Keep its meaning and key details.")
        ]
        private static let chineseDefaults = [
            Item(title: "提炼要点", prompt: "请把上一个回答提炼成三条要点，每条一句话。"),
            Item(title: "翻译为中文", prompt: "请把上一个回答翻译成简体中文，保留原有格式和代码。"),
            Item(title: "翻译为英文", prompt: "请把上一个回答翻译成英文，保留原有格式和代码。"),
            Item(title: "举例说明", prompt: "请用一个具体例子说明上一个回答，并逐步解释。"),
            Item(title: "改写", prompt: "请将上一个回答改写得更简洁自然，保留原意和关键细节。")
        ]
        public static let customStart = defaults.count
        public private(set) var items: [Item]
        public init(chinese: Bool = false) {
            items = chinese ? Self.chineseDefaults : Self.defaults
        }

        public func canSave(_ draft: String) -> Bool {
            guard items.count < Self.customStart + 8, let prompt = ViaChat.validated(draft) else { return false }
            return !items.contains { $0.prompt == prompt }
        }

        public mutating func save(_ draft: String) {
            guard canSave(draft), let prompt = ViaChat.validated(draft) else { return }
            let line = prompt.split(whereSeparator: \.isWhitespace).joined(separator: " ")
            let title = String(line.prefix(24)) + (line.count > 24 ? "…" : "")
            items.append(Item(title: title, prompt: prompt))
        }

        public mutating func remove(_ index: Int) {
            guard index >= Self.customStart, items.indices.contains(index) else { return }
            items.remove(at: index)
        }

        public func filling(_ index: Int, draft: String) -> String? {
            guard items.indices.contains(index) else { return nil }
            let prompt = items[index].prompt
            let existing = draft.trimmingCharacters(in: .whitespacesAndNewlines)
            if existing.isEmpty || existing == prompt { return prompt }
            let combined = prompt + " " + draft
            return ViaChat.validated(combined) == nil ? nil : combined
        }
    }
}

/// App-wide consent for on-device model features, independent of synced Max preferences.
public enum ViaModelConsent {
    public static let preferenceName = "ViaAIChoice.v1"
    public static var deviceAllowed: Bool {
        switch Bundle.main.bundleIdentifier {
        case "com.leyontech.via", "com.leyontech.via.test":
            return UserDefaults.standard.string(forKey: preferenceName) == "device"
        default: return true
        }
    }
}
