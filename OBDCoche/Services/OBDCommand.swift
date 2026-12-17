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

    case baro = "0133", maf = "0110", oil = "015C", ambient = "0146"
    case timing = "010E", rail = "0123", runtime = "011F", rate = "015E"
    case shortTrim = "0106", longTrim = "0107", pedal = "0149", egr = "012C"

    var metricID: String {
        switch self {
        case .baro, .maf, .oil, .ambient, .timing, .rail, .runtime, .rate, .shortTrim, .longTrim, .pedal, .egr: return rawValue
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
        guard !bytes.isEmpty else { return nil }
        switch self {
        case .engineRPM, .controlModuleVoltage, .maf, .rail, .runtime, .rate:
            guard bytes.count >= 2 else { return nil }
        default: break
        }
        let a = Double(bytes[0])
        let b = bytes.count > 1 ? Double(bytes[1]) : 0
        let word = a * 256 + b
        func reading(_ title: String, _ value: Double, _ unit: String) -> LiveMetric {
            LiveMetric(id: metricID, title: title, value: value, unit: unit, symbol: "gauge.with.dots.needle.67percent", tintName: "blue")
        }

        switch self {
        case .baro: return reading("Presión atmosférica", a, "kPa")
        case .maf: return reading("Caudal de aire", word / 100, "g/s")
        case .oil: return reading("Temperatura aceite", a - 40, "°C")
        case .ambient: return reading("Temperatura exterior", a - 40, "°C")
        case .timing: return reading("Avance encendido", a / 2 - 64, "°")
        case .rail: return reading("Presión de rail", word / 10, "bar")
        case .runtime: return reading("Tiempo de motor", word, "s")
        case .rate: return reading("Consumo horario", word / 20, "L/h")
        case .shortTrim: return reading("Corrección corta B1", (a - 128) / 1.28, "%")
        case .longTrim: return reading("Corrección larga B1", (a - 128) / 1.28, "%")
        case .pedal: return reading("Pedal D", a * 100 / 255, "%")
        case .egr: return reading("EGR solicitada", a * 100 / 255, "%")
        case .engineRPM:
            return LiveMetric(id: metricID, title: "Revoluciones", value: ((a * 256) + b) / 4, unit: "rpm", symbol: "gauge.with.dots.needle.67percent", tintName: "orange")
        case .vehicleSpeed:
            return LiveMetric(id: metricID, title: "Velocidad", value: a, unit: "km/h", symbol: "speedometer", tintName: "blue")
        case .coolantTemperature:
            return LiveMetric(id: metricID, title: "Refrigerante", value: a - 40, unit: "°C", symbol: "thermometer.medium", tintName: "red")
        case .engineLoad:
            return LiveMetric(id: metricID, title: "Carga motor", value: a * 100 / 255, unit: "%", symbol: "engine.combustion", tintName: "purple")
        case .throttlePosition:
            return LiveMetric(id: metricID, title: "Mariposa", value: a * 100 / 255, unit: "%", symbol: "pedal.accelerator", tintName: "green")
        case .intakeTemperature:
            return LiveMetric(id: metricID, title: "Admisión", value: a - 40, unit: "°C", symbol: "wind", tintName: "cyan")
        case .intakePressure:
            return LiveMetric(id: metricID, title: "Admisión absoluta", value: a, unit: "kPa", symbol: "arrow.up.right", tintName: "teal")
        case .fuelLevel:
            return LiveMetric(id: metricID, title: "Combustible", value: a * 100 / 255, unit: "%", symbol: "fuelpump", tintName: "yellow")
        case .controlModuleVoltage:
            return LiveMetric(id: metricID, title: "Voltaje", value: ((a * 256) + b) / 1000, unit: "V", symbol: "bolt.batteryblock", tintName: "mint")
        }
    }
}

extension LiveMetric {
    static func boost(_ map: Double, _ baro: Double) -> LiveMetric {
        LiveMetric(id: "boost", title: "Turbo relativo", value: (map - baro) / 100, unit: "bar", symbol: "wind", tintName: "orange")
    }

    static let channels = [boost(100, 100)] + OBDCommand.allCases.compactMap { $0.metric(from: [0, 0]) }

    static func simulation(_ t: Double) -> [String: LiveMetric] {
        let load = (1 - cos(t / 4)) / 2
        let values: [String: Double] = [
            "rpm": 850 + 3100 * load, "speed": 32 + 76 * load, "coolant": 89 + 3 * load,
            "load": 16 + 75 * load, "throttle": 9 + 82 * load, "intakeTemp": 28 + 12 * load,
            "intakePressure": 85 + 140 * load, "fuel": 67, "voltage": 14.1 + 0.2 * sin(t),
            "0133": 100, "0110": 8 + 116 * load, "015C": 96 + 5 * load, "0146": 22,
            "010E": 22 - 12 * load, "0123": 50 + 140 * load, "011F": 650 + floor(t),
            "015E": 2 + 17 * load, "0106": 3 * sin(t), "0107": 1.6, "0149": 15 + 71 * load,
            "012C": 30 * (1 - load), "boost": (85 + 140 * load - 100) / 100
        ]
        var result: [String: LiveMetric] = [:]
        for c in channels {
            guard let v = values[c.id] else { continue }
            result[c.id] = LiveMetric(id: c.id, title: c.title, value: v, unit: c.unit, symbol: c.symbol, tintName: c.tintName)
        }
        return result
    }
}
