import AppKit
import Observation

enum ViaCommand: String {
    case search = "via.search"
    case chat = "via.localChat"

    @MainActor
    static func insert(in result: inout SuggestionResult, engine: SuggestionEngine, query: String) {
        let input = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !input.isEmpty else { return }
        result.items.removeAll { $0.kind == .search || $0.fromSearchEngine }
        let keepFirst = result.inlineCompletion != nil || result.items.first?.startsName == true
            || result.items.first?.kind == .navigate || result.items.first?.tabID != nil
        let rows = [
            Suggestion(id: search.rawValue, kind: .search, title: input, subtitle: engine.searchEngine.name,
                       url: nil, faviconKey: nil, symbol: "magnifyingglass", trailing: "⇧⌘↩", score: 0),
            // A local command has no navigable URL, including for alternate Return actions.
            Suggestion(id: chat.rawValue, kind: .command(chat.rawValue), title: input, subtitle: "Chat",
                       url: nil, faviconKey: nil, symbol: "bubble.left", trailing: "⌃⌘↩", score: 0)
        ]
        result.items.insert(contentsOf: rows, at: keepFirst && !result.items.isEmpty ? 1 : 0)
    }

    @MainActor
    func selection(dark: Bool, referenceBlue: Bool, theme: NSColor) -> NSColor {
        if referenceBlue { return NSColor(hex: self == .search ? "#586F82" : "#15628A") }
        switch self {
        case .search: return dark ? NSColor.white.withAlphaComponent(0.21) : NSColor.black.withAlphaComponent(0.09)
        case .chat: return theme.blended(withFraction: 0.60, of: NSColor(hex: "#15628A")) ?? theme
        }
    }
}

/// Only the submitted prompt enters the local model. The response lives as long as the panel.
@MainActor @Observable
final class ViaCommandReply {
    enum State: String { case idle, generating, ready, failed }
    private(set) var state = State.idle
    private(set) var text: String?
    @ObservationIgnored private var task: Task<Void, Never>?

    func request(_ prompt: String) {
        clear()
        state = .generating
        text = "正在本机生成回答…"
        task = Task { [weak self] in
            let outcome: (State, String)
            do { outcome = (.ready, try await ViaLocalChat.answer(prompt)) }
            catch { outcome = (.failed, error.localizedDescription) }
            guard !Task.isCancelled, let self else { return }
            state = outcome.0
            text = outcome.1
            task = nil
        }
    }

    func clear() {
        task?.cancel()
        task = nil
        state = .idle
        text = nil
    }
}

@MainActor
final class ViaReplyView: NSScrollView {
    private let answer = NSTextView()

    init() {
        super.init(frame: .zero)
        isHidden = true
        drawsBackground = false
        hasVerticalScroller = true
        autohidesScrollers = true
        answer.isEditable = false
        answer.drawsBackground = false
        answer.isVerticallyResizable = true
        answer.autoresizingMask = [.width]
        answer.textContainer?.widthTracksTextView = true
        answer.font = .systemFont(ofSize: 14)
        answer.textContainerInset = .init(width: 10, height: 8)
        documentView = answer
    }

    required init?(coder: NSCoder) { nil }

    func display(_ message: String?, dark: Bool) {
        isHidden = message == nil
        answer.textColor = dark ? .white : .black
        guard answer.string != (message ?? "") else { return }
        answer.string = message ?? ""
        answer.scrollToBeginningOfDocument(nil)
    }
}
