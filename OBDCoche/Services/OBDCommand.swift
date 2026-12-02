import Foundation

enum OBDCommand: String, CaseIterable {
    case engineRPM = "010C"
    case vehicleSpeed = "010D"
    case coolantTemperature = "0105"
    case engineLoad = "0104"
    case throttlePosition = "0111"
    case intakeTemperature = "010F"
    case intakePressure = "010B"
    case fuelLevel = "012F"
    case controlModuleVoltage = "0142"

    var metricID: String {
        switch self {
        case .engineRPM: return "rpm"
        case .vehicleSpeed: return "speed"
        case .coolantTemperature: return "coolant"
        case .engineLoad: return "load"
        case .throttlePosition: return "throttle"
        case .intakeTemperature: return "intakeTemp"
        case .intakePressure: return "intakePressure"
        case .fuelLevel: return "fuel"
        case .controlModuleVoltage: return "voltage"
        }
    }

    func metric(from bytes: [UInt8]) -> LiveMetric? {
        guard bytes.count >= 2 else { return nil }
        let a = Double(bytes[0])
        let b = Double(bytes[1])

        switch self {
        case .engineRPM:
            return LiveMetric(id: metricID, title: "Revoluciones", value: ((a * 256) + b) / 4, unit: "rpm", symbol: "gauge.with.dots.needle.67percent", tintName: "orange")
        case .vehicleSpeed:
            return LiveMetric(id: metricID, title: "Velocidad", value: a, unit: "km/h", symbol: "speedometer", tintName: "blue")
        case .coolantTemperature:
            return LiveMetric(id: metricID, title: "Refrigerante", value: a - 40, unit: "°C", symbol: "thermometer.medium", tintName: "red")
        case .engineLoad:
            return LiveMetric(id: metricID, title: "Carga motor", value: a * 100 / 255, unit: "%", symbol: "engine.combustion", tintName: "purple")
        case .throttlePosition:
            return LiveMetric(id: metricID, title: "Acelerador", value: a * 100 / 255, unit: "%", symbol: "pedal.accelerator", tintName: "green")
        case .intakeTemperature:
            return LiveMetric(id: metricID, title: "Admisión", value: a - 40, unit: "°C", symbol: "wind", tintName: "cyan")
        case .intakePressure:
            return LiveMetric(id: metricID, title: "Presión admisión", value: a, unit: "kPa", symbol: "arrow.up.right", tintName: "teal")
        case .fuelLevel:
            return LiveMetric(id: metricID, title: "Combustible", value: a * 100 / 255, unit: "%", symbol: "fuelpump", tintName: "yellow")
        case .controlModuleVoltage:
            return LiveMetric(id: metricID, title: "Voltaje", value: ((a * 256) + b) / 1000, unit: "V", symbol: "bolt.batteryblock", tintName: "mint")
        }
    }
}
