import Foundation

public enum ViaPerformanceMode: String, Codable, Sendable, CaseIterable {
    case performance, balanced, saver
}

/// Store the user's choices, never the transient state of the Mac's battery.
struct ViaPerformancePreferences: Codable, Equatable {
    var mode: ViaPerformanceMode = .balanced
    var adaptivePower = true
    var sleepOverride: TabSleepThreshold?

    init(legacy: TabSleepThreshold) {
        // Four hours was the default in every old file. Future explicit four-hour choices are unambiguous.
        sleepOverride = legacy == .fourHours ? nil : legacy
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        mode = (try? c.decode(ViaPerformanceMode.self, forKey: .mode)) ?? .balanced
        adaptivePower = (try? c.decode(Bool.self, forKey: .adaptivePower)) ?? true
        sleepOverride = try? c.decode(TabSleepThreshold.self, forKey: .sleepOverride)
    }
}

public extension AppSettings {
    private var performancePreferences: ViaPerformancePreferences {
        get { viaPerformance ?? ViaPerformancePreferences(legacy: tabSleepAfter) }
        set { viaPerformance = newValue }
    }

    var viaPerformanceMode: ViaPerformanceMode {
        get { performancePreferences.mode }
        set { performancePreferences.mode = newValue }
    }

    var viaAdaptivePower: Bool {
        get { performancePreferences.adaptivePower }
        set { performancePreferences.adaptivePower = newValue }
    }

    /// nil follows the mode. The independent tabSleepTimerEnabled switch still gates the timer.
    var viaSleepOverride: TabSleepThreshold? {
        get { performancePreferences.sleepOverride }
        set { performancePreferences.sleepOverride = newValue }
    }

    func viaPolicy(onBattery: Bool, lowPower: Bool) -> ViaPerformancePolicy {
        let prefs = performancePreferences
        let adaptive = prefs.mode == .balanced && prefs.adaptivePower
        return ViaPerformancePolicy(mode: adaptive && lowPower ? .saver : prefs.mode,
                                    battery: adaptive && onBattery, override: prefs.sleepOverride)
    }
}

public struct ViaPerformancePolicy: Equatable {
    public let mode: ViaPerformanceMode
    public let freezeAfter: TimeInterval
    public let protectedRecent: Int
    public let sleepAfter: TabSleepThreshold
    public let timer: TabSleepPolicy

    fileprivate init(mode: ViaPerformanceMode, battery: Bool, override: TabSleepThreshold?) {
        self.mode = mode
        let threshold: TabSleepThreshold
        switch mode {
        case .performance: (freezeAfter, threshold, protectedRecent) = (30 * 60, .fourHours, 10)
        case .balanced: (freezeAfter, threshold, protectedRecent) = ((battery ? 3 : 5) * 60, .oneHour, 5)
        case .saver: (freezeAfter, threshold, protectedRecent) = (60, .fifteenMinutes, 2)
        }
        sleepAfter = override ?? threshold
        // Mode presets protect recent tabs even with short timeouts. An explicit timeout retains Cra's semantics.
        timer = override.map(TabSleepPolicy.timer)
            ?? TabSleepPolicy(hiddenFor: threshold.seconds, limit: TabSleepPolicy.timerLimit)
    }
}
