import AppKit
import SwiftUI

extension MainWindowController {
    func showViaAppearance() {
        guard let window, !isStandalone, !store.isStandalone(space: focusedSpaceID) else { NSSound.beep(); return }
        if commandBar.isOpen { commandBar.close() }
        window.childWindows?.compactMap { $0 as? StyleEditorPanel }.forEach { $0.closeImmediately() }
        DialogPanel.present(over: window) { close in
            ViaAppearanceEditor(store: store, profile: focusedSpace.profileID, space: focusedSpace, close: close,
                                showAppIcons: { [weak self] in self?.app.showSettingsWindow(on: SettingsPlace(.appIcon)) })
        }
    }
}

@MainActor
struct ViaAppearanceEditor: View {
    private enum Scope: Hashable { case profile, space, inherit }
    let store: SidebarStore
    let profile: UUID?
    let space: Space?
    let close: () -> Void
    let showAppIcons: (() -> Void)?
    @State private var originalProfile: SpaceTheme
    @State private var scope: Scope
    @State private var profileDraft: ViaPalette
    @State private var spaceDraft: ViaPalette
    @State private var previewed = Set<UUID>()
    @State private var icon: SpaceIcon
    @State private var tinted: Bool
    @State private var pickingIcon = false

    init(store: SidebarStore, profile: UUID?, space: Space? = nil, close: @escaping () -> Void,
         showAppIcons: (() -> Void)? = nil) {
        self.store = store
        self.profile = profile
        self.space = space
        self.close = close
        self.showAppIcons = showAppIcons
        let original = store.viaProfileTheme(profile)
        _originalProfile = State(initialValue: original)
        _profileDraft = State(initialValue: ViaPalette(original.shown))
        _spaceDraft = State(initialValue: ViaPalette((space?.theme ?? original).shown))
        let detached = space.map { store.settings.viaAppearance?.isDetached($0.id) == true } ?? false
        _scope = State(initialValue: detached ? .space : .profile)
        _icon = State(initialValue: space?.displayedIcon ?? .none)
        _tinted = State(initialValue: space?.tintsIconImage ?? false)
    }

    private var draft: Binding<ViaPalette> { scope == .space ? $spaceDraft : $profileDraft }
    private var theme: SpaceTheme {
        let base = scope == .space ? space?.theme ?? originalProfile : originalProfile
        // Preserve Arc's auto light/dark variants and wide-gamut stops on an icon-only edit.
        if scope == .inherit || draft.wrappedValue == ViaPalette(base.shown) { return base }
        return draft.wrappedValue.theme
    }

    private var targets: Set<UUID> {
        let list = store.spaces(usingProfile: profile).filter { !store.isStandalone(space: $0.id) }
        return Set(list.filter {
            scope == .profile ? store.settings.viaAppearance?.isDetached($0.id) != true : $0.id == space?.id
        }.map(\.id))
    }

    private func preview() {
        let ids = targets
        for id in previewed.subtracting(ids) { store.endThemePreview(forSpace: id, keep: false) }
        for id in ids { store.previewTheme(theme, forSpace: id) }
        previewed = ids
    }

    private func finish(_ keep: Bool) {
        let saved = keep ? targets : []
        for id in previewed { store.endThemePreview(forSpace: id, keep: saved.contains(id)) }
        previewed.removeAll()
    }

    private func save() {
        guard profile == nil || store.profile(profile) != nil else { finish(false); close(); return }
        var prefs = store.settings.viaAppearance ?? ViaAppearancePreferences()
        if scope == .profile {
            prefs.set(theme, for: profile)
        } else if let space, store.space(space.id)?.profileID == profile {
            if scope == .inherit { prefs.reattach(space.id) }
            else { prefs.detach(space.id, from: profile, previous: originalProfile) }
        }
        // Editing only an icon must not replace an imported Space's own theme.
        if scope != .profile || profileDraft != ViaPalette(originalProfile.shown) { preview() }
        finish(true)
        store.settings.viaAppearance = prefs
        if let space, var latest = store.space(space.id), latest.profileID == profile,
           space.displayedIcon != icon || space.tintsIconImage != tinted {
            latest.displayedIcon = icon
            latest.iconImageTinted = icon.image != nil && tinted ? true : nil
            store.updateSpace(latest)
        }
        close()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 15) {
            HStack {
                Text(L10n.via("Appearance and Icons", "外观与图标")).font(.system(size: 17, weight: .semibold))
                Spacer()
                Text(store.profileName(profile)).foregroundStyle(.secondary).lineLimit(1)
            }
            if space != nil {
                Picker(L10n.via("Apply to", "范围"), selection: $scope) {
                    Text(L10n.via("Entire Profile", "整个 Profile")).tag(Scope.profile)
                    Text(L10n.via("This Space", "仅此 Space")).tag(Scope.space)
                    Text(L10n.via("Use Profile Theme", "恢复跟随")).tag(Scope.inherit)
                }.pickerStyle(.segmented).labelsHidden()
            }
            header
            if scope == .inherit {
                Text(L10n.via("Save to use this Profile’s theme in this Space.", "保存后，此 Space 将随 Profile 调色。")).foregroundStyle(.secondary)
            } else {
                ViaPaletteControls(draft: draft)
            }
            Divider()
            HStack {
                if let showAppIcons {
                    Button(L10n.via("Save and Choose App Icon…", "保存并选应用图标…")) { save(); showAppIcons() }.buttonStyle(.link)
                }
                Spacer()
                Button(L10n.tr("Cancel")) { finish(false); close() }.keyboardShortcut(.cancelAction)
                Button(L10n.tr("Save")) { save() }.buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction)
            }
        }
        .frame(width: 392)
        .padding(22)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        .onChange(of: scope) { _, _ in preview() }
        .onChange(of: theme) { _, _ in preview() }
        .onDisappear { finish(false) }
    }

    private var header: some View {
        let look = theme.shown
        let ink = look.isDark ? Color.white : .black
        return HStack {
            if let space {
                Button { pickingIcon.toggle() } label: {
                    HStack {
                        if let image = SpaceIconImage.glyph(for: previewSpace(space), points: 19) {
                            Image(nsImage: image)
                        } else { Text(icon.emoji.isEmpty ? "＋" : icon.emoji).font(.system(size: 19)) }
                        Text(space.title).lineLimit(1)
                        Image(systemName: "chevron.down").font(.caption)
                    }
                }
                .buttonStyle(.plain)
                .accessibilityLabel(L10n.via("Change Space Icon", "更换 Space 图标"))
                .popover(isPresented: $pickingIcon) {
                    SpaceIconPicker(current: icon.emoji, currentSymbol: icon.symbol, currentImage: icon.image,
                                    prefersSymbols: true, restoreEmoji: space.displayedIcon != space.icon ? space.emoji : nil,
                                    onPick: { choose(.emoji($0)) }, onPickSymbol: { choose(.symbol($0)) },
                                    onPickImage: { choose(.image($0)) }, currentImageTinted: tinted,
                                    onTintImage: { tinted = $0 }, onRemove: { choose(.none) })
                }
            } else { Text(store.profileName(profile)).lineLimit(1) }
            Spacer()
            Text(scope == .profile ? L10n.via("Spaces affected · \(targets.count)", "应用到 \(targets.count) 个 Space") : L10n.via("This Space", "当前 Space")).font(.caption)
        }
        .foregroundStyle(ink)
        .padding(16)
        .frame(height: 62)
        .background {
            LinearGradient(colors: look.palette.gradientColors, startPoint: .top, endPoint: .bottom)
                .overlay {
                    Image(nsImage: NoiseTexture.image(look.texture)).resizable(resizingMode: .tile)
                        .opacity(look.noise * NoiseTexture.strength(look.texture, isDark: look.isDark))
                        .blendMode(look.isDark ? (look.texture == .grain ? .hardLight : .screen) : .multiply)
                }
        }
        .clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
    }

    private func previewSpace(_ space: Space) -> Space {
        var value = space
        value.displayedIcon = icon
        value.iconImageTinted = tinted
        return value
    }

    private func choose(_ value: SpaceIcon) {
        icon = value
        tinted = value.image.map(SpaceIconImage.tintsByDefault) ?? false
        pickingIcon = false
    }
}

private struct ViaPaletteControls: View {
    @Binding var draft: ViaPalette
    @State private var expandedChip: Int?

    private func chip(_ index: Int) -> some View {
        let code = ViaPalette.chips[index]
        let selected = draft.chip == index
        let rgb = HexColor.components(code) ?? (r: 0, g: 0, b: 0)
        let fill = Color(.displayP3, red: rgb.r, green: rgb.g, blue: rgb.b)
        return Button {
            if selected { expandedChip = index }
            else {
                let stops = ViaPalette.swatches[index].colors
                draft.start = stops[0]
                draft.end = stops[1]
            }
        } label: {
            Circle().fill(fill).frame(width: 24, height: 24)
                .frame(width: 30, height: 30)
                .overlay(Circle().strokeBorder(Color.primary.opacity(selected ? 0.8 : 0), lineWidth: 1))
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(L10n.via("Swatch \(index + 1), \(code)", "色板 \(index + 1) \(code)"))
        .accessibilityAddTraits(selected ? .isSelected : [])
        .help(selected ? L10n.via("Adjust intensity", "调整颜色强度") : code)
        .popover(isPresented: Binding(get: { expandedChip == index }, set: { if !$0 { expandedChip = nil } })) {
            level(L10n.via("Intensity", "强度"), value: $draft.intensity).frame(width: 234).padding(14)
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 6) {
                ForEach(ViaPalette.chips.indices, id: \.self) { chip($0) }
                Spacer(minLength: 0)
                Button(L10n.tr("Reset")) { draft = ViaPalette(ViaPalette.reference) }
                    .buttonStyle(.link)
            }
            HStack {
                Text(L10n.via("Background", "底色"))
                Spacer()
                Picker(L10n.via("Background", "底色"), selection: $draft.flat) {
                    Text(L10n.via("Solid", "纯色")).tag(true)
                    Text(L10n.via("Gradient", "渐变")).tag(false)
                }.pickerStyle(.segmented).labelsHidden().frame(width: 168)
            }
            HStack {
                ViaColorField(title: draft.flat ? L10n.tr("Color") : L10n.via("Top", "顶部"), hex: $draft.start)
                Spacer()
                if !draft.flat { ViaColorField(title: L10n.via("Bottom", "底部"), hex: $draft.end) }
            }
            level(L10n.via("Intensity", "强度"), value: $draft.intensity)
            HStack {
                Text(L10n.via("Texture", "纹理"))
                Spacer()
                Picker(L10n.via("Texture", "纹理"), selection: $draft.texture) {
                    Text(L10n.via("Grain", "颗粒")).tag(ThemeOverlay.grain)
                    Text(L10n.via("Sand", "砂砾")).tag(ThemeOverlay.sand)
                    Text(L10n.via("Denim", "牛仔布")).tag(ThemeOverlay.denim)
                    Text(L10n.via("Tweed", "粗花呢")).tag(ThemeOverlay.tweed)
                }.labelsHidden().frame(width: 120).disabled(draft.noise == 0)
                Toggle(L10n.via("Arc texture", "Arc 质感"), isOn: Binding(get: { draft.noise > 0 }, set: { draft.noise = $0 ? 0.3 : 0 }))
                    .toggleStyle(.switch).controlSize(.small)
            }
            level(L10n.via("Roughness", "粗糙度"), value: $draft.noise)
        }
    }

    private func level(_ label: String, value: Binding<Double>) -> some View {
        HStack {
            Text(label).frame(width: 44, alignment: .leading)
            Slider(value: value, in: 0...1).accessibilityLabel(label)
            Text(value.wrappedValue.formatted(.percent.precision(.fractionLength(0))))
                .monospacedDigit().foregroundStyle(.secondary).frame(width: 42, alignment: .trailing)
        }
    }
}

private struct ViaColorField: View {
    let title: String
    @Binding var hex: String
    @State private var typed: String?
    @FocusState private var focused: Bool

    var body: some View {
        let color = Binding<Color>(get: { Color(hex: hex) }, set: { new in
            guard let rgb = NSColor(new).usingColorSpace(.sRGB) else { return }
            let components = [rgb.redComponent, rgb.greenComponent, rgb.blueComponent]
            hex = "#" + components.map { String(format: "%02X", Int(($0 * 255).rounded())) }.joined()
            typed = nil
        })
        HStack(spacing: 6) {
            Text(title)
            ColorPicker(title, selection: color, supportsOpacity: false).labelsHidden()
            TextField("#RRGGBB", text: Binding(get: { typed ?? hex }, set: { text in
                typed = text
                if let valid = ViaPalette.hex(text) { hex = valid }
            }))
            .focused($focused).font(.system(size: 12, design: .monospaced)).frame(width: 84)
            .foregroundStyle(typed.map { ViaPalette.hex($0) == nil } == true ? Color.red : .primary)
            .onChange(of: focused) { _, selected in if !selected { typed = nil } }
            .accessibilityLabel(L10n.via("\(title) color value", "\(title)色值"))
        }
    }
}
