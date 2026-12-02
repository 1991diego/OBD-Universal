import Foundation

struct LiveMetric: Identifiable, Hashable {
    let id: String
    let title: String
    let value: Double
    let unit: String
    let symbol: String
    let tintName: String

    var formattedValue: String {
        switch unit {
        case "rpm": return String(format: "%.0f", value)
        case "%": return String(format: "%.0f", value)
        case "V": return String(format: "%.1f", value)
        default: return String(format: "%.1f", value)
        }
    }
}
