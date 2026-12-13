import Foundation

enum PhonePolicy {
    static var offline: Bool { UserDefaults.standard.bool(forKey: "phone.offline") }
    static func limited(state: ProcessInfo.ThermalState, forced: Bool, low: Bool) -> Bool {
        forced || low || state != .nominal
    }

    static var energySaving: Bool {
        let process = ProcessInfo.processInfo
        return limited(state: process.thermalState, forced: UserDefaults.standard.bool(forKey: "phone.eco"),
                       low: process.isLowPowerModeEnabled)
    }
    static var canPrepare: Bool {
        !offline && !UserDefaults.standard.bool(forKey: "phone.official") && !energySaving && UserDefaults.standard.object(forKey: "phone.preheat") as? Bool != false
    }
}
