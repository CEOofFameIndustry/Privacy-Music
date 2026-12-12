import Foundation

enum PhonePolicy {
    static var offline: Bool { UserDefaults.standard.bool(forKey: "phone.offline") }
    static var energySaving: Bool {
        let process = ProcessInfo.processInfo
        return UserDefaults.standard.bool(forKey: "phone.eco") || process.isLowPowerModeEnabled ||
            process.thermalState == .serious || process.thermalState == .critical
    }
    static var canPrepare: Bool {
        !offline && !UserDefaults.standard.bool(forKey: "phone.official") && !energySaving && UserDefaults.standard.object(forKey: "phone.preheat") as? Bool != false
    }
}
