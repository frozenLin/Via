import CraCore
import Foundation
import Testing

struct ViaPerformanceTests {
    private func read(_ json: String) throws -> AppSettings {
        try JSONDecoder().decode(AppSettings.self, from: Data(json.utf8))
    }

    private func roundTrip(_ settings: AppSettings) throws -> AppSettings {
        try JSONDecoder().decode(AppSettings.self, from: JSONEncoder().encode(settings))
    }

    @Test func legacyDefaultsAndPresets() throws {
        var s = try read(#"{"tabSleepAfter":"fourHours"}"#)
        #expect(s.tabSleepAfter == .fourHours && s.viaSleepOverride == nil)
        #expect(s.viaPerformanceMode == .balanced && s.viaAdaptivePower)
        let cases: [(ViaPerformanceMode, TimeInterval, TabSleepThreshold, Int)] = [
            (.performance, 1800, .fourHours, 10), (.balanced, 300, .oneHour, 5), (.saver, 60, .fifteenMinutes, 2)
        ]
        for (mode, delay, after, protected) in cases {
            s.viaPerformanceMode = mode
            let p = s.viaPolicy(onBattery: false, lowPower: false)
            #expect(p.mode == mode && p.freezeAfter == delay && p.sleepAfter == after)
            #expect(p.protectedRecent == protected)
            #expect(p.timer == TabSleepPolicy(hiddenFor: after.seconds, limit: TabSleepPolicy.timerLimit))
        }
    }

    @Test func powerChangesAreTemporaryAndRespectManualChoices() {
        var s = AppSettings()
        #expect(s.viaPolicy(onBattery: true, lowPower: false).freezeAfter == 180)
        let saving = s.viaPolicy(onBattery: true, lowPower: true)
        #expect(saving.mode == .saver && saving.protectedRecent == 2)
        #expect(s.viaPolicy(onBattery: false, lowPower: false).mode == .balanced)
        for mode in ViaPerformanceMode.allCases {
            s.viaPerformanceMode = mode
            if mode == .balanced { s.viaAdaptivePower = false }
            #expect(s.viaPolicy(onBattery: true, lowPower: true) == s.viaPolicy(onBattery: false, lowPower: false))
        }
    }

    @Test func legacyOverrideSurvivesModeChangesAndCanBeCleared() throws {
        var s = try read(#"{"tabSleepTimerEnabled":false,"tabSleepAfter":"twoHours"}"#)
        s.viaPerformanceMode = .saver
        s = try roundTrip(s)
        #expect(!s.tabSleepTimerEnabled && s.viaSleepOverride == .twoHours)
        #expect(s.viaPolicy(onBattery: true, lowPower: true).timer == .timer(.twoHours))
        s.viaSleepOverride = .fourHours
        s = try roundTrip(s)
        #expect(s.viaPolicy(onBattery: false, lowPower: false).sleepAfter == .fourHours)
        s.viaSleepOverride = nil
        s = try roundTrip(s)
        #expect(s.viaPolicy(onBattery: false, lowPower: false).sleepAfter == .fifteenMinutes)
        #expect(!s.tabSleepTimerEnabled && s.tabSleepAfter == .twoHours)
    }

    @Test func malformedPreferencesStayLocalAndDoNotResetOtherFields() throws {
        var s = try read(#"{"viaPerformance":{"mode":"unknown","adaptivePower":false,"sleepOverride":7},"tabSleepTimerEnabled":false}"#)
        #expect(s.viaPerformanceMode == .balanced && !s.viaAdaptivePower && s.viaSleepOverride == nil)
        #expect(!s.tabSleepTimerEnabled)
        s.viaPerformanceMode = .saver
        s.viaSleepOverride = .eightHours
        let remote = s.forSync()
        #expect(remote.viaPerformanceMode == .balanced && remote.viaAdaptivePower && remote.viaSleepOverride == nil)
        #expect(s.applyingSynced(remote).viaPerformanceMode == .saver)
        #expect(UsageStats.unreportedSettings.contains("viaPerformance"))
    }
}
