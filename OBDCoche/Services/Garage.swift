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
    var year: String?
    var displacement: String?
    var power: String?
    var fuel: String?
    var engineCode: String?
    var transmission: String?
    var ddeCode: String?
    var dde: BMWIdentity? { ddeCode.flatMap { BMWIdentity(code: $0) } }
    var decodedVIN: String?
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

    @discardableResult func rememberDDE(_ identity: BMWIdentity, vin: String) -> Bool {
        guard var car = current, car.vin == vin, OBDReply.valid(vin) else { return false }
        if car.ddeCode == identity.code { return true }
        car.ddeCode = identity.code
        return save(car)
    }

    func identify(_ vin: String) {
        guard OBDReply.valid(vin) else { active = nil; return }
        var car = cars.first { $0.vin == vin } ?? Car(vin: vin, make: Car.manufacturer(vin))
        car.last = Date()
        active = save(car) ? car.id : nil
    }
}


enum VINDecoder {
    struct Response: Decodable {
        let Results: [[String: String?]]
    }

    static func fill(_ car: inout Car, from data: Data) throws -> Bool {
        guard let row = try JSONDecoder().decode(Response.self, from: data).Results.first else { return false }
        func field(_ key: String) -> String {
            let text = (row[key] ?? nil)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            return ["", "not applicable", "unknown", "null", "n/a", "other"].contains(text.lowercased()) ? "" : text
        }
        guard field("VIN").uppercased() == car.vin,
              field("ErrorCode").split(separator: ",").allSatisfy({ ["0","6"].contains($0.trimmingCharacters(in: .whitespaces)) }),
              !field("ErrorCode").isEmpty else { return false }
        let model = field("Model"), engine = field("EngineModel")
        let cc = Double(field("DisplacementCC")) ?? (Double(field("DisplacementL")) ?? 0) * 1000
        let kw = Double(field("EngineKW")) ?? (Double(field("EngineHP")) ?? 0) * 0.745699872
        guard !model.isEmpty || !engine.isEmpty || (cc > 0 && cc < 100000) else { return false }
        if car.make.isEmpty { car.make = field("Make") }
        if car.model.isEmpty { car.model = model }
        if car.year?.isEmpty != false { car.year = field("ModelYear") }
        if car.displacement?.isEmpty != false && cc > 0 && cc < 100000 { car.displacement = String(Int(cc.rounded())) }
        if car.power?.isEmpty != false && kw > 0 && kw < 10000 && field("EngineHP_to").isEmpty { car.power = String(Int((kw / 0.73549875).rounded())) }
        if car.fuel?.isEmpty != false {
            let raw = field("FuelTypePrimary")
            car.fuel = ["Gasoline":"Gasolina","Diesel":"Diésel","Electric":"Eléctrico","Flexible Fuel Vehicle (FFV)":"Flex fuel"][raw] ?? raw
        }
        if car.transmission?.isEmpty != false {
            let raw = field("TransmissionStyle")
            car.transmission = ["Automatic":"Automática","Manual/Standard":"Manual","Continuously Variable Transmission (CVT)":"CVT"][raw] ?? raw
        }
        if car.engineCode?.isEmpty != false { car.engineCode = engine }
        if car.engine.isEmpty {
            let liters = cc > 0 && cc < 100000 ? String(format: "%.1f L", cc / 1000) : ""
            car.engine = [engine, liters, car.fuel ?? ""].filter { !$0.isEmpty }.joined(separator: " · ")
        }
        car.decodedVIN = car.vin
        return true
    }

    static func fetch(_ vin: String) async throws -> Data {
        guard OBDReply.valid(vin), let url = URL(string: "https://vpic.nhtsa.dot.gov/api/vehicles/DecodeVinValues/\(vin)?format=json") else { throw URLError(.badURL) }
        let session = URLSession(configuration: .ephemeral)
        defer { session.invalidateAndCancel() }
        let (data, response) = try await session.data(for: URLRequest(url: url, timeoutInterval: 12))
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
        return data
    }
}
