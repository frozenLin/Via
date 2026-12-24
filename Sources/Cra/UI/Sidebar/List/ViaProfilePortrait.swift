import AppKit
import CraEngine
import ImageIO
import UniformTypeIdentifiers

/// Keep photos out of sidebar.json, sync, and the agent's view of a Profile.
@MainActor
final class ViaProfilePortrait {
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

    func image(for profile: UUID?, directory name: String, ring: NSColor) -> NSImage? {
        let now = ProcessInfo.processInfo.systemUptime
        if folder != name || now - refreshed > 15 {
            folder = name
            refreshed = now
            icon = nil
            let local = Self.read(AppPaths.viaPortrait(profile)) ?? Self.googlePhoto(name)
            localPhoto = local != nil
            photo = local ?? pagePhotos[name]
        }
        guard let photo else { return nil }
        if color != ring || icon == nil {
            color = ring
            icon = NSImage(size: NSSize(width: 22, height: 22), flipped: false) { rect in
                ring.setFill()
                NSBezierPath(ovalIn: rect).fill()
                let face = rect.insetBy(dx: 1.5, dy: 1.5)
                NSBezierPath(ovalIn: face).addClip()
                photo.draw(in: face)
                return true
            }
        }
        return icon
    }

    func invalidate() { folder = nil }

    func stop() {
        if page != nil { generation &+= 1; page = nil }
    }

    /// Only the already rendered account button of a visible page. No requests,
    /// profile URLs, names or sign-in data leave the page. Never save these pixels.
    func observe(_ rt: TabRuntime?, folder: String, refresh: @escaping () -> Void) {
        guard !localPhoto, let rt, !rt.discarded, !rt.browser.isIncognito, !rt.browser.isClosed,
              let url = URL(string: rt.browser.currentURL), url.scheme == "https",
              url.port == nil || url.port == 443, let host = url.host,
              Self.hosts.contains(host) else { stop(); return }
        guard rt !== page || revision != rt.navigationRevision else { return }
        page = rt
        revision = rt.navigationRevision
        generation &+= 1
        let token = generation
        func valid() -> Bool {
            token == generation && rt === page && revision == rt.navigationRevision &&
                !rt.discarded && !rt.browser.isClosed && rt.browser.currentURL == url.absoluteString &&
                rt.pageWindow?.isVisible == true && rt.browser.copyablePictureSize != .zero
        }
        func finish(_ image: CGImage?) {
            guard valid() else { return }
            pagePhotos[folder] = image.map { NSImage(cgImage: $0, size: .zero) }
            invalidate()
            refresh()
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.65) {
            guard valid() else { return }
            Self.locate(rt.browser) { rect in
                guard valid() else { return }
                guard let rect else { finish(nil); return }
                rt.browser.copyPicture(PagePicture.Copy(rect: rect, pixels: .zero)) { image in
                    guard valid() else { return }
                    Self.locate(rt.browser) { next in finish(next == rect ? image : nil) }
                }
            }
        }
    }

    private static let hosts: Set<String> = [
        "www.google.com", "accounts.google.com", "myaccount.google.com", "mail.google.com",
        "calendar.google.com", "drive.google.com", "docs.google.com", "photos.google.com",
        "meet.google.com", "gemini.google.com"
    ]

    private static let script = #"""
    (() => {
      if (window !== top || document.visibilityState !== 'visible' || visualViewport.scale !== 1) return null;
      const candidates = [...document.querySelectorAll('#gb img.gbii, a[href^="https://accounts.google.com/SignOutOptions"] img')].filter(i => {
        const u = new URL(i.currentSrc || i.src, location.href), r = i.getBoundingClientRect();
        return i.complete && i.naturalWidth && u.protocol === 'https:' && /^lh[0-9]+\.googleusercontent\.com$/.test(u.host)
          && /^\/a-?\//.test(u.pathname) && r.width >= 20 && r.width <= 64 && r.height === r.width
          && r.left >= 0 && r.top >= 0 && r.top < 100 && r.right <= innerWidth && r.bottom <= innerHeight
          && document.elementFromPoint(r.x+r.width/2,r.y+r.height/2) === i;
      });
      if (candidates.length !== 1) return null;
      const r = candidates[0].getBoundingClientRect();
      return {x:r.x/innerWidth, y:r.y/innerHeight, w:r.width/innerWidth, h:r.height/innerHeight};
    })()
    """#

    private static func locate(_ browser: CraBrowser, completion: @escaping @MainActor (CGRect?) -> Void) {
        let bounds = CGRect(origin: .zero, size: browser.copyablePictureSize)
        guard let data = try? JSONSerialization.data(withJSONObject: ["expression": script, "returnByValue": true]),
              let params = String(data: data, encoding: .utf8) else { completion(nil); return }
        browser.evaluate(inIsolatedWorld: PageScript.world, params: params) { result, _ in
            DispatchQueue.main.async {
                guard let value = PeekSource.value(result) as? [String: Double],
                      let x = value["x"], let y = value["y"], let w = value["w"], let h = value["h"]
                else { completion(nil); return }
                let r = CGRect(x: x * bounds.width, y: y * bounds.height, width: w * bounds.width, height: h * bounds.height).integral
                completion(bounds.contains(r) && (12...96).contains(r.width) && abs(r.width-r.height) <= 2 ? r : nil)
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
        guard let data = bytes(url, limit: 1024 * 1024),
              let source = CGImageSourceCreateWithData(data as CFData, nil),
              CGImageSourceGetType(source) == UTType.png.identifier as CFString,
              let face = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceThumbnailMaxPixelSize: SpaceIconImage.pixels
              ] as CFDictionary) else { return nil }
        return NSImage(cgImage: face, size: .zero)
    }

    private static func googlePhoto(_ folder: String) -> NSImage? {
        let root = AppPaths.chromiumCache
        let file = "Google Profile Picture.png"
        guard let image = read(root.appendingPathComponent(folder).appendingPathComponent(file)),
              let data = bytes(root.appendingPathComponent("Local State"), limit: 4 * 1024 * 1024),
              let state = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let profiles = state["profile"] as? [String: Any],
              let index = profiles["info_cache"] as? [String: [String: Any]],
              let record = index[folder], record["gaia_picture_file_name"] as? String == file,
              let account = record["gaia_id"] as? String, !account.isEmpty else { return nil }
        return image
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
