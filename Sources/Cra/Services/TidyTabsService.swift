import AppKit
import Foundation
import Observation
#if canImport(FoundationModels)
import FoundationModels
#endif

/// Tidy Tabs uses the on-device model where available, then local topic rules. Other Max
/// features still rely on the actual OS model availability reported by this service.
@MainActor @Observable
final class TidyTabsService {
    /// Read again when Cra comes to the front and while Settings shows it, so turning Apple
    /// Intelligence on in System Settings shows the button without a relaunch.
    private(set) var status: Status = .needsNewerMacOS {
        didSet {
            if status != .available {
                NotificationCenter.default.post(name: AskOnPage.unavailableNotification, object: self)
            }
        }
    }

    @ObservationIgnored var downloadsUnavailable: () -> Void = {}

    @ObservationIgnored var previewsUnavailable: () -> Void = {}

    @ObservationIgnored var titlesUnavailable: () -> Void = {}

    @ObservationIgnored var notifyMeUnavailable: () -> Void = {}

    @ObservationIgnored private let generate: Generate

    @ObservationIgnored private let availability: (@MainActor () -> Bool)?
    @ObservationIgnored private let localTopics: Bool

    @ObservationIgnored private var runs: [Key: Run] = [:]

    @ObservationIgnored private var activation: NSObjectProtocol?

    init(generate: Generate? = nil, modelAvailable: (@MainActor () -> Bool)? = nil) {
        self.generate = generate ?? Self.ask
        self.availability = modelAvailable
        self.localTopics = generate == nil && modelAvailable == nil && !Self.fakeModel
        refresh()
    }

    deinit {
        if let activation { NotificationCenter.default.removeObserver(activation) }
        let pending = Array(runs)
        pending.forEach { $0.value.task?.cancel() }
        Task { @MainActor in
            for (key, run) in pending {
                run.delay?.cancel()
                run.store?.setTidying(key.space, false)
            }
        }
    }
}

extension TidyTabsService {
    static let shared: TidyTabsService = {
        let service = TidyTabsService()
        service.activation = NotificationCenter.default.addObserver(forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak service] _ in
            MainActor.assumeIsolated { service?.refresh() }
        }
        return service
    }()

    /// Where Apple Intelligence stands on this Mac, as Settings explains it (CraCore decides).
    typealias Status = AppleIntelligenceStatus

    var modelAvailable: Bool { status == .available }

    /// Re-read where it matters (a download's rename, an Ask request and its answer), even before the
    /// cached status refreshes.
    var currentModelAvailable: Bool { Self.currentStatus() == .available }

    typealias Generate = @MainActor (TidyTabs.Request) async throws -> TidyTabsModel.Answer

    struct Review {
        let current: @MainActor () -> Bool
        let choose: @MainActor (TidyTabsModel.Answer, TidyTabs.Plan, Int) async -> TidyTabs.Plan?
        let notify: @MainActor (String) -> Void
    }

    private struct Key: Hashable { let store: ObjectIdentifier; let space: UUID }

    private struct Run {
        let token = UUID()
        weak var store: SidebarStore?
        let today: UUID
        let started: Date
        let excluded: [UUID]
        let review: Review?
        var task: Task<Void, Never>?
        var delay: ScheduledWork?
    }

    /// A failure keeps the request it sent: Arc hides Tidy after any run, even one that grouped nothing.
    private enum Outcome { case success(TidyTabsModel.Answer), failure(TidyTabs.Request) }

    func refresh() {
        let now = Self.currentStatus()
        // Invalidate synchronously even if the unavailable status was already cached.
        if now != .available {
            if !localTopics || status == .available { cancelAll() }
            downloadsUnavailable(); previewsUnavailable(); titlesUnavailable(); notifyMeUnavailable()
        }
        if now != status { status = now }
        else if now != .available {
            // A repeated unavailable refresh must invalidate work even when the UI cache did not change.
            NotificationCenter.default.post(name: AskOnPage.unavailableNotification, object: self)
        }
    }

    func cancelAll(store: SidebarStore? = nil) {
        let owner = store.map(ObjectIdentifier.init)
        let keys = runs.keys.filter { owner == nil || $0.store == owner }
        for key in keys { if let token = runs[key]?.token { finish(key, token: token) } }
    }

    func cancel(_ sid: UUID, store: SidebarStore) {
        let key = Key(store: ObjectIdentifier(store), space: sid)
        if let token = runs[key]?.token { finish(key, token: token) }
    }

    private var eligibleProvider: Bool { localTopics || (availability?() ?? currentModelAvailable) }

    private static func currentStatus() -> Status {
        guard ViaModelConsent.deviceAllowed else { return .off }
        // A test copy can stand in a fixed model (CRA_TIDY_FAKE_MODEL=1) where Apple Intelligence is off,
        // or show Settings as a Mac without it would (=off, =preparing, =ineligible for Intel, =not-offered for
        // Apple silicon whose Apple Intelligence keeps the model from apps, as in China on macOS 27.3).
        switch ProcessInfo.processInfo.environment["CRA_TIDY_FAKE_MODEL"] {
        case "1": return .available
        case "off": return .off
        case "preparing": return .preparing
        case "ineligible": return Status(reason: .deviceNotEligible, hardware: .intel)
        case "not-offered": return Status(reason: .deviceNotEligible, hardware: .appleSilicon)
        default: break
        }
        #if canImport(FoundationModels)
        if #available(macOS 26.0, *) {
            let reason: Status.Reason?
            switch SystemLanguageModel.default.availability {
            case .available: reason = nil
            case .unavailable(.appleIntelligenceNotEnabled): reason = .appleIntelligenceNotEnabled
            case .unavailable(.modelNotReady): reason = .modelNotReady
            case .unavailable(.deviceNotEligible): reason = .deviceNotEligible
            case .unavailable: reason = .other
            }
            return Status(reason: reason, hardware: hardware)
        }
        #endif
        return .needsNewerMacOS
    }

    /// Apple silicon, the Intel copy under Rosetta, or an Intel Mac: FoundationModels says only that
    /// the device isn't eligible, which on Apple silicon means Apple doesn't offer apps the model (#538).
    private static let hardware: Status.Hardware = {
        func flag(_ name: String) -> Bool {
            var value: Int32 = 0
            var size = MemoryLayout<Int32>.size
            return sysctlbyname(name, &value, &size, nil, 0) == 0 && value == 1
        }
        #if arch(arm64)
        return .appleSilicon
        #else
        return flag("sysctl.proc_translated") ? .rosetta : .intel
        #endif
    }()

    /// System Settings ▸ Apple Intelligence & Siri (the Siri-Settings extension's pane).
    static let systemSettingsURL = URL(string: "x-apple.systempreferences:com.apple.Siri-Settings.extension")!

    func openSystemSettings() {
        NSWorkspace.shared.open(Self.systemSettingsURL)
    }

    /// Whether the divider may show Tidy for this space now.
    func offers(_ sid: UUID, store: SidebarStore) -> Bool {
        (localTopics || modelAvailable) && store.settings.tidyTabs && store.canTidy(sid)
    }

    /// The retained provider task completes after its outcome has scheduled/applied the minimum
    /// animation. The service also owns any remaining delay; settings and lifecycle cancellation
    /// invalidate both without waiting for an uncooperative provider.
    @discardableResult
    func tidy(_ sid: UUID, store: SidebarStore, review: Review? = nil,
              preferred: Generate? = nil) -> Task<Void, Never>? {
        let key = Key(store: ObjectIdentifier(store), space: sid)
        if let old = runs[key], old.store !== store { finish(key, token: old.token) }
        guard store.settings.tidyTabs, eligibleProvider, store.canTidy(sid),
              runs[key] == nil, !store.tidyingSpaces.contains(sid), let space = store.space(sid) else { return nil }
        let loose = store.tidyCandidates(sid).prefix(TidyTabs.maximumTabs)
        var excluded = [UUID]()
        let tabs = loose.compactMap { item -> TidyTabs.Tab? in
            if !localTopics {
                return .init(id: item.id, title: item.displayTitle, host: item.tab.flatMap { URL(string: $0.url)?.host() } ?? "")
            }
            let candidate = Self.candidate(item)
            if candidate == nil { excluded.append(item.id) }
            return candidate
        }
        let groups = store.tabGroups(in: sid).map { TidyTabs.ExistingGroup(id: $0.id, name: $0.title ?? "") }
        guard let request = TidyTabs.request(tabs: tabs, existingGroups: groups,
                                             maximumBytes: TidyTabsModel.promptByteLimit) else {
            if !excluded.isEmpty { store.markTidied(sid, tabIDs: excluded) }
            return nil
        }
        let run = Run(store: store, today: space.todayContainerID, started: store.clock.now, excluded: excluded, review: review)
        runs[key] = run
        store.setTidying(sid, true)
        let generate = self.generate, token = run.token
        let task = Task { @MainActor [weak self] in
            await withTaskCancellationHandler {
                do {
                    try Task.checkCancellation()
                    let answer: TidyTabsModel.Answer
                    if let preferred {
                        do { answer = try await preferred(request) }
                        catch is CancellationError { throw CancellationError() }
                        catch {
                            try Task.checkCancellation()
                            answer = try await generate(request)
                        }
                    } else { answer = try await generate(request) }
                    try Task.checkCancellation()
                    self?.generated(.success(answer), key: key, token: token)
                } catch is CancellationError {
                    self?.finish(key, token: token)
                } catch {
                    CraLog.note(error is TidyTabsModel.Failure ? "Tidy Tabs: model unavailable or context limit" : "Tidy Tabs: generation failed")
                    if Task.isCancelled { self?.finish(key, token: token) }
                    else { self?.generated(.failure(request), key: key, token: token) }
                }
            } onCancel: { [weak self] in
                Task { @MainActor [weak self] in self?.finish(key, token: token) }
            }
        }
        runs[key]?.task = task
        return task
    }

    private func generated(_ outcome: Outcome, key: Key, token: UUID) {
        guard let run = runs[key], run.token == token else { return }
        runs[key]?.task = nil
        guard let store = run.store, eligible(key, run: run, store: store) else { finish(key, token: token); return }
        let rest = TidyTabs.minimumRun - store.clock.now.timeIntervalSince(run.started)
        if rest > 0 {
            runs[key]?.delay = store.clock.after(rest) { [weak self] in self?.apply(outcome, key: key, token: token) }
        } else { apply(outcome, key: key, token: token) }
    }

    private func eligible(_ key: Key, run: Run, store: SidebarStore) -> Bool {
        store.settings.tidyTabs && eligibleProvider && !store.isIncognito(space: key.space)
            && store.space(key.space)?.todayContainerID == run.today && store.item(run.today) != nil
    }

    private func apply(_ outcome: Outcome, key: Key, token: UUID) {
        guard let run = runs[key], run.token == token else { return }
        guard let store = run.store, eligible(key, run: run, store: store) else { finish(key, token: token); return }
        switch outcome {
        case .success(let answer):
            let plan = answer.request.plan(answer.proposals)
            if let review = run.review {
                guard review.current(), unchanged(answer.request, in: store, space: key.space, today: run.today) else {
                    finish(key, token: token)
                    return
                }
                guard !plan.isEmpty else {
                    review.notify(L10n.via("No suitable groups found. Your tabs stayed in place.", "没有找到合适的分组，标签保持原位"))
                    finish(key, token: token)
                    return
                }
                runs[key]?.task = Task { @MainActor [weak self] in
                    let selected = await review.choose(answer, plan, run.excluded.count)
                    guard let self, self.runs[key]?.token == token else { return }
                    defer { self.finish(key, token: token) }
                    guard let selected, !selected.isEmpty, review.current(), self.eligible(key, run: run, store: store) else { return }
                    guard self.unchanged(answer.request, in: store, space: key.space, today: run.today) else {
                        review.notify(L10n.via("Tabs or groups changed. Try Tidy Tabs again.", "标签或分组已改变，请重新整理"))
                        return
                    }
                    let moved = (selected.newGroups.flatMap(\.tabs) + selected.joins.values.flatMap { $0 }).count
                    store.applyTidy(selected, tabIDs: answer.request.tabIDs, in: key.space, partial: selected != plan)
                    store.markTidied(key.space, tabIDs: run.excluded)
                    review.notify(L10n.via("Organized \(L10n.plural("%lld tabs", moved)). Press ⌘Z to undo.", "已整理 \(moved) 个标签，按 ⌘Z 撤销"))
                    CraLog.note("Tidy Tabs: reviewed \(moved) tabs")
                }
                return
            }
            if localTopics && !unchanged(answer.request, in: store, space: key.space, today: run.today) {
                finish(key, token: token)
                return
            }
            store.applyTidy(plan, tabIDs: answer.request.tabIDs, in: key.space)
            // What the run did: proposals are one per tab since the per-tab answer, so their count said nothing (#594).
            let names = TidyTabs.distinctNames(answer.proposals)
            CraLog.note("Tidy Tabs: completed \(answer.request.tabs.count) tabs, \(names) proposed groups, "
                + "\(plan.newGroups.count) new, \(plan.joins.values.reduce(0) { $0 + $1.count }) joined")
        case .failure(let request):
            store.markTidied(key.space, tabIDs: request.tabIDs)
        }
        if !run.excluded.isEmpty { store.markTidied(key.space, tabIDs: run.excluded) }
        finish(key, token: token)
    }

    /// A sheet can outlive a page load, a group rename or an operation in another window.
    private func unchanged(_ request: TidyTabs.Request, in store: SidebarStore, space: UUID, today: UUID) -> Bool {
        let current = request.tabIDs.compactMap { id -> TidyTabs.Tab? in
            guard let item = store.item(id), item.parentID == today else { return nil }
            return Self.candidate(item)
        }
        let groups = store.tabGroups(in: space).map { TidyTabs.ExistingGroup(id: $0.id, name: $0.title ?? "") }
        return TidyTabs.request(tabs: current, existingGroups: groups, maximumBytes: TidyTabsModel.promptByteLimit) == request
    }

    private func finish(_ key: Key, token: UUID) {
        guard let run = runs[key], run.token == token else { return }
        runs[key] = nil
        run.store?.setTidying(key.space, false)
        run.delay?.cancel()
        run.task?.cancel()
    }

    private static func candidate(_ item: SidebarItem) -> TidyTabs.Tab? {
        ViaTabTopics.candidate(id: item.id, title: item.displayTitle, url: item.tab?.url ?? "")
    }

    private static func ask(_ request: TidyTabs.Request) async throws -> TidyTabsModel.Answer {
        if fakeModel { return try await fakeAnswer(request) }
        if currentStatus() == .available {
            do {
                let answer = try await TidyTabsModel.group(request)
                let plan = answer.request.plan(answer.proposals)
                if answer.proposals.allSatisfy({ ViaTabTopics.isSafeLabel($0.name) }),
                   !plan.joins.isEmpty || plan.newGroups.contains(where: { $0.tabs.count >= 2 }) {
                    CraLog.note("Tidy Tabs: on-device model")
                    return answer
                }
            } catch is CancellationError { throw CancellationError() }
            catch { /* Model readiness, context and language errors fall back to local grouping. */ }
        }
        try Task.checkCancellation()
        let proposals = await topics(request)
        CraLog.note("Tidy Tabs: offline topics")
        return .init(request: request, proposals: proposals, provider: L10n.via("Local topic rules", "本机主题规则"))
    }

    private nonisolated static func topics(_ request: TidyTabs.Request) async -> [TidyTabs.Proposal] {
        ViaTabTopics.proposals(request, chinese: L10n.language.hasPrefix("zh"))
    }

    // MARK: Test model

    static let fakeModel = ProcessInfo.processInfo.environment["CRA_TIDY_FAKE_MODEL"] == "1"

    /// Groups tabs by site, named after it, after a model-like pause: enough to drive the UI in a
    /// test copy on a Mac without Apple Intelligence.
    private static func fakeAnswer(_ request: TidyTabs.Request) async throws -> TidyTabsModel.Answer {
        try await Task.sleep(for: .seconds(1.6))
        var bySite: [String: [Int]] = [:]
        var order: [String] = []
        for (id, tab) in request.tabs.enumerated() {
            let site = tab.host.isEmpty ? "Tabs" : tab.host
            if bySite[site] == nil { order.append(site) }
            bySite[site, default: []].append(id)
        }
        return TidyTabsModel.Answer(request: request, proposals: order.map {
            TidyTabs.Proposal(name: $0.replacingOccurrences(of: "www.", with: ""), tabs: bySite[$0] ?? [])
        })
    }
}
