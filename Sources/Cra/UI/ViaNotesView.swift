import AppKit
import Combine
import SwiftUI

extension MainWindowController {
    private var viaNoteScope: ViaNotebook.Scope? {
        guard ViaBuild.enabled, store.prefs.windows.contains(where: { $0.id == windowID }),
              let space = store.space(focusedSpaceID) else { return nil }
        return .init(profile: space.profileID, space: space.id, active: store.activeWindowID == windowID,
                     standaloneWindow: isStandalone, standaloneSpace: store.isStandalone(space: space.id))
    }

    var canShowViaNotes: Bool { viaNoteScope != nil }

    func showViaNotes() {
        guard let window, window.attachedSheet == nil, let scope = viaNoteScope else { NSSound.beep(); return }
        if commandBar.isOpen { commandBar.close() }
        let split = selectedTabID.flatMap { id in
            store.isInSpace(id, focusedSpaceID) ? store.splitContaining(id)?.id : nil
        }
        let editor = ViaNoteEditor(book: ViaNotebook(root: AppPaths.supportDir, scope: scope), split: split)
        DialogPanel.present(over: window) { close in
            ViaNotesView(editor: editor, space: focusedSpace.title, isCurrent: { [weak self] in
                self?.viaNoteScope == scope
            }, close: close)
        }
    }
}

@MainActor
private final class ViaNoteEditor: ObservableObject {
    let book: ViaNotebook
    let split: UUID?
    @Published private(set) var selected: UUID?
    @Published private(set) var notes: [ViaNotebook.Note]?
    @Published private(set) var draft = ""
    @Published private(set) var failure: String?
    @Published private(set) var dirty = false
    private var pending: Task<Void, Never>?
    private var generation = 0

    init(book: ViaNotebook, split: UUID?) {
        self.book = book
        self.split = split
        selected = split
    }

    func load() {
        book.update { [weak self] result in
            Task { @MainActor in
                guard let self else { return }
                do {
                    self.notes = try result.get()
                    self.select(self.split)
                } catch { self.failure = L10n.via("Via couldn’t read the local note safely. The original file is unchanged.", "无法安全读取本地笔记，原文件已保留。") }
            }
        }
    }

    func select(_ id: UUID?) {
        guard flush() else { return }
        selected = id
        draft = notes?.first { $0.id == id }?.markdown ?? ""
    }

    private var edit: ViaNotebook.Edit { .init(id: selected, markdown: draft) }

    func changed(_ text: String) {
        draft = text
        dirty = true
        failure = nil
        generation += 1
        pending?.cancel()
        pending = Task { [weak self, generation] in
            try? await Task.sleep(for: .milliseconds(350))
            guard !Task.isCancelled, let self else { return }
            self.book.update(self.edit) { [weak self] result in
                Task { @MainActor in
                    guard let self, self.generation == generation else { return }
                    self.saved(result)
                }
            }
        }
    }

    /// Capture the old target before allowing any selection, window or Space change.
    @discardableResult func flush() -> Bool {
        guard dirty else { return true }
        generation += 1
        pending?.cancel()
        saved(Result { try book.flush(edit) })
        return !dirty
    }

    private func saved(_ result: Result<[ViaNotebook.Note], Error>) {
        do {
            notes = try result.get()
            failure = nil
            dirty = false
        } catch ViaNotebook.Failure.conflict {
            failure = L10n.via("This note changed in another window. Copy your draft before reopening it.", "笔记已在其他窗口修改。请复制草稿后重新打开。")
        } catch ViaNotebook.Failure.tooLarge {
            failure = L10n.via("Couldn’t save. The limit is 128 KiB per note and 4 MiB per Space.", "未保存。单篇上限 128 KiB，空间上限 4 MiB。")
        } catch {
            failure = L10n.via("Couldn’t save. Check the local data folder.", "保存失败，请检查本地资料目录。")
        }
    }

    func discard() {
        generation += 1
        pending?.cancel()
        dirty = false
    }
}

@MainActor
private struct ViaNotesView: View {
    @ObservedObject var editor: ViaNoteEditor
    let space: String
    let isCurrent: () -> Bool
    let close: () -> Void
    @State private var query = ""
    @State private var preview = false
    @State private var discard = false

    var body: some View {
        VStack(spacing: 14) {
            if !isCurrent() {
                Text(L10n.via("Return to the original Space to see this note.", "请返回原来的空间查看笔记。"))
            } else if let notes = editor.notes {
                HStack(spacing: 16) {
                    sidebar(notes).frame(width: 188)
                    Divider()
                    document
                }
            } else if editor.failure == nil {
                ProgressView().controlSize(.small)
            }
            Spacer(minLength: 0)
            HStack {
                if let failure = editor.failure {
                    Text(failure).foregroundStyle(.red)
                    if editor.dirty {
                        Button(L10n.via("Discard Draft…", "放弃草稿…"), role: .destructive) { discard = true }
                    }
                } else if editor.notes != nil {
                    Text(editor.dirty ? L10n.via("Saving…", "正在保存…") : L10n.via("Saved on this Mac only", "仅保存在本机")).foregroundStyle(.secondary)
                }
                Spacer()
                Button(L10n.tr("Done")) { finish() }.keyboardShortcut(.cancelAction).buttonStyle(.borderedProminent)
            }
        }
        .frame(width: 730, height: 418)
        .padding(20)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        .onAppear { if isCurrent(), editor.notes == nil { editor.load() } }
        .onChange(of: isCurrent()) { _, valid in if !valid { finish() } }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didBecomeMainNotification)
            .merge(with: NotificationCenter.default.publisher(for: NSWindow.didBecomeKeyNotification))) { _ in
            // AppDelegate changes activeWindowID in the same notification.
            Task { @MainActor in if !isCurrent() { finish() } }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.willTerminateNotification)) { _ in
            editor.flush()
        }
        .onDisappear { editor.flush() }
        .alert(L10n.via("Discard unsaved changes?", "放弃未保存的修改？"), isPresented: $discard) {
            Button(L10n.tr("Cancel"), role: .cancel) {}
            Button(L10n.via("Discard", "放弃"), role: .destructive) { editor.discard(); close() }
        }
    }

    private func finish() {
        if editor.flush() { close() }
    }

    private func sidebar(_ notes: [ViaNotebook.Note]) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(verbatim: space).font(.headline).lineLimit(1)
            TextField(L10n.via("Search notes in this Space", "搜索当前空间的笔记"), text: $query).textFieldStyle(.roundedBorder)
            ScrollView {
                LazyVStack(spacing: 3) {
                    let rows = ViaNotebook.rows(notes, currentSplit: editor.split, query: query)
                    if rows.isEmpty { Text(L10n.via("No matching notes", "没有匹配的笔记")).foregroundStyle(.secondary) }
                    ForEach(rows) { note in
                        Button { editor.select(note.id) } label: {
                            HStack(spacing: 8) {
                                Image(systemName: note.id == nil ? "square.stack" : "rectangle.split.2x1")
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(label(note.id)).fontWeight(.medium)
                                    if !note.title.isEmpty {
                                        Text(verbatim: note.title).font(.caption).foregroundStyle(.secondary)
                                    }
                                }.lineLimit(1)
                                Spacer()
                            }
                            .padding(9)
                            .background(Color.primary.opacity(note.id == editor.selected ? 0.09 : 0),
                                        in: RoundedRectangle(cornerRadius: 9))
                            .contentShape(Rectangle())
                        }.buttonStyle(.plain)
                    }
                }
            }
        }
    }

    private func label(_ id: UUID?) -> String {
        id == nil ? L10n.via("Space Notes", "空间笔记") : id == editor.split ? L10n.via("Current Split View", "当前分屏") : L10n.via("Split View Notes", "分屏笔记")
    }

    private var document: some View {
        VStack(spacing: 10) {
            HStack {
                Text(label(editor.selected)).font(.headline)
                Spacer()
                Picker("Markdown", selection: $preview) {
                    Text(L10n.tr("Edit")).tag(false)
                    Text(L10n.tr("Preview")).tag(true)
                }.pickerStyle(.segmented).labelsHidden().frame(width: 132)
                    .disabled(editor.draft.utf8.count > ViaNotebook.noteLimit)
            }
            Group {
                if preview {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 10) {
                            let blocks = ViaNotebook.preview(editor.draft)
                            ForEach(blocks.indices, id: \.self) { index in
                                block(blocks[index])
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .textSelection(.enabled)
                    }
                } else {
                    TextEditor(text: Binding(get: { editor.draft }, set: { editor.changed($0) }))
                        .id(editor.selected)
                        .accessibilityLabel(L10n.via("Markdown notes", "Markdown 笔记"))
                        .font(.system(size: 14, design: .monospaced))
                        .scrollContentBackground(.hidden)
                        .autocorrectionDisabled()
                }
            }
            .padding(12)
            .background(.background.opacity(0.6), in: RoundedRectangle(cornerRadius: 12))
        }
    }

    @ViewBuilder private func block(_ block: ViaNotebook.Block) -> some View {
        switch block.kind {
        case .heading(let level): Text(block.text).font(level == 1 ? .title : .title3).bold()
        case .quote: Text(block.text).foregroundStyle(.secondary).padding(.leading, 12)
        case .code: Text(block.text).font(.system(.body, design: .monospaced)).padding(8)
            .background(.quaternary, in: RoundedRectangle(cornerRadius: 6))
        case .text: Text(block.text)
        }
    }
}
