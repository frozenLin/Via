import AppKit
import CraCore
import Darwin

/// A single, in-memory pairing. Only the transport primitives are shared with Cra's general MCP service.
@MainActor
final class ViaAgent {
    static let shared = ViaAgent()
    private typealias Policy = ViaAgentPolicy
    private weak var owner: MainWindowController?
    private weak var observed: SidebarStore?
    private var scope: Scope?
    private var access: Policy.Access?
    private var endpoint: MCPListener?
    private var listener: DispatchSourceRead?
    private var client: DispatchSourceRead?
    private var fd: Int32 = -1
    private var deadline = ContinuousClock.now
    private var timer: Timer?
    private var dialog: NSAlert?
    private var lines = MCPLines(limit: Policy.limit)
    private var session = UUID()
    private var ticket: Snapshot?
    private var lastProposal: ContinuousClock.Instant?
    private var reviewUntil: ContinuousClock.Instant?
    private var busy = false
    private var reads = 0

    private struct Scope: Equatable {
        let window: UUID
        let space: UUID
        let profile: UUID?
        let today: UUID
        let pins: UUID
    }

    private struct Snapshot {
        let ticket: Policy.Ticket
        let query: String
        let order: [UUID]
        let until = ContinuousClock.now + .seconds(60)
    }

    private func current(_ main: MainWindowController?) -> Scope? {
        guard let main, !main.isStandalone, let window = main.window, window.isVisible,
              main.store.activeWindowID == main.windowID, main.store.prefs.windows.contains(where:{ $0.id == main.windowID }),
              let s = main.store.space(main.focusedSpaceID), !main.store.isStandalone(space:s.id),
              s.standaloneWindowID == nil, s.theme != .incognito,
              s.profileID == nil || main.store.profile(s.profileID) != nil else { return nil }
        return Scope(window:main.windowID, space:s.id, profile:s.profileID,
                     today:s.todayContainerID, pins:s.pinnedContainerID)
    }

    @discardableResult private func validate() -> Bool {
        guard let scope else { return false }
        guard current(owner) == scope, .now < deadline, .now < (reviewUntil ?? deadline),
              fd < 0 || MCPConnection.peerIsOpen(fd) else {
            stop()
            return false
        }
        return true
    }

    func manage(_ main: MainWindowController?) {
        if scope != nil {
            stop()
            notice(L10n.via("Local agent disconnected", "本地 Agent 已断开"), L10n.via("Access and pending proposals have expired.", "授权和未确认的提案均已失效。"))
            return
        }
        guard let main, let target = current(main) else {
            notice(L10n.via("Unable to pair", "无法配对"), L10n.via("Select a space in a regular window first.", "请先选择一个普通窗口的 Space。"))
            return
        }
        guard main.window?.attachedSheet == nil else { return }
        do {
            let endpoint = try MCPListener(path:AppPaths.file("via-agent.sock").path)
            let socket = try endpoint.bind()
            self.endpoint = endpoint
            owner = main
            scope = target
            if observed !== main.store {
                observed = main.store
                main.store.onChange.append { [weak self] in self?.validate() }
            }
            main.store.viaContextChanged = { [weak self] in self?.validate() }
            deadline = .now + .seconds(60)
            let timer = Timer(timeInterval:0.5, repeats:true) { [weak self] _ in
                MainActor.assumeIsolated { self?.reads = 0; self?.validate() }
            }
            self.timer = timer
            RunLoop.main.add(timer, forMode:.common)
            let source = DispatchSource.makeReadSource(fileDescriptor:socket, queue:.main)
            let id = session
            source.setEventHandler { [weak self] in
                guard let self, self.session == id, self.fd < 0, self.validate() else { return }
                self.acceptClient(socket)
            }
            source.setCancelHandler { close(socket) }
            listener = source
            source.resume()
            let alert = NSAlert()
            alert.messageText = L10n.via("Waiting for a local agent", "等待本地 Agent")
            alert.informativeText = L10n.via("Within 60 seconds, run scripts/via-agent or start a query from your configured local client. Check that both codes match before pairing.", "请在 60 秒内运行 scripts/via-agent 或让已配置的本机客户端发起查询。配对前请核对两边的数字。")
            alert.addButton(withTitle:L10n.via("Cancel", "取消"))
            show(alert) { [weak self] _ in
                guard let self else { return }
                if self.fd < 0 { self.stop() } else { self.authorize() }
            }
        } catch {
            stop()
            notice(L10n.via("Unable to start the local agent", "无法启动本地 Agent"), L10n.via("Check the data folder permissions and path length, and close any other copies of Via.", "请检查资料目录权限、路径长度和其他 Via 实例。"))
        }
    }

    func stop() {
        observed?.viaContextChanged = nil
        session = UUID()
        scope = nil
        access = nil
        ticket = nil
        lastProposal = nil
        reviewUntil = nil
        busy = false
        reads = 0
        timer?.invalidate()
        timer = nil
        owner = nil
        if let sheet = dialog?.window { sheet.sheetParent?.endSheet(sheet) }
        dialog = nil
        listener?.cancel()
        listener = nil
        endpoint?.stop()
        endpoint = nil
        if fd >= 0 { shutdown(fd, SHUT_RDWR) }
        client?.cancel()
        client = nil
        fd = -1
        lines = MCPLines(limit:Policy.limit)
    }

    private func acceptClient(_ socket: Int32) {
        let peer = accept(socket, nil, nil)
        guard peer >= 0 else { return }
        var uid: uid_t = 0, gid: gid_t = 0
        var one: Int32 = 1, size: Int32 = 131072
        guard getpeereid(peer, &uid, &gid) == 0, uid == getuid(),
              fcntl(peer, F_SETFD, FD_CLOEXEC) == 0, fcntl(peer, F_SETFL, O_NONBLOCK) == 0,
              setsockopt(peer, SOL_SOCKET, SO_NOSIGPIPE, &one, socklen_t(MemoryLayout<Int32>.size)) == 0 else {
            close(peer)
            return
        }
        setsockopt(peer, SOL_SOCKET, SO_SNDBUF, &size, socklen_t(MemoryLayout<Int32>.size))
        fd = peer
        listener?.cancel()
        listener = nil
        let id = session
        let source = DispatchSource.makeReadSource(fileDescriptor:peer, queue:.main)
        source.setCancelHandler { close(peer) }
        source.setEventHandler { [weak self] in
            guard let self, self.session == id, self.validate() else { return }
            self.read()
        }
        client = source
        source.resume()
        guard let sheet = dialog?.window, let parent = sheet.sheetParent else { stop(); return }
        parent.endSheet(sheet)
    }

    private func authorize() {
        guard let owner, validate() else { return }
        let code = Int.random(in:100000...999999)
        send(["pair":code])
        guard validate() else { return }
        let history = NSButton(checkboxWithTitle:L10n.via("Also allow browsing history sites across this profile", "也允许查询整个 Profile 的历史站点"), target:nil, action:nil)
        let bookmarks = NSButton(checkboxWithTitle:L10n.via("Also allow bookmarked sites across this profile", "也允许查询整个 Profile 的书签站点"), target:nil, action:nil)
        let options = NSStackView(views:[history,bookmarks])
        options.orientation = .vertical
        options.alignment = .leading
        options.frame.size = options.fittingSize
        let alert = NSAlert()
        alert.messageText = L10n.via("Check pairing code \(code)", "核对配对码 \(code)")
        let name = owner.store.profile(owner.focusedSpace.profileID)?.name ?? "Default"
        alert.informativeText = L10n.via("""
        Allow only if your client shows the same code. It can see “\(owner.focusedSpace.title)” and tab sites. Organizing tabs requires separate confirmation.
        The options below include other spaces in “\(name)”. Access expires in 15 minutes or when you switch windows or spaces. Use the pairing menu to disconnect sooner.
        """, """
        仅在客户端显示相同数字时允许。可读取「\(owner.focusedSpace.title)」及标签站点，整理仍需单独确认。
        下方两个范围包含「\(name)」的其他 Space。授权最长 15 分钟，切换窗口或空间即断开。再次点击配对菜单可撤销。
        """)
        alert.accessoryView = options
        alert.addButton(withTitle:L10n.via("Deny", "拒绝"))
        alert.addButton(withTitle:L10n.via("Allow This Connection", "允许本次连接"))
        deadline = .now + .seconds(60)
        show(alert) { [weak self] result in
            guard let self, result == .alertSecondButtonReturn, self.validate() else { self?.stop(); return }
            self.access = .init(history:history.state == .on, bookmarks:bookmarks.state == .on)
            self.deadline = .now + .seconds(900)
            self.send(["ok":true,"history":history.state == .on,"bookmarks":bookmarks.state == .on])
        }
    }

    private func notice(_ title:String, _ body:String) {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = body
        alert.runModal()
    }

    private func show(_ alert:NSAlert, reply:@escaping (NSApplication.ModalResponse) -> Void) {
        guard let window = owner?.window, dialog == nil else { stop(); return }
        let id = session
        dialog = alert
        alert.beginSheetModal(for:window) { [weak self] choice in
            guard let self, self.session == id else { return }
            // AppKit can invoke the completion while the retiring sheet is still attached.
            // Do not send a permission reply or present the next dialog during that interval.
            Task { @MainActor [weak self, weak window] in
                for _ in 0..<40 {
                    guard let self, let window, self.session == id, self.validate() else { return }
                    if window.attachedSheet == nil {
                        self.dialog = nil
                        reply(choice)
                        return
                    }
                    try? await Task.sleep(for:.milliseconds(25))
                }
                if self?.session == id { self?.stop() }
            }
        }
    }

    private func send(_ response:[String:Any]) {
        guard validate(), fd >= 0, let data = try? JSONSerialization.data(withJSONObject:response),
              MCPConnection.write(data + Data([10]), to:fd) else { stop(); return }
    }

    private func read() {
        var buffer = [UInt8](repeating:0, count:4096)
        let n = Darwin.read(fd, &buffer, buffer.count)
        if n < 0 && [EAGAIN,EWOULDBLOCK,EINTR].contains(errno) { return }
        guard n > 0, access != nil, !busy, dialog == nil else { stop(); return }
        for piece in lines.feed(Data(buffer.prefix(n))) {
            reads += 1
            guard reads <= 16, !busy, dialog == nil, let access, case .line(let data) = piece else { stop(); return }
            guard let request = Policy.decode(data, access:access) else { send(["error":"denied"]); continue }
            handle(request)
        }
    }

    private func handle(_ request:Policy.Request) {
        guard let owner, let scope, validate() else { return }
        let store = owner.store
        switch request {
        case .spaces:
            send(["rows":[["name":owner.focusedSpace.title]]])
        case .tabs(let q):
            let rows = tabs(store, scope, q)
            let view = Policy.Ticket(rows:rows)
            ticket = Snapshot(ticket:view, query:q, order:order(store, scope))
            send(["revision":view.id.uuidString, "rows":rows.map { tab -> [String:Any] in
                ["id":tab.id.uuidString, "site":Policy.origin(tab.url) ?? "", "loose":tab.loose]
            }])
        case .history(let q):
            let entries = store.history.values.filter { CommandBarProfileScope.suggests($0, on:scope.profile) }
            let sites = entries.sorted { $0.lastVisit > $1.lastVisit }.lazy.compactMap { Policy.origin($0.url) }
            sendSites(sites, q)
        case .bookmarks(let q):
            let id = session
            let profile = scope.profile
            let file = AppPaths.chromiumCache.appendingPathComponent(store.profile(profile)?.directoryName ?? "Default")
            busy = true
            Task { [weak self] in
                let extra = await Task.detached { ViaAgent.extraSites(file) }.value
                guard let self, self.session == id, self.validate() else { return }
                self.busy = false
                self.sendSites(self.savedSites(store, profile) + extra, q)
            }
        case .propose(let request):
            review(request, owner, scope)
        }
    }

    private func sendSites<S: Sequence>(_ sites:S, _ query:String) where S.Element == String {
        let matches = sites.lazy.filter { query.isEmpty || $0.localizedCaseInsensitiveContains(query) }
        send(["rows":matches.prefix(120).map { ["site":$0] }])
    }

    private func order(_ store:SidebarStore, _ scope:Scope) -> [UUID] {
        store.children(of:scope.today).map(\.id)
    }

    private func tabs(_ store:SidebarStore, _ scope:Scope, _ query:String) -> [Policy.Tab] {
        var entries:[Policy.Tab] = []
        for root in [scope.today, scope.pins] {
            for item in store.tabs(under:root) {
                guard let tab = item.tab, tab.containerID == nil, store.spaceID(ofItem:item.id) == scope.space,
                      store.profileID(item:item.id) == scope.profile,
                      let site = Policy.origin(tab.url), query.isEmpty || site.localizedCaseInsensitiveContains(query) else { continue }
                entries.append(.init(id:item.id, url:tab.url, title:item.displayTitle, loose:item.parentID == scope.today))
                if entries.count == 120 { return entries }
            }
        }
        return entries
    }

    private func savedSites(_ store:SidebarStore, _ profile:UUID?) -> [String] {
        var seen = Set<UUID>(), sites = [String]()
        for space in store.spaces(usingProfile:profile) where !store.isStandalone(space:space.id) {
            for root in [space.favoritesContainerID,space.pinnedContainerID] where seen.insert(root).inserted {
                for item in store.tabs(under:root) {
                    guard let tab = item.tab, tab.containerID == nil,
                          store.profilePath(item:item.id) == store.profilePath(profile:profile),
                          let site = Policy.origin(tab.savedURL.isEmpty ? tab.url : tab.savedURL) else { continue }
                    sites.append(site)
                }
            }
        }
        return sites
    }

    nonisolated private static func extraSites(_ profile:URL) -> [String] {
        let dir = open(profile.path, O_DIRECTORY | O_RDONLY | O_NOFOLLOW | O_CLOEXEC)
        guard dir >= 0 else { return [] }
        defer { close(dir) }
        let file = openat(dir, "Bookmarks", O_RDONLY | O_NOFOLLOW | O_CLOEXEC | O_NONBLOCK)
        guard file >= 0 else { return [] }
        let handle = FileHandle(fileDescriptor:file, closeOnDealloc:true)
        var s = stat()
        guard fstat(file, &s) == 0, s.st_uid == getuid(), s.st_mode & S_IFMT == S_IFREG,
              s.st_nlink == 1, s.st_size > 0, s.st_size <= 8*1024*1024,
              let data = try? handle.read(upToCount:Int(s.st_size)) else { return [] }
        return Policy.extraBookmarks(data)
    }

    private func review(_ request:Policy.Group, _ main:MainWindowController, _ scope:Scope) {
        let before = ticket
        ticket = nil // A rejection, timeout or invalid request consumes the revision too.
        func plan(_ snapshot:Snapshot) -> TidyTabs.Plan? {
            let store = main.store
            guard !store.tidyingSpaces.contains(scope.space), order(store,scope) == snapshot.order else { return nil }
            return snapshot.ticket.plan(request, live:tabs(store,scope,snapshot.query), expired:.now >= snapshot.until)
        }
        guard let before, let first = plan(before), let indices = first.newGroups.first?.tabs,
              lastProposal.map({ $0 + .seconds(3) <= .now }) ?? true else { send(["error":"stale"]); return }
        lastProposal = .now
        let rows = before.ticket.rows
        let alert = NSAlert()
        alert.messageText = L10n.via("Move \(indices.count) Today tabs to a new group?", "将 \(indices.count) 个 Today 标签移入新分组？")
        alert.informativeText = L10n.via("Create “\(request.name)” in “\(main.focusedSpace.title)”. Only the tabs below will move, in their current order. Use ⌘Z to undo.", "「\(main.focusedSpace.title)」内的新分组为「\(request.name)」。仅移动下列标签，保留相对顺序。可用 ⌘Z 撤销。")
        let labels = indices.map { index -> NSTextField in
            let row = rows[index]
            let title = row.title.components(separatedBy:.controlCharacters).joined(separator:" ")
            let label = NSTextField(labelWithString:"\(Policy.origin(row.url) ?? "")    \(title.prefix(64))")
            label.lineBreakMode = .byTruncatingTail
            label.widthAnchor.constraint(lessThanOrEqualToConstant:430).isActive = true
            return label
        }
        let list = NSStackView(views:labels)
        list.orientation = .vertical
        list.alignment = .leading
        list.frame.size = list.fittingSize
        alert.accessoryView = list
        alert.addButton(withTitle:L10n.via("Deny", "拒绝"))
        alert.addButton(withTitle:L10n.via("Confirm Move", "确认整理"))
        alert.addButton(withTitle:L10n.via("Disconnect", "断开授权"))
        reviewUntil = before.until
        show(alert) { [weak self] result in
            guard let self, self.validate() else { return }
            self.reviewUntil = nil
            if result == .alertThirdButtonReturn { self.stop(); return }
            guard result == .alertSecondButtonReturn else { self.send(["error":"declined"]); return }
            guard let plan = plan(before) else { self.send(["error":"stale"]); return }
            let selected = indices.map { rows[$0].id }
            let compact = TidyTabs.Proposal(name:request.name, tabs:Array(selected.indices))
            main.store.applyTidy(.init(newGroups:[compact], joins:plan.joins), tabIDs:selected, in:scope.space)
            self.send(["ok":true, "moved":selected.count])
        }
    }
}
