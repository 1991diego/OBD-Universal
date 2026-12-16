import Foundation
import Observation

struct ScanRecord: Identifiable, Codable {
    var id = UUID()
    var date = Date()
    var codes: [String]
}

struct Car: Identifiable, Codable {
    var id = UUID()
    var vin = ""
    var make = ""
    var model = ""
    var engine = ""
    var hidden = ""
    var interval = 2.5
    var last: Date?
    var history = [ScanRecord]()
    var available = [String]()
    var title: String {
        let label = [make, model].filter { !$0.isEmpty }.joined(separator: " ")
        return label.isEmpty ? "Coche · " + String(vin.suffix(6)) : label
    }
    var photo: URL { URL.applicationSupportDirectory.appending(path: id.uuidString + ".jpg") }
    static func manufacturer(_ vin: String) -> String {
        let brands = ["WBA":"BMW","WBS":"BMW M","WBY":"BMW","WMW":"MINI","WVW":"Volkswagen","WAU":"Audi","VSS":"SEAT","TMB":"Škoda","VF1":"Renault","VF3":"Peugeot","VF7":"Citroën","WDD":"Mercedes-Benz","WDB":"Mercedes-Benz","WF0":"Ford","ZFA":"Fiat","W0L":"Opel"]
        return brands[String(vin.prefix(3))] ?? ""
    }
}

@Observable final class Garage {
    private(set) var cars = [Car]()
    var active: UUID?
    var message = ""
    private let file: URL
    var current: Car? { cars.first { $0.id == active } }
    private var readable = true

    init(file: URL = URL.applicationSupportDirectory.appending(path: "garage-v1.json")) {
        self.file = file
        if FileManager.default.fileExists(atPath: file.path) {
            do { cars = try JSONDecoder().decode([Car].self, from: Data(contentsOf: file)) }
            catch { readable = false; message = "No se pudo abrir el garaje. Se conserva el archivo original." }
        }
    }

    @discardableResult func save(_ car: Car) -> Bool {
        guard readable else { return false }
        if !car.vin.isEmpty && (!OBDReply.valid(car.vin) || cars.contains(where: { $0.vin == car.vin && $0.id != car.id })) {
            message = "VIN incorrecto o ya registrado."
            return false
        }
        var copy = cars
        if let index = copy.firstIndex(where: { $0.id == car.id }) { copy[index] = car }
        else { copy.append(car) }
        do {
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try JSONEncoder().encode(copy).write(to: file, options: [.atomic, .completeFileProtectionUnlessOpen])
            cars = copy
            message = ""
            return true
        } catch { message = "No se ha podido guardar el garaje."; return false }
    }

    func identify(_ vin: String) {
        guard OBDReply.valid(vin) else { active = nil; return }
        var car = cars.first { $0.vin == vin } ?? Car(vin: vin, make: Car.manufacturer(vin))
        car.last = Date()
        active = save(car) ? car.id : nil
    }
}
