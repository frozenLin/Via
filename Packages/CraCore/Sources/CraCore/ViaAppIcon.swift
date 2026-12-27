/// Shared by the build-time renderer, the settings pane and the Dock selection rules.
public struct ViaAppIcon: Identifiable, Sendable {
    public enum Artwork: Equatable, Sendable {
        case image, tint(UInt32), automatic
    }

    public let id: String
    public let name: String
    public let chineseName: String
    public let artwork: Artwork

    // Keep the existing bundle ID for saved defaults and the standalone Dock plug-in.
    public static let defaultID = "via-blue"
    public static let automaticID = "via-auto"
    public static let options = [
        ViaAppIcon(id: "via-porcelain", name: "Porcelain", chineseName: "瓷白", artwork: .image),
        ViaAppIcon(id: "via-aluminium", name: "Brushed Silver", chineseName: "拉丝银", artwork: .image),
        ViaAppIcon(id: defaultID, name: "Glacier", chineseName: "冰蓝缎银", artwork: .image),
        ViaAppIcon(id: "via-mirror", name: "Deep Sea", chineseName: "深海镜银", artwork: .image),
    ]

    // The old Auto pick still resolves to Pearl or Midnight in both the app and the Dock.
    public static let classic = [
        ViaAppIcon(id: automaticID, name: "Auto", chineseName: "自动", artwork: .automatic),
        ViaAppIcon(id: "via-sand", name: "Pearl", chineseName: "珍珠", artwork: .tint(0xE4ECF5)),
        ViaAppIcon(id: "via-midnight", name: "Midnight", chineseName: "墨黑", artwork: .tint(0x1E1E1E)),
        ViaAppIcon(id: "via-jade", name: "Jade", chineseName: "翡翠", artwork: .tint(0x008B5C)),
        ViaAppIcon(id: "via-violet", name: "Violet", chineseName: "紫罗兰", artwork: .tint(0x625DA5)),
        ViaAppIcon(id: "via-amber", name: "Amber", chineseName: "琥珀", artwork: .tint(0xC98400)),
        ViaAppIcon(id: "via-coral", name: "Coral", chineseName: "珊瑚", artwork: .tint(0xCB4955)),
    ]

    public static let all = options + classic
    public static func option(_ id: String) -> ViaAppIcon? { all.first { $0.id == id } }
}
