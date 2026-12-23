import CraCore
import Foundation
import Testing

struct ViaHomeTests {
    @Test func centredWithOrWithoutSidebar() {
        for (left, right, x) in [(5, 5, 893), (190, 5, 985.5)] as [(CGFloat, CGFloat, CGFloat)] {
            let size = CGSize(width: 2560 - left - right, height: 1358)
            let frame = RiseLayout.viaFrame(size: size, windowMidY: 705 - 47)
            #expect(frame.offsetBy(dx: left, dy: 47) == CGRect(x: x, y: 606, width: 774, height: 112))
        }
    }

    @Test func shortPaneKeepsButtonsAndDropsSites() {
        let size = CGSize(width: 320, height: 175)
        let frame = RiseLayout.viaFrame(size: size, windowMidY: 90)
        #expect(frame.maxY == 167)
        #expect(frame.minX == 14)
        #expect(RiseLayout.siteFrames(cardWidth: size.width, cardHeight: size.height, count: 3, restingBar: frame).isEmpty)
    }

    @Test func toolbarOffsetDoesNotMoveCard() {
        for inset in [0, 5, 47] as [CGFloat] {
            let size = CGSize(width: 1210, height: 875 - inset)
            let frame = RiseLayout.viaFrame(size: size, windowMidY: 440 - inset)
            let tiles = RiseLayout.siteFrames(cardWidth: size.width, cardHeight: size.height, count: 2, restingBar: frame)
            #expect(frame.minY + inset == 341)
            #expect(tiles.first?.minY == frame.maxY + RiseLayout.barToSites)
        }
    }
}
