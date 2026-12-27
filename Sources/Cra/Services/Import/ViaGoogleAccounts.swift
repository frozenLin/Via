import AppKit
import Observation

/// An on-device address book, separate from the sidebar, sync, agent and login stores.
/// A shortcut is always resolved against an existing profile before navigation.
@MainActor
enum ViaGoogleAccounts {
    struct Choice: Identifiable, Hashable {
        let id: UUID
        let title: String
        let owner: UUID?
    }

    private static let file = AppPaths.supportDir.appendingPathComponent("ViaGoogle-Accounts.json")
    @Observable fileprivate final class State {
        var book: ViaGoogleDirectory?
        init(book: ViaGoogleDirectory?) { self.book = book }
        var revision = 0
    }
    private static let state = State(book: read(file, limit: ViaGoogleDirectory.byteLimit)
        .flatMap(ViaGoogleDirectory.decode))
    static var revision: Int { state.revision }

    static func read(_ url: URL, limit: Int) -> Data? {
        let fd = open(url.path, O_RDONLY | O_CLOEXEC | O_NOFOLLOW_ANY | O_NONBLOCK)
        guard fd >= 0 else { return nil }
        let file = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        defer { try? file.close() }
        var s = stat()
        guard fstat(fd, &s) == 0, s.st_mode & S_IFMT == S_IFREG, s.st_nlink == 1,
              s.st_uid == getuid(), s.st_size > 0, s.st_size <= limit else { return nil }
        return try? file.read(upToCount: Int(s.st_size))
    }

    /// Earlier releases only stored one badge per profile. Leave the old files alone
    /// until the first explicit edit succeeds. Stable IDs keep an open picker valid.
    private static func directory(_ profiles: [UUID?]) -> ViaGoogleDirectory? {
        guard AppPaths.usesViaStorage else { return nil }
        if let book = state.book { return book }
        var info = stat()
        guard lstat(file.path, &info) != 0, errno == ENOENT else { return nil }
        var book = ViaGoogleDirectory()
        for owner in profiles {
            let url = AppPaths.viaGoogleIdentity(owner)
            if lstat(url.path, &info) != 0, errno == ENOENT { continue }
            guard let data = read(url, limit: 384 * 1024), let identity = ViaGoogleIdentity.decode(data) else { return nil }
            let id = owner ?? UUID(uuidString: "00000000-0000-0000-0000-000000000000")!
            book.remember(identity, owner: owner, id: id)
        }
        return book
    }

    static func bound(_ profile: UUID?) -> ViaGoogleIdentity? {
        directory([profile])?.entry(for: profile)?.identity
    }

    static func primary(_ profile: UUID?) -> UUID? {
        directory([profile])?.entry(for: profile)?.id
    }

    private static func profiles(_ store: SidebarStore) -> [UUID?] { [nil] + store.profiles.map(\.id) }

    static func choices(_ store: SidebarStore) -> [Choice] {
        let live = profiles(store)
        guard let book = directory(live) else { return [] }
        let rows = book.entries.filter { live.contains($0.owner) }
        let names = ViaSpaceMenu.labels(rows.map {
            $0.identity.label + " · " + String(store.profileName($0.owner).prefix(32))
        })
        return zip(rows, names).map { Choice(id: $0.id, title: $1, owner: $0.owner) }
    }

    private static func update(_ store: SidebarStore, _ edit: (inout ViaGoogleDirectory) -> Bool) -> Bool {
        let ids = profiles(store)
        if var book = directory(ids), edit(&book),
           let data = try? JSONEncoder().encode(book), ViaGoogleDirectory.decode(data) != nil,
           (try? data.write(to: file, options: .atomic)) != nil {
            let migrating = state.book == nil
            state.book = book
            state.revision &+= 1
            if migrating { for id in ids { _ = unlink(AppPaths.viaGoogleIdentity(id).path) } }
            return true
        }
        let alert = NSAlert()
        alert.messageText = L10n.via("Couldn’t save the Google account shortcut", "未保存 Google 账号入口")
        alert.informativeText = L10n.via("Check the source profile and local data folder. Your website sign-ins are unchanged.",
                                         "请检查来源个人资料和本机数据目录，原有的网站登录不受影响。")
        alert.runModal()
        return false
    }

    @discardableResult
    static func select(_ account: UUID?, for profile: UUID?, in store: SidebarStore) -> Bool {
        guard profiles(store).contains(profile),
              account == nil || choices(store).contains(where: { $0.id == account }) else { return false }
        return update(store) { $0.set(account, for: profile) }
    }

    @discardableResult
    static func select(_ assignments: [UUID: UUID], in store: SidebarStore) -> Bool {
        guard !assignments.isEmpty else { return true }
        let live = Set(store.profiles.map(\.id)), known = Set(choices(store).map(\.id))
        guard Set(assignments.keys).isSubset(of: live), Set(assignments.values).isSubset(of: known) else { return false }
        return update(store) { book in
            assignments.allSatisfy { book.set($0.value, for: $0.key) }
        }
    }

    static func remember(_ identity: ViaGoogleIdentity, owner: UUID?, in store: SidebarStore) -> Bool {
        guard profiles(store).contains(owner) else { return false }
        let prior = directory([owner])?.matching(identity.label, owner: owner)
        if let prior, prior.identity != identity {
            let alert = NSAlert()
            alert.messageText = L10n.via("Update the “\(prior.identity.label)” shortcut?", "更新已有的「\(prior.identity.label)」入口？")
            alert.informativeText = L10n.via("This changes the avatar in every profile that uses this shortcut. For a different account, cancel and choose a new name.",
                                             "使用此入口的所有个人资料都会更换头像。若这是另一个账号，请取消并使用不同的名称。")
            alert.addButton(withTitle: L10n.via("Update Shortcut", "更新已有入口"))
            alert.addButton(withTitle: L10n.tr("Cancel"))
            guard alert.runModal() == .alertFirstButtonReturn, profiles(store).contains(owner) else { return false }
        }
        return update(store) { book in
            guard book.matching(identity.label, owner: owner) == prior else { return false }
            book.remember(identity, owner: owner)
            return true
        }
    }

    static func forget(_ id: UUID, in store: SidebarStore) {
        _ = update(store) { $0.forget(id); return true }
    }

    static func remove(profile: UUID, in store: SidebarStore) -> Bool {
        guard state.book != nil || FileManager.default.fileExists(atPath: file.path) else { return true }
        return update(store) { $0.remove(profile: profile); return true }
    }
}
