/// Shared by the build-time renderer, the settings pane and the Dock selection rules.
/// Auto has no picture. Its light/dark IDs also follow the standalone Dock plug-in's naming convention.
public struct ViaAppIcon: Identifiable, Sendable {
    public let id: String
    public let name: String
    public let tint: UInt32?

    public static let defaultID = "via-blue"
    public static let automaticID = "via-auto"
    public static let options = [
        ViaAppIcon(id: defaultID, name: "海蓝", tint: 0x007FBC),
        ViaAppIcon(id: automaticID, name: "自动", tint: nil),
        ViaAppIcon(id: "via-sand", name: "珍珠", tint: 0xE4ECF5),
        ViaAppIcon(id: "via-midnight", name: "墨黑", tint: 0x1E1E1E),
        ViaAppIcon(id: "via-jade", name: "翡翠", tint: 0x008B5C),
        ViaAppIcon(id: "via-violet", name: "紫罗兰", tint: 0x625DA5),
        ViaAppIcon(id: "via-amber", name: "琥珀", tint: 0xC98400),
        ViaAppIcon(id: "via-coral", name: "珊瑚", tint: 0xCB4955),
    ]

    public static func option(_ id: String) -> ViaAppIcon? { options.first { $0.id == id } }
}
