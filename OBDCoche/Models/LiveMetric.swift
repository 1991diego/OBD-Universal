import Foundation

struct LiveMetric: Identifiable, Hashable {
    let id: String; let title: String; let value: Double; let unit: String; let symbol: String; let tintName: String
    var formattedValue: String { switch unit { case "rpm", "%": return String(format: "%.0f", value); case "V": return String(format: "%.1f", value); default: return String(format: "%.1f", value) } }
    static let demo = [
        LiveMetric(id: "rpm", title: "Revoluciones", value: 2450, unit: "rpm", symbol: "gauge.with.dots.needle.67percent", tintName: "orange"),
        LiveMetric(id: "speed", title: "Velocidad", value: 82, unit: "km/h", symbol: "speedometer", tintName: "blue"),
        LiveMetric(id: "coolant", title: "Refrigerante", value: 91, unit: "°C", symbol: "thermometer.medium", tintName: "red"),
        LiveMetric(id: "load", title: "Carga motor", value: 42, unit: "%", symbol: "engine.combustion", tintName: "purple"),
        LiveMetric(id: "throttle", title: "Acelerador", value: 31, unit: "%", symbol: "pedal.accelerator", tintName: "green"),
        LiveMetric(id: "fuel", title: "Combustible", value: 67, unit: "%", symbol: "fuelpump", tintName: "yellow"),
        LiveMetric(id: "voltage", title: "Voltaje", value: 14.1, unit: "V", symbol: "bolt.batteryblock", tintName: "mint")]
}
