import CraCore
import Foundation
import Testing

struct ViaGoogleIdentityTests {
    @Test func identityIsOnlyAConfirmedDisplayChoice() throws {
        let item = try #require(ViaGoogleIdentity(label: "  work  ", picture: Data([1, 2])))
        #expect(item.label == "work")
        #expect(ViaGoogleIdentity.decode(try JSONEncoder().encode(item)) == item)
        for label in ["", " ", "Two\nlines", "First\u{202E}Second", String(repeating: "x", count: 255)] {
            #expect(ViaGoogleIdentity(label: label, picture: nil) == nil)
        }
        #expect(ViaGoogleIdentity(label: "A", picture: Data(count: 262145)) == nil)
        #expect(ViaGoogleIdentity.decode(Data(#"{"label":" "}"#.utf8)) == nil)
    }

    @Test func sourceProfilesHaveNoExternalPaths() throws {
        let member = ["user_name": "work@example.test", "gaia_id": "sample",
                      "gaia_picture_file_name": ViaGoogleIdentity.pictureName]
        var wrongPhoto = member
        wrongPhoto["gaia_picture_file_name"] = "../other.png"
        let entries = ["Default": member, "Profile 2": wrongPhoto, "Profile 3": ["user_name": "local"],
                       "Profile 1/../other": member, "Guest Profile": member]
        let data = try JSONSerialization.data(withJSONObject: ["profile": ["info_cache": entries]])
        let rows = ViaGoogleIdentity.sources(data)
        #expect(rows.map(\.folder) == ["Default", "Profile 2"])
        #expect(rows.map(\.hasPicture) == [true, false])
        #expect(rows.first?.email == "work@example.test")
        #expect(ViaGoogleIdentity.sources(Data(repeating: 32, count: 4194305)).isEmpty)
    }

    @Test func origins() throws {
        #expect(ViaGoogleIdentity.permits(try #require(URL(string: "https://mail.google.com/mail/u/1/"))))
        var signed = try #require(URLComponents(string: "https://accounts.google.com"))
        signed.user = "sample"
        #expect(!ViaGoogleIdentity.permits(try #require(signed.url)))
        for address in ["http://mail.google.com", "https://docs.google.com.invalid", "https://mail.google.com:5001",
                        "https://sites.google.com"] {
            #expect(!ViaGoogleIdentity.permits(try #require(URL(string: address))))
        }
    }

    @Test func toolbarWidthAndNavigationGeometry() throws {
        #expect(ViaSidebarLayout.width(190, toolbar: false) == 222)
        #expect(ViaSidebarLayout.width(190, toolbar: true) == 190)
        #expect(ViaSidebarLayout.width(300, toolbar: false) == 300)
        #expect(ViaSidebarLayout.centres(width: 222, fullscreen: true) == [85, 123, 161, 199])
        #expect(ViaSidebarLayout.centres(width: 222, fullscreen: false) == [98, 127, 155, 184])
        for w in stride(from: 190.0, to: 262, by: 0.5) {
            #expect(ViaSidebarLayout.compact(width: w, navigation: true))
            let centres = ViaSidebarLayout.centres(width: w, fullscreen: false)
            try #require(centres.count == 4)
            #expect(centres[0] - 13 >= 74 && centres[3] + 14 <= w - 4)
            if w >= 222 {
                #expect(centres[0] - 13 >= 84 && centres[3] + 14 <= w - 24)
            }
            let gaps = zip(centres, centres.dropFirst()).map { $1 - $0 }
            #expect(gaps.min()! >= 28 && gaps.max()! <= 34 && gaps.max()! - gaps.min()! <= 1)
        }
        #expect(!ViaSidebarLayout.compact(width: 262, navigation: true))
    }
}
