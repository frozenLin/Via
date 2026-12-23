import Testing
import CraCore

struct ViaAppIconTests {
    @Test func uniquePresetsPreserveLegacyChoices() {
        let ids = ViaAppIcon.options.map(\.id)
        #expect(Set(ids).count == ids.count)
        #expect(Set(ids).isDisjoint(with: AppIconComposition.ids))
        #expect(ids.first == ViaAppIcon.defaultID)
        #expect(ViaAppIcon.options.filter { $0.tint == nil }.map(\.id) == [ViaAppIcon.automaticID])
        #expect(ViaAppIcon.options.allSatisfy { !$0.name.isEmpty })
    }

    @Test func automaticUsesDifferentImagesWithoutChangingThePreference() {
        let halves = AppIconComposition.halves(of: ViaAppIcon.automaticID)
        #expect(halves?.light == "via-sand")
        #expect(halves?.dark == "via-midnight")
        let pictures = ViaAppIcon.options.filter { $0.tint != nil }.map(\.id)
        for dark in [false, true] {
            for preset in ViaAppIcon.options {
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
