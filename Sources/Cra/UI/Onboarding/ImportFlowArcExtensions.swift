import Foundation

extension ExtensionImporter {
    /// Via reads preferences only after opt-in. Avoid opening arbitrary unpacked folders
    /// or following manifest-provided paths for icons and translated labels.
    static func arcExtensions(inUserData root: URL, profiles: Set<String>, read: (URL) -> Data?) -> [ImportableExtension] {
        extensions(inUserData: root.resolvingSymlinksInPath(), limitedTo: profiles) { dir in
            guard dir.resolvingSymlinksInPath().path == dir.path else { return [] }
            return settings(inProfile: dir, read: read).compactMap { id, value in
                guard let entry = value as? [String: Any], entry["state"] as? Int != 0,
                      (entry["disable_reasons"] as? [Any] ?? []).isEmpty,
                      let folder = WebStoreInstalls.storeInstallDirectory(settings: entry, extensionID: id, profileDirectory: dir),
                      folder.resolvingSymlinksInPath().path == folder.path,
                      let data = read(folder.appendingPathComponent("manifest.json")),
                      let manifest = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                      manifest["theme"] == nil, manifest["app"] == nil,
                      let key = manifest["key"] as? String,
                      WebStoreInstalls.isWebStoreCopy(folder: id, extensionID: ExtensionStore.chromiumID(key: key, folder: folder),
                                                      updateURL: manifest["update_url"] as? String) else { return nil }
                let cached = entry["manifest"] as? [String: Any]
                let name = cached?["name"] as? String ?? manifest["name"] as? String ?? id
                return ImportableExtension(id: id, name: name, version: manifest["version"] as? String ?? "",
                                           folder: folder, isEnabled: true, icon: nil)
            }
        }
    }
}
