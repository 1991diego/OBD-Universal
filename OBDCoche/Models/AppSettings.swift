import Foundation
import Observation

@MainActor
@Observable
final class AppSettings {
    private let defaults = UserDefaults.standard
    var isDemoMode: Bool { didSet { defaults.set(isDemoMode, forKey: "isDemoMode") } }
    var refreshInterval: Double { didSet { defaults.set(refreshInterval, forKey: "refreshInterval") } }
    var showRPM: Bool { didSet { defaults.set(showRPM, forKey: "showRPM") } }
    var showSpeed: Bool { didSet { defaults.set(showSpeed, forKey: "showSpeed") } }
    var showTemperatures: Bool { didSet { defaults.set(showTemperatures, forKey: "showTemperatures") } }
    var showLoad: Bool { didSet { defaults.set(showLoad, forKey: "showLoad") } }
    var showThrottle: Bool { didSet { defaults.set(showThrottle, forKey: "showThrottle") } }
    var showIntakePressure: Bool { didSet { defaults.set(showIntakePressure, forKey: "showIntakePressure") } }
    var showFuel: Bool { didSet { defaults.set(showFuel, forKey: "showFuel") } }
    var showVoltage: Bool { didSet { defaults.set(showVoltage, forKey: "showVoltage") } }
    init() {
        isDemoMode = defaults.bool(forKey: "isDemoMode")
        refreshInterval = defaults.object(forKey: "refreshInterval") == nil ? 2.5 : defaults.double(forKey: "refreshInterval")
        showRPM = defaults.object(forKey: "showRPM") == nil || defaults.bool(forKey: "showRPM")
        showSpeed = defaults.object(forKey: "showSpeed") == nil || defaults.bool(forKey: "showSpeed")
        showTemperatures = defaults.object(forKey: "showTemperatures") == nil || defaults.bool(forKey: "showTemperatures")
        showLoad = defaults.object(forKey: "showLoad") == nil || defaults.bool(forKey: "showLoad")
        showThrottle = defaults.object(forKey: "showThrottle") == nil || defaults.bool(forKey: "showThrottle")
        showIntakePressure = defaults.object(forKey: "showIntakePressure") == nil || defaults.bool(forKey: "showIntakePressure")
        showFuel = defaults.object(forKey: "showFuel") == nil || defaults.bool(forKey: "showFuel")
        showVoltage = defaults.object(forKey: "showVoltage") == nil || defaults.bool(forKey: "showVoltage")
    }
    func isMetricEnabled(_ id: String) -> Bool {
        switch id {
        case "rpm": return showRPM
        case "speed": return showSpeed
        case "coolant", "intakeTemp": return showTemperatures
        case "load": return showLoad
        case "throttle": return showThrottle
        case "intakePressure": return showIntakePressure
        case "fuel": return showFuel
        case "voltage": return showVoltage
        default: return true
        }
    }
    func reset() { isDemoMode = false; refreshInterval = 2.5; showRPM = true; showSpeed = true; showTemperatures = true; showLoad = true; showThrottle = true; showIntakePressure = true; showFuel = true; showVoltage = true }
}
