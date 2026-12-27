import CraCore
import Foundation
import Observation

/// Use the same IOKit snapshot as window power saving. A policy read never queries the battery.
@MainActor @Observable
final class ViaPower {
    private static let shared = ViaPower()
    private var lowPower = ProcessInfo.processInfo.isLowPowerModeEnabled
    private let observers = ObserverBag()

    private init() {
        observers.observe(.NSProcessInfoPowerStateDidChange) { [weak self] _ in
            MainActor.assumeIsolated { self?.lowPower = ProcessInfo.processInfo.isLowPowerModeEnabled }
        }
    }

    static func policy(_ settings: AppSettings) -> ViaPerformancePolicy {
        let source = PowerSource.shared
        return settings.viaPolicy(onBattery: source.onBattery,
                                  lowPower: shared.lowPower || (source.onBattery && source.lowBattery))
    }
}
