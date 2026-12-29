import SwiftUI

struct ImportFlowView: View {
    @Bindable var model: ImportFlowModel
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let c = ImportColors(dark: scheme == .dark)
        Group {
            if let intro = model.intro {
                // The first launch's intro over the cover (#1877): the cover's words wait under it and come in as the
                // intro's mark lands in the cover's own mark's place.
                TimelineView(.animation) { context in
                    let frame = intro.frame(at: context.date)
                    ZStack(alignment: .topLeading) {
                        c.background
                        flow(c)
                            .environment(\.coverReveal, frame.cover)
                            .disabled(frame.cover.button < 1)
                        FirstLaunchIntroView(player: intro, frame: frame, c: c)
                    }
                }
            } else {
                flow(c)
            }
        }
        .frame(width: ImportWindowController.size.width, height: ImportWindowController.size.height)
        .ignoresSafeArea()
        // Back from System Settings with Full Disk Access on: read the picked browser again.
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            model.recheckFullDiskAccess()
        }
    }

    private func flow(_ c: ImportColors) -> some View {
        ZStack(alignment: .topLeading) {
            c.background
            if model.step == .outro {
                // Dia's RebrandOutroView fills the window: logo, then the welcome line.
                OutroStep(model: model, c: c)
                    .transition(.opacity)
            } else {
                ImportArtPanel(model: model, colors: c)
                    .frame(width: ImportWindowController.size.width - ImportMetrics.artX, height: ImportWindowController.size.height)
                    .offset(x: ImportMetrics.artX)
                    .transition(.opacity)
                Group {
                    switch model.step {
                    case .cover: CoverStep(model: model, c: c)
                    case .defaultBrowser: DefaultBrowserStep(model: model, c: c)
                    case .privacy: PrivacyStep(model: model, c: c)
                    case .source: SourceStep(model: model, c: c)
                    case .safariExport, .passwordsFile: ExportedFileStep(model: model, c: c)
                    case .unlock: UnlockStep(model: model, c: c)
                    case .spaces: SpacesStep(model: model, c: c)
                    case .extensions: ExtensionsStep(model: model, c: c)
                    case .progress: ProgressStep(model: model, c: c)
                    case .credentialsResult: CredentialsResultStep(model: model, c: c)
                    case .pinnedTabs: PinnedTabsStep(model: model, c: c)
                    case .personalization: PersonalizationStep(model: model, c: c)
                    case .outro: EmptyView()
                    }
                }
                .frame(width: ImportMetrics.columnWidth + 2, height: ImportWindowController.size.height, alignment: .topLeading)
                .offset(x: ImportMetrics.inset)
                .id(model.step)
                .transition(.asymmetric(insertion: .opacity.combined(with: .offset(x: model.forward ? 16 : -16)),
                                        removal: .opacity.combined(with: .offset(x: model.forward ? -16 : 16))))
            }
            if !model.firstRun && (model.step != .progress || model.finished) {
                CloseButton(c: c) { model.onClose() }
                    .offset(x: 887, y: 16)
            }
        }
        .frame(width: ImportWindowController.size.width, height: ImportWindowController.size.height)
    }
}

// MARK: - Steps

struct StepHeader: View {
    let title: String
    let subtitle: String
    let c: ImportColors
    var body: some View {
        // Dia sets these in Exposure; New York is the closest face macOS ships.
        Text(title)
            .font(.system(size: 29, weight: .regular, design: .serif))
            .tracking(-0.6)
            .foregroundStyle(c.title)
            .lineLimit(1)
            .frame(width: ImportMetrics.columnWidth, height: 36, alignment: .leading)
            .offset(y: ImportMetrics.titleTop)
        Text(subtitle)
            .font(.system(size: 15))
            .lineSpacing(2.5)
            .foregroundStyle(c.body)
            .frame(width: 431, height: 46, alignment: .topLeading)
            .offset(y: ImportMetrics.subtitleTop)
    }
}

/// Dia's NewDefaultBrowserView: its DefaultBrowserCheckboxRows (title and subtitle over the rebrand row background)
/// under a two-line title, without Dia's Add to Dock row, which restarted the Dock (#1962).
private struct DefaultBrowserStep: View {
    @Bindable var model: ImportFlowModel
    let c: ImportColors
    var body: some View {
        let system = model.system
        ZStack(alignment: .topLeading) {
            Text(L10n.tr("Fast, secure, and packed with all your browser essentials"))
                .font(.system(size: 29, weight: .regular, design: .serif))
                .tracking(-0.6)
                .foregroundStyle(c.title)
                .lineLimit(2)
                .lineSpacing(1)
                .frame(width: ImportMetrics.columnWidth, alignment: .topLeading)
                .offset(y: ImportMetrics.titleTop)
            VStack(alignment: .leading, spacing: 8) {
                SelectableRow(c: c, checked: system.isDefaultBrowser || model.setAsDefault, disabled: system.isDefaultBrowser,
                              toggle: { model.setAsDefault.toggle() }) {
                    RowTitle(title: L10n.tr("Set Via as default browser"),
                             caption: system.isDefaultBrowser ? L10n.tr("Via already opens your links") : L10n.tr("Open links and web pages in Via by default"), c: c)
                }
                SelectableRow(c: c, checked: model.launchAtLogin.isOn(current: system.launchesAtLogin),
                              toggle: { model.launchAtLogin.toggle(current: system.launchesAtLogin) }) {
                    RowTitle(title: L10n.tr("Open Via at login"), caption: L10n.tr("Automatically open Via when you sign in"), c: c)
                }
            }
            .frame(width: ImportMetrics.columnWidth)
            .offset(y: ImportMetrics.listTop)
            if let err = model.systemError {
                Text(err).font(.system(size: 12)).foregroundStyle(.red.opacity(0.8))
                    .frame(width: ImportMetrics.columnWidth, alignment: .leading)
                    .offset(y: ImportMetrics.buttonTop - 28)
            }
            HStack(spacing: 6) {
                SecondaryButton(title: L10n.tr("Skip"), c: c) { model.continueFromDefaultBrowser(applying: false) }
                    .frame(width: 146)
                PrimaryButton(title: system.isPromptingDefault ? L10n.tr("Confirm in the macOS dialog") : L10n.tr("Continue"),
                              c: c, enabled: !model.applyingSystemOptions, width: 290) { model.continueFromDefaultBrowser() }
            }
            .frame(width: ImportMetrics.columnWidth + 2)
            .offset(x: -1, y: ImportMetrics.buttonTop)
        }
    }
}

private struct SourceStep: View {
    let model: ImportFlowModel
    let c: ImportColors
    var body: some View {
        ZStack(alignment: .topLeading) {
            StepHeader(title: L10n.tr("Import now to get connected"),
                       subtitle: ViaBuild.enabled ? L10n.via("Choose spaces and bookmarks to import.\nPasswords and sign-ins stay in the other browser.",
                                                             "选择要导入的空间和书签。Via 不导入密码或登录状态。")
                           : L10n.tr("Import once and stay in your flow. Your spaces, tabs, folders and extensions come with you."), c: c)
            let cols = [GridItem(.fixed(ImportMetrics.card.width), spacing: ImportMetrics.gap),
                        GridItem(.fixed(ImportMetrics.card.width))]
            // Three rows of cards fit, and a fourth shows its top past the soft edge, so the list reads as one that
            // scrolls (#1917).
            ImportList(bottom: 8, rise: ImportMetrics.sourceListRise) {
                LazyVGrid(columns: cols, alignment: .leading, spacing: ImportMetrics.gap) {
                    ForEach(model.listedSources) { s in
                        BrowserCard(source: s, model: model, c: c)
                    }
                }
            }
            if model.needsFullDiskAccess, let name = model.source?.rawValue {
                Text(L10n.tr("macOS keeps \(name)'s data from other apps. Turn on Via in Full Disk Access, then come back here. If Via is already on, quit and reopen Via."))
                    .font(.system(size: 12)).foregroundStyle(c.body)
                    .frame(width: ImportMetrics.columnWidth, alignment: .leading)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(width: ImportMetrics.columnWidth, height: 44, alignment: .bottomLeading)
                    .offset(y: ImportMetrics.buttonTop - 52)
            } else if let err = model.loadError {
                Text(err).font(.system(size: 12)).foregroundStyle(.red.opacity(0.8))
                    .offset(y: ImportMetrics.buttonTop - 28)
            }
            // A browser macOS keeps from Cra turns Continue into the way to Full Disk Access.
            let title = model.needsFullDiskAccess ? L10n.tr("Open Full Disk Access") : L10n.tr("Continue")
            let enabled = model.needsFullDiskAccess || model.canContinueFromSource
            let action = { model.needsFullDiskAccess ? model.openFullDiskAccessSettings() : model.continueFromSource() }
            if model.firstRun {
                // Dia's onboarding offers "skip the importing process" beside Continue.
                HStack(spacing: 6) {
                    SecondaryButton(title: L10n.tr("Skip"), c: c) { model.skipImport() }.frame(width: 146)
                    PrimaryButton(title: title, c: c, enabled: enabled, width: 290, action: action)
                }
                .frame(width: ImportMetrics.columnWidth + 2)
                .offset(x: -1, y: ImportMetrics.buttonTop)
            } else {
                PrimaryButton(title: title, c: c, enabled: enabled, action: action)
                    .offset(x: -1, y: ImportMetrics.buttonTop)
            }
        }
    }
}

private struct ImportLogins: View {
    @Bindable var model: ImportFlowModel
    let c: ImportColors

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            Toggle(L10n.via("Choose profiles for sign-ins", "选择 Via 登录环境"), isOn: $model.usesLoginChoices)
                .toggleStyle(.switch).controlSize(.small)
            if model.usesLoginChoices, let plan = model.selectedPlan {
                let accounts = model.googleAccounts
                Text(model.viaDia
                    ? L10n.via("With an existing profile, favorites go into a Favorites folder in the new space. The favorites bar stays unchanged.",
                               "共享已有 Profile 时，收藏放在新空间的 Favorites 文件夹中，不改原收藏栏。")
                    : L10n.via("Import only spaces and tabs. Spaces from the same profile share sign-ins. Favorites, history, archives, settings and extensions stay behind.",
                               "仅导入空间和标签。同一来源 Profile 的空间共用登录。跳过收藏、历史、归档、设置和扩展。"))
                    .font(.system(size: 12)).foregroundStyle(c.caption).fixedSize(horizontal: false, vertical: true)
                if !accounts.isEmpty {
                    Text(L10n.via("Choosing a Google shortcut creates a separate profile. The shortcut opens sites in the account’s original profile.",
                                  "选择 Google 入口会新建独立 Profile。使用该入口时，网站在账号原来的 Profile 中打开。"))
                        .font(.caption).foregroundStyle(c.caption).fixedSize(horizontal: false, vertical: true)
                }
                let targets = model.localLogins
                let sources = plan.loginSources
                let names = ViaSpaceMenu.labels(sources.map(\.name))
                ForEach(Array(sources.enumerated()), id: \.element.folder) { index, source in
                    HStack {
                        Text(names[index]).lineLimit(1).truncationMode(.middle)
                        Spacer(minLength: 4)
                        Picker(names[index], selection: Binding(
                            get: { model.loginChoices[source.folder] ?? .fresh },
                            set: { model.loginChoices[source.folder] = $0 }
                        )) {
                            Text(L10n.via("New separate profile", "新建独立 Profile")).tag(ViaImportLogin.fresh)
                            if !accounts.isEmpty {
                                Divider()
                                ForEach(accounts) { account in
                                    Text(L10n.via("Google shortcut", "Google 入口") + " · " + account.title).tag(ViaImportLogin.google(account.id))
                                }
                            }
                            Divider()
                            ForEach(targets, id: \.id) { target in
                                Text(L10n.via("Share all sign-ins", "共享全部网站登录") + " · " + target.label).tag(ViaImportLogin.existing(target.id))
                            }
                        }
                        .labelsHidden().frame(maxWidth: 254)
                    }
                }
                if !model.hasAnythingSelected {
                    Text(L10n.via("Choose a different Via profile for each source.", "请核对账号入口。不同来源不能共享同一个已有 Profile。"))
                        .font(.caption).foregroundStyle(c.caption)
                }
            } else {
                Text(L10n.via("Choose a local Google shortcut for a new profile or reuse all website sign-ins from an existing profile.",
                              "为新 Profile 选择本机 Google 入口，或沿用已有 Profile 的全部网站登录。"))
                    .font(.system(size: 12)).foregroundStyle(c.caption).fixedSize(horizontal: false, vertical: true)
            }
        }
        .font(.system(size: 13, weight: .medium)).foregroundStyle(c.body).padding(.vertical, 5)
    }
}

private struct SpacesStep: View {
    @Bindable var model: ImportFlowModel
    let c: ImportColors

    private var subtitle: String {
        if model.viaDia {
            return L10n.via("All spaces are added. You can delete numbered copies.\nNew profiles start signed out by default.",
                             "每次都新增全部空间，同名空间会自动编号。\n默认使用独立 Profile，不迁移登录。可稍后删除重复空间。")
        }
        if model.usesLoginChoices {
            return L10n.via("Only existing profiles keep their sign-ins.\nVia won’t copy passwords or cookies from other browsers.",
                             "已有 Profile 能沿用其当前登录。新 Profile 需自行登录。\n不会从其他浏览器复制网站登录、密码或 Cookie。")
        }
        if model.viaArc {
            return L10n.via("Back up Via first. Passwords and cookies stay in Arc.\nNo automatic undo for history or extension imports.",
                             "只读本机 Arc。请先备份 Via。密码和 Cookie 不导入。\n设置、历史与扩展默认关闭。历史与扩展无法自动撤销。")
        }
        if model.usesBookmarksFile { return L10n.tr("Your bookmarks come over as one space, with their folders.") }
        if ViaBuild.enabled { return L10n.via("Import tabs and folders from the selected spaces into Via.", "将所选空间的标签和文件夹导入 Via。") }
        return L10n.tr("We'll import your \(model.source?.rawValue ?? "Arc") spaces, tabs, and folders to Via.")
    }

    private var primaryTitle: String {
        if model.viaDia { return L10n.via("Import All Spaces", "导入全部空间") }
        if model.usesLoginChoices { return L10n.via("Import Only Spaces and Tabs", "仅导入空间和标签") }
        guard model.viaArc else { return L10n.tr("Continue") }
        return model.includeArcExtensions ? L10n.via("Choose Extensions", "下一步，选择扩展") : L10n.via("Import Selection", "导入所选内容")
    }

    var body: some View {
        let plan = model.plan
        let selection = model.viaArc ? model.selectedPlan : nil
        let archiveCount = selection?.archive.count ?? plan?.archive.count ?? 0
        let offersArchive = archiveCount > 0 || (selection?.archiveSkipped.isEmpty == false)
        ZStack(alignment: .topLeading) {
            BackLink(c: c) { model.go(model.viaDia ? .safariExport : .source) }
            StepHeader(title: model.viaDia ? L10n.via("Import all Dia spaces", "确认导入全部 Dia 空间")
                           : model.viaArc ? L10n.via("Choose Arc spaces to import", "选择要导入的 Arc 空间") : L10n.tr("Select spaces to import"),
                       subtitle: subtitle, c: c)
            if let summary = model.diaSummary {
                Text(summary).font(.system(size: 12, weight: .medium)).foregroundStyle(c.body)
                    .lineLimit(1).minimumScaleFactor(0.78)
                    .frame(width: ImportMetrics.columnWidth, alignment: .leading)
                    .offset(y: ImportMetrics.listTop - 20)
            }
            if let selection {
                let counts = selection.report(includeArchive: model.includeArchive)
                Text([L10n.plural("%lld spaces", selection.spaces.count), L10n.plural("%lld tabs", counts[.tabs].copied),
                      L10n.plural("%lld favorites", counts[.favorites].copied),
                      L10n.via("\(counts[.archive].copied) archived", "\(counts[.archive].copied) 归档"),
                      L10n.via("\(counts.skippedCount) skipped", "\(counts.skippedCount) 跳过")].joined(separator: " · "))
                    .font(.system(size: 12, weight: .medium)).foregroundStyle(c.body)
                    .lineLimit(1).minimumScaleFactor(0.8)
                    .frame(width: ImportMetrics.columnWidth, alignment: .leading)
                    .offset(y: ImportMetrics.listTop - 28)
            }
            ImportList {
                VStack(alignment: .leading, spacing: 8) {
                    if model.offersLoginChoices { ImportLogins(model: model, c: c) }
                    if model.viaArc && !model.usesLoginChoices {
                        Text(L10n.via("Rows show source counts. Shared favorites count once in the total.", "收藏随空间导入，共享列表只计一次。各行显示来源数量。"))
                            .font(.system(size: 12)).foregroundStyle(c.caption)
                    }
                    ForEach(Array((plan?.spaces ?? []).enumerated()), id: \.offset) { i, sp in
                        SelectableRow(c: c, checked: model.selectedSpaces.contains(i), disabled: model.viaDia,
                                      onHover: { if $0 { model.previewSpace = i } },
                                      toggle: { model.toggleSpace(i) }) {
                            // An Icon-tab glyph (Arc, Ardia, Yab) shows as its symbol, else the emoji.
                            Group {
                                if let symbol = sp.displayedIcon.symbol { SpaceSymbolImage(name: symbol, size: 15).foregroundStyle(c.body) }
                                else { Text(sp.displayedIcon.emoji).font(.system(size: 18)) }
                            }
                            .frame(width: 24)
                            let caption = model.arcSpaceDetails.indices.contains(i) ? model.arcSpaceDetails[i] : L10n.plural("%lld tabs", sp.itemCount)
                            let showProfile = model.usesLoginChoices && !model.viaDia && sp.loginSource.name != sp.title
                            RowTitle(title: sp.title, caption: showProfile ? sp.loginSource.name : caption, c: c)
                        }
                    }
                    if !model.usesLoginChoices, let plan = selection ?? plan, !plan.favorites.isEmpty || offersArchive || !plan.settings.isEmpty || model.offersHistory {
                        Text(model.viaArc ? L10n.via("Other import options", "其他导入选项") : L10n.tr("Also bring over"))
                            .font(.system(size: 12, weight: .medium)).foregroundStyle(c.caption)
                            .padding(.top, 8).padding(.leading, 2)
                        if model.offersHistory {
                            SelectableRow(c: c, checked: model.includeHistory, toggle: { model.includeHistory.toggle() }) {
                                RowSymbol(name: "clock", c: c)
                                RowTitle(title: L10n.via("Browsing history", "浏览历史"),
                                         caption: L10n.via("Import history in the background, including other spaces in each selected profile.",
                                                           "后台导入所选 Profile 的网页历史，含同一 Profile 的其他空间。"), c: c, captionLines: 2)
                            }
                        }
                        if model.viaArc && !model.selectedSpaces.isEmpty {
                            SelectableRow(c: c, checked: model.includeArcExtensions, toggle: { model.includeArcExtensions.toggle() }) {
                                RowSymbol(name: "puzzlepiece.extension.fill", c: c)
                                RowTitle(title: L10n.via("Choose extensions", "选择扩展"),
                                         caption: L10n.via("Review enabled store extensions for the selected profiles.", "下一步只读取所选 Profile 已启用的商店扩展。"), c: c)
                            }
                        }
                        if !plan.favorites.isEmpty {
                            SelectableRow(c: c, checked: model.includeFavorites, toggle: { model.includeFavorites.toggle() }) {
                                RowSymbol(name: "star.fill", c: c)
                                RowTitle(title: L10n.tr("Favorites"), caption: L10n.tr("\(plan.favorites.count) in your current space"), c: c)
                            }
                        }
                        if offersArchive {
                            SelectableRow(c: c, checked: model.includeArchive, toggle: { model.includeArchive.toggle() }) {
                                RowSymbol(name: "archivebox.fill", c: c)
                                RowTitle(title: model.viaArc ? L10n.via("Archived tabs", "已归档的标签") : L10n.tr("Archived Tabs"),
                                         caption: model.viaArc ? L10n.via("\(archiveCount) total. Partial imports use the selected spaces only.", "共 \(archiveCount) 条。部分选择时仅含可归属所选空间的归档。")
                                            : L10n.tr("\(archiveCount) tabs"), c: c, captionLines: 2)
                            }
                        }
                        if !plan.settings.isEmpty {
                            SelectableRow(c: c, checked: model.includeSettings, toggle: { model.includeSettings.toggle() }) {
                                RowSymbol(name: "gearshape.fill", c: c)
                                RowTitle(title: model.viaArc ? L10n.via("Browser settings", "浏览器设置") : L10n.tr("Settings"),
                                         caption: model.viaArc ? L10n.via("May change auto-archive, the sidebar and link handling.", "可能改变 Via 的自动归档、侧栏和链接打开规则。")
                                            : plan.settings.linkRoutes.isEmpty ? L10n.tr("Auto-archive, sidebar width and toolbar") : L10n.tr("Auto-archive, toolbar and Air Traffic Control"), c: c)
                            }
                        }
                    }
                }
            }
            PrimaryButton(title: primaryTitle, c: c, enabled: model.hasAnythingSelected) { model.continueFromSpaces() }
                .offset(x: -1, y: ImportMetrics.buttonTop)
        }
    }
}

private struct ExtensionsStep: View {
    let model: ImportFlowModel
    let c: ImportColors

    private var primaryTitle: String {
        if model.viaArc {
            let count = model.selectedExtensions.count
            return L10n.via(count == 0 ? "Import Selection" : "Import with \(L10n.plural("%lld extensions", count))", "导入所选内容及 \(count) 个扩展")
        }
        return model.selectedExtensions.isEmpty ? L10n.tr("Continue") : L10n.plural("Import %lld Extensions", model.selectedExtensions.count)
    }

    var body: some View {
        ZStack(alignment: .topLeading) {
            BackLink(c: c) { model.go(.spaces) }
            StepHeader(title: model.viaArc ? L10n.via("Choose extensions", "选择扩展") : L10n.tr("Import your extensions"),
                       subtitle: model.viaArc ? L10n.via("Choose trusted extensions. They may update online.\nSettings, sign-ins and pinned states stay in Arc.",
                                                        "扩展在对应 Profile 和共享容器中运行，可能联网更新。\n仅选择可信扩展。扩展设置、登录和固定状态不会导入。")
                           : L10n.tr("Pick your essentials. You can always add more extensions later as you settle in with Via."), c: c)
            ImportList {
                VStack(alignment: .leading, spacing: 8) {
                    if model.viaArc && model.extensions.isEmpty {
                        Text(L10n.via("No eligible store extensions found. Go back to check your spaces or continue without extensions.",
                                      "没有读到可导入的商店扩展。可以返回检查所选空间，或不含扩展继续导入。"))
                            .font(.system(size: 14)).foregroundStyle(c.body)
                    }
                    ForEach(model.extensions) { e in
                        let installed = ExtensionStore.isInstalled(id: e.id)
                        // Arc keeps extensions per profile: say which profiles it goes to (#131).
                        let profiles = model.profileNames(of: e).map { " · " + $0.joined(separator: ", ") } ?? ""
                        SelectableRow(c: c, checked: model.selectedExtensions.contains(e.id), disabled: model.viaArc && installed,
                                      toggle: { model.toggleExtension(e.id) }) {
                            ExtensionIcon(image: e.icon, size: 24, c: c)
                            RowTitle(title: e.name,
                                     caption: installed ? (model.viaArc ? L10n.via("Via will keep the installed version.", "Via 中已有此扩展，将保留现有版本。") : L10n.tr("Already in Via · \(e.version)"))
                                        : (e.isEnabled ? e.version + profiles : L10n.tr("Turned off in \(model.source?.rawValue ?? "Arc")")),
                                     c: c)
                        }
                    }
                }
            }
            HStack(spacing: 6) {
                SecondaryButton(title: model.viaArc ? L10n.via("Skip Extensions", "不含扩展导入") : L10n.tr("Skip"), c: c) { model.startImport(withExtensions: false) }
                    .frame(width: 146)
                PrimaryButton(title: primaryTitle, c: c, enabled: !model.viaArc || !model.selectedExtensions.isEmpty,
                              width: 290) { model.startImport(withExtensions: true) }
            }
            .frame(width: ImportMetrics.columnWidth + 2)
            .offset(x: -1, y: ImportMetrics.buttonTop)
        }
    }
}

private struct ProgressStep: View {
    let model: ImportFlowModel
    let c: ImportColors

    private var title: String {
        if model.viaDia {
            if !model.finished { return L10n.via("Importing Dia workspace", "正在导入 Dia 工作区") }
            return model.failures.isEmpty ? L10n.via("Dia workspace imported", "Dia 工作区已导入") : L10n.via("Dia import incomplete", "Dia 导入未完成")
        }
        if model.viaArc {
            if !model.finished { return L10n.via("Importing from Arc", "正在从 Arc 导入") }
            return model.arcOutcome == nil ? L10n.via("Arc import failed", "Arc 导入失败") : L10n.via("Arc import report", "Arc 导入报告")
        }
        let name = model.source?.importLabel ?? "Arc"
        return model.finished ? L10n.tr("Imported from \(name)") : L10n.tr("Importing from \(name)")
    }

    private var subtitle: String {
        if model.viaDia, model.finished, model.failures.isEmpty, let summary = model.diaSummary { return summary }
        if model.viaArc {
            return model.finished ? model.arcOutcome ?? L10n.via("Couldn’t save this import.", "未能保存此次导入。")
                                  : L10n.via("Processing the selected local data…", "正在处理所选本机数据…")
        }
        return model.finished ? (model.failures.isEmpty ? L10n.tr("Everything is in place.") : L10n.tr("Some import steps failed:")) : L10n.tr("Hold on while we fetch your data")
    }

    var body: some View {
        ZStack(alignment: .topLeading) {
            Text(title)
                .font(.system(size: 29, weight: .regular, design: .serif))
                .tracking(-0.6)
                .foregroundStyle(c.title)
                .frame(width: ImportMetrics.columnWidth, height: 36, alignment: .leading)
                .offset(y: ImportMetrics.titleTop)
            HStack(spacing: 8) {
                if !model.finished { ProgressView().controlSize(.small) }
                Text(subtitle)
                    .font(.system(size: 15)).foregroundStyle(model.finished ? c.body : c.loading)
                    .lineLimit(1).minimumScaleFactor(0.8)
            }
            .frame(width: ImportMetrics.columnWidth, height: 22, alignment: .leading)
            .offset(y: ImportMetrics.subtitleTop)
            if model.finished, model.arcOutcome != nil, !model.usesLoginChoices {
                let skipped = model.categories.reduce(0) { $0 + ($1.report?.skipped.count ?? 0) }
                Text(L10n.via("Includes existing items. Shared favorites count once.", "下方按来源统计，含已存在项。共享收藏按列表去重。")
                     + (skipped > 0 ? L10n.via(" \(skipped) skipped. Click › to view.", "跳过 \(skipped) 项，点 › 查看。") : ""))
                    .font(.system(size: 12)).foregroundStyle(c.caption).lineLimit(1).minimumScaleFactor(0.8)
                    .offset(y: ImportMetrics.subtitleTop + 25)
            }
            // Up to eight tiles: a fourth row only fits above the notes and the button when the
            // tiles are shorter.
            let compact = model.categories.count > 6
            let gap: CGFloat = compact ? 8 : ImportMetrics.gap
            let cols = [GridItem(.fixed(ImportMetrics.card.width), spacing: ImportMetrics.gap),
                        GridItem(.fixed(ImportMetrics.card.width))]
            VStack(alignment: .leading, spacing: 12) {
                LazyVGrid(columns: cols, alignment: .leading, spacing: gap) {
                    ForEach(model.categories) { CategoryTile(category: $0, c: c, height: compact ? 52 : 64) }
                }
                // The notes follow the grid, so they never run into the tiles.
                if model.finished {
                    VStack(alignment: .leading, spacing: 4) {
                        ForEach(model.failures, id: \.self) { Text($0).lineLimit(2) }
                        if let status = model.loginStatus { Text(status) }
                        if !model.usesLoginChoices && model.arcOutcome != nil && model.includeHistory {
                            Text(L10n.via("History imports in the background. This report excludes it.", "已请求后台导入历史。此报告不含历史处理结果。"))
                        }
                        if model.importedExtensionCount > 0 {
                            Text(model.viaArc ? L10n.via("Restart Via to load the selected extensions.", "重启 Via 后加载所选扩展。")
                                              : L10n.tr("Via restarts once to load your extensions. Their settings and sign-ins stay in \(model.source?.rawValue ?? "Arc")."))
                        } else if model.credentialsStaged {
                            Text(L10n.tr("Via restarts once to bring in your passwords and sign-ins."))
                        }
                    }
                    .font(.system(size: 12)).foregroundStyle(c.caption)
                    .fixedSize(horizontal: false, vertical: true)
                }
            }
            .frame(width: ImportMetrics.columnWidth, alignment: .topLeading)
            .offset(y: ImportMetrics.listTop - 8)
            PrimaryButton(title: model.needsRelaunch && !model.firstRun && !model.credentialsAttempted ? L10n.tr("Restart Via") : L10n.tr("Continue"),
                          c: c, enabled: model.finished) { model.continueFromProgress() }
                .offset(x: -1, y: ImportMetrics.buttonTop)
        }
    }
}

// MARK: - Controls

private extension ImportSource {
    var importLabel: String { kind == .bookmarksFile ? L10n.via("Bookmarks File", "书签文件") : name }
}

/// Dia's ImportBrowserItemView: logo, name, radio; the selected card shows how
/// many spaces will come over, which opens the space picker.
private struct BrowserCard: View {
    let source: ImportSource
    let model: ImportFlowModel
    let c: ImportColors
    @State private var hover = false

    /// The picked browser only: asking means reading inside its folder, which waits for the pick (#757).
    private var blocked: Bool { model.source == source && model.needsFullDiskAccess }
    /// The bookmarks .html of any browser (#928): no browser's name, so its tile says what it takes.
    private var isBookmarksFile: Bool { source.kind == .bookmarksFile }

    var body: some View {
        let selected = model.source == source
        // Listed but not on this Mac (or nothing to bring over): shown dimmed, not pickable.
        let available = model.sources.contains(source)
        let unavailableReason = available ? "" : source.isInstalled ? L10n.tr("Nothing to import") : L10n.tr("Not on this Mac")
        let shape = RoundedRectangle(cornerRadius: 22, style: .continuous)
        ZStack(alignment: .topLeading) {
            shape.fill(hover && available ? c.cardHover : .clear)
            shape.strokeBorder(selected ? c.cardBorderSelected : c.cardBorder, lineWidth: 0.5)
            Image(nsImage: source.icon)
                .resizable().interpolation(.high)
                .frame(width: 52, height: 52)
                .saturation(available ? 1 : 0.2)
                .opacity(available ? 1 : 0.45)
                .offset(x: 19, y: 14)
            VStack(alignment: .leading, spacing: 2) {
                // One line, a little smaller if it must: 80 pt beside the dot broke "Bookmarks File" mid-word, and
                // "Bookmarks" alone ran into the dot (#928).
                Text(isBookmarksFile ? L10n.tr("Bookmarks") : source.rawValue).font(.system(size: 16, weight: .medium)).foregroundStyle(c.title)
                    .lineLimit(1).minimumScaleFactor(0.85)
                    .frame(maxWidth: isBookmarksFile ? 72 : nil, alignment: .leading)
                    .opacity(available ? 1 : 0.45)
                if isBookmarksFile && available {
                    Text(L10n.tr("An HTML file")).font(.system(size: 11)).foregroundStyle(c.caption).lineLimit(1)
                } else if !available {
                    Text(unavailableReason)
                        .font(.system(size: 11)).foregroundStyle(c.caption).lineLimit(1)
                } else if blocked {
                    Text(L10n.tr("Needs Full Disk Access")).font(.system(size: 11)).foregroundStyle(c.body)
                        .lineLimit(2).fixedSize(horizontal: false, vertical: true)
                } else if selected, let plan = model.plan, !plan.spaces.isEmpty {
                    Button { model.continueFromSource() } label: {
                        Text(L10n.tr("\(model.selectedSpaces.count) of \(plan.spaces.count) spaces"))
                            .font(.system(size: 11)).foregroundStyle(c.body).underline(hover)
                    }
                    .buttonStyle(.plain)
                    .transition(.opacity)
                }
            }
            .frame(width: available ? 80 : 120, height: ImportMetrics.card.height, alignment: .leading)
            .offset(x: 82)
            if available {
                RadioDot(on: selected, c: c)
                    .offset(x: 161.5, y: 28)
            }
        }
        .frame(width: ImportMetrics.card.width, height: ImportMetrics.card.height)
        .contentShape(shape)
        .onHover { hover = $0 }
        .onTapGesture { withAnimation(.easeOut(duration: 0.18)) { model.select(source) } }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(available ? source.importLabel : "\(source.importLabel), \(unavailableReason)")
        .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
        .accessibilityAction { withAnimation(.easeOut(duration: 0.18)) { model.select(source) } }
    }
}

/// 24 pt ring (1.5 pt); selected adds a 17.5 pt disc.
struct RadioDot: View {
    let on: Bool
    let c: ImportColors
    var body: some View {
        ZStack {
            Circle().strokeBorder(on ? c.ink.opacity(0.98) : c.radioRing, lineWidth: 1.5)
            if on { Circle().fill(c.ink.opacity(0.98)).frame(width: 17.5, height: 17.5).transition(.scale.combined(with: .opacity)) }
        }
        .frame(width: 24, height: 24)
    }
}

/// Dia's rebrand_checkbox: 18 pt rounded square, filled with a tick when on.
struct CheckBox: View {
    let on: Bool
    let c: ImportColors
    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 5, style: .continuous)
        ZStack {
            if on {
                shape.fill(c.ink.opacity(0.9))
                Image(systemName: "checkmark").font(.system(size: 10, weight: .bold)).foregroundStyle(c.background)
            } else {
                shape.strokeBorder(c.ink.opacity(0.3), lineWidth: 1.5)
            }
        }
        .frame(width: 18, height: 18)
    }
}

/// Dia's ImportSelectableCheckBox / SpaceCheckboxView row.
struct SelectableRow<Content: View>: View {
    let c: ImportColors
    let checked: Bool
    /// Already true on this Mac: shown ticked, not changeable.
    var disabled = false
    var onHover: (Bool) -> Void = { _ in }
    let toggle: () -> Void
    @ViewBuilder let content: () -> Content
    @State private var hover = false

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 14, style: .continuous)
        HStack(spacing: 12) {
            content()
            Spacer(minLength: 8)
            CheckBox(on: checked, c: c).opacity(disabled ? 0.45 : 1)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 7)
        .frame(minHeight: 52)
        .background(shape.fill(hover && !disabled ? c.rowFillHover : c.rowFill))
        .overlay(shape.strokeBorder(c.rowBorder, lineWidth: 0.5))
        .contentShape(shape)
        .onHover { hover = $0; onHover($0) }
        .onTapGesture { if !disabled { withAnimation(.easeOut(duration: 0.15)) { toggle() } } }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(checked ? [.isButton, .isSelected] : .isButton)
        .accessibilityAction { if !disabled { withAnimation(.easeOut(duration: 0.15)) { toggle() } } }
    }
}

struct RowTitle: View {
    let title: String
    let caption: String
    let c: ImportColors
    /// More than one for a caption that has to be read whole, however long its translation is.
    var captionLines = 1
    var body: some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(title).font(.system(size: 14, weight: .medium)).foregroundStyle(c.title).lineLimit(1)
            Text(caption).font(.system(size: 12)).foregroundStyle(c.caption).lineLimit(captionLines)
        }
    }
}

struct RowSymbol: View {
    let name: String
    let c: ImportColors
    var body: some View {
        Image(systemName: name).font(.system(size: 14)).foregroundStyle(c.body).frame(width: 24)
    }
}

struct ExtensionIcon: View {
    let image: NSImage?
    let size: CGFloat
    let c: ImportColors
    var body: some View {
        if let image {
            Image(nsImage: image).resizable().interpolation(.high).aspectRatio(contentMode: .fit).frame(width: size, height: size)
        } else {
            Image(systemName: "puzzlepiece.extension.fill").font(.system(size: size * 0.6)).foregroundStyle(c.body).frame(width: size, height: size)
        }
    }
}

/// A progress tile; one with skipped items opens their list when clicked.
struct CategoryTile: View {
    let category: ImportCategory
    let c: ImportColors
    var height: CGFloat = 64
    @State private var hover = false
    @State private var showsSkipped = false

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 16, style: .continuous)
        let report = category.report.flatMap { $0.skipped.isEmpty ? nil : $0 }
        HStack(spacing: 12) {
            Image(systemName: category.symbol).font(.system(size: 15)).foregroundStyle(c.body).frame(width: 22)
            VStack(alignment: .leading, spacing: 1) {
                Text(category.title).font(.system(size: 14, weight: .medium)).foregroundStyle(c.title)
                if let report {
                    ViewThatFits(in: .horizontal) {
                        Text("\(category.detail) ›")
                        Text("\(report.shortSummary) ›")
                    }
                    .font(.system(size: 12)).foregroundStyle(c.caption).lineLimit(1).underline(hover)
                } else {
                    Text(category.detail).font(.system(size: 12)).foregroundStyle(c.caption).lineLimit(1)
                }
            }
            Spacer(minLength: 4)
            Group {
                switch category.state {
                case .waiting: Circle().strokeBorder(c.radioRing, lineWidth: 1.5).frame(width: 18, height: 18)
                case .working: ProgressView().controlSize(.small)
                case .done: Image(systemName: "checkmark.circle.fill").font(.system(size: 18)).foregroundStyle(c.ink.opacity(0.9))
                case .failed: Image(systemName: "exclamationmark.triangle.fill").font(.system(size: 15)).foregroundStyle(.orange)
                }
            }
            .frame(width: 22, height: 22)
            .transition(.scale.combined(with: .opacity))
        }
        .padding(.horizontal, 14)
        .frame(width: ImportMetrics.card.width, height: height)
        .background(shape.fill(hover && report != nil ? c.cardHover : .clear))
        .overlay(shape.strokeBorder(c.tileBorder, lineWidth: 1))
        .animation(.easeOut(duration: 0.2), value: category.state)
        .contentShape(shape)
        .onHover { hover = $0 }
        .onTapGesture { if report != nil { showsSkipped = true } }
        .modifier(OpensSkipped(on: report != nil) { showsSkipped = true })
        .popover(isPresented: $showsSkipped, arrowEdge: .bottom) {
            if let report { SkippedList(report: report, c: c) }
        }
    }
}

/// VoiceOver reads a tile with skipped items as one button that opens them; other tiles stay as they were.
private struct OpensSkipped: ViewModifier {
    let on: Bool
    let open: () -> Void
    func body(content: Content) -> some View {
        if on {
            content.accessibilityElement(children: .combine).accessibilityAddTraits(.isButton).accessibilityAction { open() }
        } else {
            content
        }
    }
}

/// Full-width primary button with Dia's return-key glyph.
struct PrimaryButton: View {
    let title: String
    let c: ImportColors
    let enabled: Bool
    var width: CGFloat = ImportMetrics.columnWidth + 2
    let action: () -> Void
    @State private var hover = false

    var body: some View {
        Button { if enabled { action() } } label: {
            HStack(spacing: 8) {
                Text(title).font(.system(size: 13, weight: .semibold))
                Image(systemName: "return").font(.system(size: 12, weight: .medium)).opacity(0.75)
            }
            .foregroundStyle(enabled ? c.primaryText : c.primaryTextDisabled)
            .frame(maxWidth: .infinity)
            .frame(height: ImportMetrics.buttonHeight)
            .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(hover && enabled ? c.primaryFillHover : c.primaryFill))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .keyboardShortcut(.defaultAction)
        .onHover { hover = $0 }
        .accessibilityLabel(title)
        .frame(width: width)
    }
}

struct SecondaryButton: View {
    let title: String
    let c: ImportColors
    let action: () -> Void
    @State private var hover = false

    var body: some View {
        Button(action: action) {
            Text(title).font(.system(size: 13, weight: .semibold)).foregroundStyle(c.body)
                .frame(maxWidth: .infinity)
                .frame(height: ImportMetrics.buttonHeight)
                .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(hover ? c.secondaryFillHover : c.secondaryFill))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 }
        .accessibilityLabel(title)
    }
}

struct BackLink: View {
    let c: ImportColors
    let action: () -> Void
    @State private var hover = false
    var body: some View {
        Button(action: action) {
            HStack(spacing: 4) {
                Image(systemName: "chevron.left").font(.system(size: 11, weight: .semibold))
                Text(L10n.tr("Back")).font(.system(size: 13, weight: .medium))
            }
            .foregroundStyle(hover ? c.title : c.body)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 }
        .offset(y: 22)
    }
}

private struct CloseButton: View {
    let c: ImportColors
    let action: () -> Void
    @State private var hover = false
    var body: some View {
        Button(action: action) {
            Image(systemName: "xmark").font(.system(size: 15, weight: .light))
                .foregroundStyle(c.dark ? .white.opacity(hover ? 0.95 : 0.7) : .black.opacity(hover ? 0.8 : 0.5))
                .shadow(color: .black.opacity(c.dark ? 0.3 : 0), radius: 2)
                .frame(width: 26, height: 22)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .keyboardShortcut(.cancelAction)
        .onHover { hover = $0 }
        .accessibilityLabel(L10n.tr("Close"))
    }
}
