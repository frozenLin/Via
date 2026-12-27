import Testing
import CraCore

struct ViaAppIconTests {
    @Test func galleryUsesTheFourSelectedDesignsAndDefaultsToGlacier() {
        #expect(ViaAppIcon.options.map(\.name) == ["Porcelain", "Brushed Silver", "Glacier", "Deep Sea"])
        #expect(ViaAppIcon.options.map(\.chineseName) == ["瓷白", "拉丝银", "冰蓝缎银", "深海镜银"])
        #expect(ViaAppIcon.options.allSatisfy { $0.artwork == .image })
        #expect(ViaAppIcon.defaultID == "via-blue")
        #expect(ViaAppIcon.option(ViaAppIcon.defaultID)?.name == "Glacier")
    }

    @Test func uniquePresetsPreserveLegacyChoices() {
        let ids = ViaAppIcon.all.map(\.id)
        #expect(Set(ids).count == ids.count)
        #expect(Set(ids).isDisjoint(with: AppIconComposition.ids))
        #expect(ViaAppIcon.classic.map(\.id) == ["via-auto", "via-sand", "via-midnight", "via-jade",
                                                "via-violet", "via-amber", "via-coral"])
        #expect(ViaAppIcon.all.filter { $0.artwork == .automatic }.map(\.id) == [ViaAppIcon.automaticID])
        #expect(ViaAppIcon.all.allSatisfy { !$0.name.isEmpty && !$0.chineseName.isEmpty && $0.name != $0.chineseName })
    }

    @Test func automaticUsesDifferentImagesWithoutChangingThePreference() {
        let halves = AppIconComposition.halves(of: ViaAppIcon.automaticID)
        #expect(halves?.light == "via-sand")
        #expect(halves?.dark == "via-midnight")
        let pictures = ViaAppIcon.all.filter { $0.artwork != .automatic }.map(\.id)
        for dark in [false, true] {
            for preset in ViaAppIcon.all {
                let shown = AppIconComposition.shown(preset.id, systemIsDark: dark)
                #expect(pictures.contains(shown))
                let dock = AppIconBundle.plugInIcon(picked: preset.id, defaultID: ViaAppIcon.defaultID, systemIsDark: dark)
                #expect(dock == (preset.id == ViaAppIcon.defaultID ? nil : shown))
            }
        }
    }

    @Test func restoringDefaultUsesBundleWithoutChangingFinderMetadata() {
        let id = ViaAppIcon.defaultID
        for major in [14, 15, 26] {
            #expect(AppIconBundle.tilePictureName(for: id, defaultID: id, macOSMajor: major) == id)
            #expect(AppIconBundle.previewName(for: id, defaultID: id, macOSMajor: major) == id)
        }
        #expect(AppIconBundle.dockImage(picked: id, defaultID: id, bundleIconStale: false) == nil)
        #expect(AppIconBundle.change(bundleHasFinderIcon: false) == .none)
        #expect(AppIconBundle.plugInIcon(picked: "segments", defaultID: id, systemIsDark: false) == "segments")
    }
}
