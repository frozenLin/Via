import CraCore
import Testing

struct ViaLoadWatchTests {
    @Test func sustainedRendererOnly() {
        let busy = PerfProcessUsage(pid: 1, kind: .renderer, cpuPct: 20, footprintBytes: 1)
        let browser = PerfProcessUsage(pid: 2, kind: .browser, cpuPct: 90, footprintBytes: 1)
        var watch = ViaLoadWatch()
        for i in 0..<7 {
            let alert = watch.sample([busy, browser], at: Double(i * 5))
            #expect(alert == (i < 5 ? [] : [1]))
        }
        #expect(watch.sample([busy], at: 80).isEmpty)
        for i in 1...4 { _ = watch.sample([busy], at: 80 + Double(i * 5)) }
        #expect(watch.sample([], at: 105).isEmpty)
        #expect(watch.sample([busy], at: 110).isEmpty)
        var cool = busy
        cool.cpuPct = 19
        for i in 1...4 { _ = watch.sample([busy], at: 110 + Double(i * 5)) }
        #expect(watch.sample([cool], at: 135).isEmpty)
        #expect(watch.sample([busy], at: 140).isEmpty)
    }
}
