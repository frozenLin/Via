import AppKit
import CraEngine
import ImageIO
import Observation
import UniformTypeIdentifiers

/// One visible page per window. Only an explicit confirmation writes a local account badge.
@MainActor
final class ViaProfilePortrait {
    @Observable final class Changes { var revision = 0 }
    private static let changes = Changes()
    private var lastChange = -1
    private var folder: String?
    private var refreshed: TimeInterval = 0
    private var photo: NSImage?
    private var localPhoto = false
    private var color: NSColor?
    private var icon: NSImage?
    private var pagePhotos: [String: NSImage] = [:]
    private weak var page: TabRuntime?
    private var revision: UInt = 0
    private var generation = 0
    private(set) var identity: ViaGoogleIdentity?

    func image(for profile: UUID?, directory name: String, ring: NSColor) -> NSImage? {
        let now = ProcessInfo.processInfo.systemUptime
        let change = Self.changes.revision
        if folder != name || now - refreshed > 15 || lastChange != change {
            folder = name
            refreshed = now
            if lastChange != change { pagePhotos.removeAll() }
            lastChange = change
            icon = nil
            identity = Self.bound(profile)
            let local = Self.read(AppPaths.viaPortrait(profile)) ?? identity?.picture.flatMap(Self.decode)
                ?? (identity == nil ? Self.googlePhoto(name) : nil)
            localPhoto = local != nil || identity != nil
            photo = local ?? identity.map(Self.initial) ?? pagePhotos[name]
        }
        guard let photo else { return nil }
        if color != ring || icon == nil {
            color = ring
            icon = Self.badge(photo, ring: ring)
        }
        return icon
    }

    private static func initial(_ item: ViaGoogleIdentity) -> NSImage {
        let letter = String(item.label.prefix(1)).uppercased() as NSString
        return NSImage(size: NSSize(width: 22, height: 22), flipped: false) { rect in
            let style: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 14, weight: .semibold),
                                                       .foregroundColor: NSColor.white]
            NSColor(srgbRed: 0.16, green: 0.28, blue: 0.4, alpha: 1).setFill()
            rect.fill()
            let size = letter.size(withAttributes: style)
            letter.draw(at: NSPoint(x: rect.midX - size.width / 2, y: rect.midY - size.height / 2), withAttributes: style)
            return true
        }
    }

    static func badge(_ photo: NSImage, ring: NSColor) -> NSImage {
        NSImage(size: NSSize(width: 22, height: 22), flipped: false) { rect in
            ring.setFill()
            NSBezierPath(ovalIn: rect).fill()
            let face = rect.insetBy(dx: 1.5, dy: 1.5)
            NSBezierPath(ovalIn: face).addClip()
            photo.draw(in: face)
            return true
        }
    }

    func invalidate() {
        stop()
        folder = nil
        pagePhotos.removeAll()
        Self.changes.revision &+= 1
    }

    func stop() {
        if page != nil { generation &+= 1; page = nil }
    }

    static func eligible(_ rt: TabRuntime?) -> Bool {
        guard let rt, !rt.discarded, !rt.browser.isIncognito, !rt.browser.isClosed,
              let url = URL(string: rt.browser.currentURL) else { return false }
        return ViaGoogleIdentity.permits(url)
    }

    /// Some Google apps finish the account switcher well after navigation ends.
    /// Retry only while the original page is visible. A menu request can refresh an SPA in place.
    func observe(_ rt: TabRuntime?, folder: String, current: @escaping () -> TabRuntime?,
                 refresh: @escaping () -> Void, pick: ((Data?, String?) -> Void)? = nil) {
        guard let rt, Self.eligible(rt) else { stop(); return }
        guard pick != nil || !localPhoto else { return }
        guard pick != nil || rt !== page || revision != rt.navigationRevision else { return }
        page = rt
        revision = rt.navigationRevision
        generation &+= 1
        let token = generation, url = rt.browser.currentURL
        func matches() -> Bool {
            token == generation && rt === page && rt === current() && revision == rt.navigationRevision
                && Self.eligible(rt) && rt.browser.currentURL == url
        }
        func valid() -> Bool { matches() && rt.pageWindow?.isVisible == true }
        let delays = pick == nil ? [0.3, 0.75, 1.8, 4.0] : [0.0, 0.4, 0.9]
        func attempt(_ index: Int) {
            guard index < delays.count else {
                if let pick { pick(nil, nil) }
                else if pagePhotos.removeValue(forKey: folder) != nil { self.folder = nil; refresh() }
                return
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + delays[index]) { [weak self] in
                guard self != nil, matches() else { return }
                guard rt.pageWindow?.isVisible == true else { attempt(index + 1); return }
                Self.locate(rt.browser, account: pick != nil) { spot in
                    guard valid() else { return }
                    guard let spot else { attempt(index + 1); return }
                    rt.browser.copyPicture(PagePicture.Copy(rect: spot.rect, pixels: .zero)) { image in
                        guard valid() else { return }
                        Self.locate(rt.browser, account: pick != nil) { next in
                            guard let self, valid() else { return }
                            guard next == spot, let image else { attempt(index + 1); return }
                            if let pick {
                                pick(NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]), spot.label)
                            } else {
                                self.pagePhotos[folder] = NSImage(cgImage: image, size: .zero)
                                self.folder = nil
                                refresh()
                            }
                        }
                    }
                }
            }
        }
        attempt(0)
    }

    private struct Spot: Equatable {
        let rect: CGRect
        let label: String?
        let imageKey: String
    }

    private static let script = #"""
    (() => {
      if (window !== top || document.visibilityState !== 'visible' || visualViewport.scale !== 1) return null;
      const candidates = [];
      for (const i of document.querySelectorAll('#gb img, #gb svg image, a[href^="https://accounts.google.com/SignOutOptions"] img, a[href^="https://accounts.google.com/SignOutOptions"] svg image')) {
        const link = i.closest('a[href^="https://accounts.google.com/SignOutOptions"], [data-ogsr-up], [aria-label][role="button"]');
        if (!link && !i.matches('#gb img.gbii')) continue;
        let u;
        try { u = new URL(i.currentSrc || i.src || i.href?.baseVal, location.href); } catch { continue; }
        const r = i.getBoundingClientRect();
        if (i instanceof HTMLImageElement && (!i.complete || !i.naturalWidth)) continue;
        if (u.protocol !== 'https:' || !/^lh[0-9]+\.googleusercontent\.com$/.test(u.host)
            || !/^\/(a-?|ogw)\//.test(u.pathname) || u.username || u.password
            || r.width < 20 || r.width > 72 || Math.abs(r.height-r.width) > 1
            || r.left < 0 || r.top < 0 || r.top >= 120 || r.right > innerWidth || r.bottom > innerHeight
            || !i.checkVisibility({opacityProperty:true,visibilityProperty:true})) continue;
        const topmost = document.elementFromPoint(r.x+r.width/2,r.y+r.height/2);
        if (topmost !== i && (!link || !link.contains(topmost))) continue;
        const text = WANT_ACCOUNT ? (link?.getAttribute('aria-label') || link?.title || i.alt || '') : '';
        const email = text.match(/[\w.+-]+@[\w.-]+\.[a-z]{2,}/ig) || [];
        if (email.length > 1) return null;
        candidates.push({x:r.x/innerWidth,y:r.y/innerHeight,w:r.width/innerWidth,h:r.height/innerHeight,
                         label:email[0] || '', key:String(Array.from(u.pathname).reduce((h,c) => (h*31+c.charCodeAt(0))|0,0))});
      }
      return candidates.length === 1 ? candidates[0] : null;
    })()
    """#

    private static func locate(_ browser: CraBrowser, account: Bool, completion: @escaping @MainActor (Spot?) -> Void) {
        let bounds = CGRect(origin: .zero, size: browser.copyablePictureSize)
        let expression = script.replacingOccurrences(of: "WANT_ACCOUNT", with: String(account))
        guard !bounds.isEmpty,
              let data = try? JSONSerialization.data(withJSONObject: ["expression": expression, "returnByValue": true]),
              let params = String(data: data, encoding: .utf8) else { completion(nil); return }
        browser.evaluate(inIsolatedWorld: PageScript.world, params: params) { result, _ in
            DispatchQueue.main.async {
                guard let value = PeekSource.value(result),
                      let x = value["x"] as? Double, let y = value["y"] as? Double,
                      let w = value["w"] as? Double, let h = value["h"] as? Double,
                      let key = value["key"] as? String, let label = value["label"] as? String else { completion(nil); return }
                let r = CGRect(x: x * bounds.width, y: y * bounds.height, width: w * bounds.width, height: h * bounds.height).integral
                guard bounds.contains(r), (12...96).contains(r.width), abs(r.width-r.height) <= 2 else { completion(nil); return }
                completion(Spot(rect: r, label: label.isEmpty ? nil : label, imageKey: key))
            }
        }
    }

    private static func bytes(_ url: URL, limit: Int) -> Data? {
        let fd = open(url.path, O_RDONLY | O_CLOEXEC | O_NOFOLLOW_ANY | O_NONBLOCK)
        guard fd >= 0 else { return nil }
        let file = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        defer { try? file.close() }
        var s = stat()
        guard fstat(fd, &s) == 0, s.st_mode & S_IFMT == S_IFREG, s.st_nlink == 1,
              s.st_uid == getuid(), s.st_size > 0, s.st_size <= limit else { return nil }
        return try? file.read(upToCount: Int(s.st_size))
    }

    private static func read(_ url: URL) -> NSImage? {
        bytes(url, limit: 1024 * 1024).flatMap(decode)
    }

    private static func decode(_ data: Data) -> NSImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              CGImageSourceGetType(source) == UTType.png.identifier as CFString,
              let face = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceThumbnailMaxPixelSize: SpaceIconImage.pixels
              ] as CFDictionary) else { return nil }
        return NSImage(cgImage: face, size: .zero)
    }

    static func bound(_ profile: UUID?) -> ViaGoogleIdentity? {
        _ = changes.revision
        return bytes(AppPaths.viaGoogleIdentity(profile), limit: 384 * 1024).flatMap(ViaGoogleIdentity.decode)
    }

    static func menuPhoto(_ id: UUID?) -> NSImage? {
        _ = changes.revision
        return read(AppPaths.viaPortrait(id)) ?? bound(id).map { $0.picture.flatMap(decode) ?? initial($0) }
    }

    private static func records(_ root: URL) -> [ViaGoogleIdentity.Source] {
        guard let data = bytes(root.appendingPathComponent("Local State"), limit: 4 * 1024 * 1024) else { return [] }
        return ViaGoogleIdentity.sources(data)
    }

    private static func picture(_ record: ViaGoogleIdentity.Source, in root: URL) -> Data? {
        guard record.hasPicture else { return nil }
        let file = root.appendingPathComponent(record.folder).appendingPathComponent(ViaGoogleIdentity.pictureName)
        guard let image = read(file)?.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return nil }
        return NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])
    }

    private static func googlePhoto(_ folder: String) -> NSImage? {
        let root = AppPaths.chromiumCache
        guard let record = records(root).first(where: { $0.folder == folder }) else { return nil }
        return picture(record, in: root).flatMap(decode)
    }

    /// Source metadata is read only after the user picks a browser. Never open its keychain or session databases.
    func importAccount(from source: ImportSource, for id: UUID?, name: String, valid: () -> Bool) {
        guard ViaBuild.local, valid() else { return }
        let profiles = Self.records(source.dataDir).filter { $0.email != nil }
        guard !profiles.isEmpty else {
            Self.message("没有找到可导入的 Google 标识", "请在此 Profile 中打开已登录的 Google 页面，然后选择“使用当前 Google 账号…”。")
            return
        }
        let choice = NSAlert()
        choice.messageText = "从 " + source.name + " 选择 Google 账号"
        choice.informativeText = "从本机资料列出可用账号，只保存你确认的标识和头像。不会迁移网站登录、密码或 Cookie。"
        let picker = NSPopUpButton(frame: NSRect(x: 0, y: 0, width: 310, height: 26))
        for (index, item) in profiles.enumerated() {
            picker.menu?.addItem(withTitle: (item.email ?? "") + " · " + String(index + 1), action: nil, keyEquivalent: "")
        }
        picker.selectItem(at: 0)
        choice.accessoryView = picker
        choice.addButton(withTitle: "继续")
        choice.addButton(withTitle: "取消")
        guard choice.runModal() == .alertFirstButtonReturn, valid(), profiles.indices.contains(picker.indexOfSelectedItem) else { return }
        let record = profiles[picker.indexOfSelectedItem]
        guard Self.records(source.dataDir).contains(record) else { return }
        confirm(picture: Self.picture(record, in: source.dataDir), label: record.email, for: id, name: name, valid: valid)
    }

    static func message(_ title: String, _ details: String) {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = details
        alert.runModal()
    }

    func confirm(picture: Data?, label: String?, for id: UUID?, name: String, valid: () -> Bool) {
        guard valid() else { return }
        guard picture != nil || label != nil else {
            Self.message("未识别到唯一的 Google 头像", "请在此空间的新标签中打开 Google，选择账号并等待头像出现。也可以选择本机头像。")
            return
        }
        let alert = NSAlert()
        alert.messageText = "为「" + name + "」设置主 Google 账号标识？"
        alert.informativeText = "请核对当前账号。标识和头像仅保存在这台 Mac，供使用此 Profile 的所有空间显示。此操作不切换网站登录，也不启用 Chrome 同步。"
        if let photo = picture.flatMap(Self.decode) { alert.icon = photo }
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 310, height: 24))
        field.placeholderString = "输入便于识别的账号名称"
        field.stringValue = label ?? ""
        alert.accessoryView = field
        alert.addButton(withTitle: "保存到此 Profile")
        alert.addButton(withTitle: "取消")
        guard alert.runModal() == .alertFirstButtonReturn, valid() else { return }
        guard let item = ViaGoogleIdentity(label: field.stringValue, picture: picture) else {
            Self.message("未保存账号标识", "请输入简短、非空的账号名称。")
            return
        }
        do {
            try JSONEncoder().encode(item).write(to: AppPaths.viaGoogleIdentity(id), options: .atomic)
            if picture != nil { _ = unlink(AppPaths.viaPortrait(id).path) }
            invalidate()
        } catch { Self.message("未保存账号标识", "请检查本机资料目录的写入权限。") }
    }

    static func choose(for id: UUID?, valid: () -> Bool) {
        let panel = NSOpenPanel()
        panel.message = "为这个 Profile 选择本机头像"
        panel.allowedContentTypes = [.png, .jpeg, .heic]
        guard panel.runModal() == .OK, let url = panel.url, valid() else { return }
        guard let data = SpaceIconImage.normalized(from: url) else { NSSound.beep(); return }
        do { try data.write(to: AppPaths.viaPortrait(id), options: .atomic) }
        catch { NSSound.beep() }
    }
}
