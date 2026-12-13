import Foundation
import Network

/// A single monitor for the process. The playback actor and the image cache
/// only read a small locked snapshot. No network identifiers are collected.
final class PhoneResources: @unchecked Sendable {
    static let shared = PhoneResources()
    static let changed = Notification.Name("PhoneResourcesChanged")
    private let paths = NWPathMonitor()
    private let lock = NSLock()
    private var constrained = false
    private var background = false
    var limited: Bool { lock.withLock { constrained || background } }
    var inactive: Bool { lock.withLock { background } }

    private init() {
        paths.pathUpdateHandler = { [weak self] path in
            self?.update(constrained: path.isConstrained || path.status == .unsatisfied)
        }
        paths.start(queue: DispatchQueue(label: "music.path", qos: .utility))
    }

    func update(constrained: Bool? = nil, background: Bool? = nil) {
        let changed = lock.withLock {
            let old = (self.constrained, self.background)
            if let constrained { self.constrained = constrained }
            if let background { self.background = background }
            return old != (self.constrained, self.background)
        }
        if changed {
            DispatchQueue.main.async { NotificationCenter.default.post(name: Self.changed, object: nil) }
        }
    }
}

enum PhonePolicy {
    static var offline: Bool { UserDefaults.standard.bool(forKey: "phone.offline") }
    static func limited(state: ProcessInfo.ThermalState, forced: Bool, low: Bool) -> Bool {
        forced || low || state != .nominal
    }

    static var energySaving: Bool {
        let process = ProcessInfo.processInfo
        return PhoneResources.shared.limited || limited(state: process.thermalState, forced: UserDefaults.standard.bool(forKey: "phone.eco"),
                       low: process.isLowPowerModeEnabled)
    }
    static var deferExtras: Bool {
        let state = ProcessInfo.processInfo.thermalState
        return PhoneResources.shared.inactive || state == .serious || state == .critical
    }
    static var canPrepare: Bool {
        !offline && !UserDefaults.standard.bool(forKey: "phone.official") && !energySaving && UserDefaults.standard.object(forKey: "phone.preheat") as? Bool != false
    }
}
