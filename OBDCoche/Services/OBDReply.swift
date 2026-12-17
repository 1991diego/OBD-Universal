import Foundation

enum OBDReply {
    static func lines(_ raw: String) -> [[UInt8]] {
        var result = [[UInt8]]()
        var expected = 0
        var frames: [String: (length: Int, next: Int, data: [UInt8])] = [:]
        for line in raw.uppercased().split(whereSeparator: { $0 == "\r" || $0 == "\n" || $0 == ">" || $0 == "\r\n" }) {
            var s = line.filter { !$0.isWhitespace }.replacingOccurrences(of: "SEARCHING...", with: "")
            // ISO-TP with 11-bit response headers. Keep each ECU separate.
            if s.hasPrefix("7E"), s.count >= 5, s.count % 2 == 1,
               let id = Int(s.prefix(3), radix: 16), (0x7E8...0x7EF).contains(id) {
                let key = String(s.prefix(3))
                s.removeFirst(3)
                var packet = [UInt8]()
                while !s.isEmpty {
                    guard let n = UInt8(s.prefix(2), radix:16) else { return [] }
                    packet.append(n)
                    s.removeFirst(2)
                }
                let pci = Int(packet[0])
                switch pci >> 4 {
                case 0:
                    guard pci > 0, packet.count > pci else { continue }
                    result.append(Array(packet.dropFirst().prefix(pci)))
                case 1:
                    guard packet.count >= 3 else { continue }
                    frames[key] = ((pci & 15)*256 + Int(packet[1]), 1, Array(packet.dropFirst(2)))
                case 2:
                    guard var f = frames[key], f.next == (pci & 15) else { frames[key] = nil; continue }
                    f.data += packet.dropFirst()
                    f.next = (f.next + 1) % 16
                    if f.data.count >= f.length {
                        result.append(Array(f.data.prefix(f.length)))
                        frames[key] = nil
                    } else { frames[key] = f }
                default: break
                }
                continue
            }
            if let colon = s.firstIndex(of: ":") {
                guard let n = Int(s[..<colon], radix: 16) else { continue }
                if n == 0 { expected = 0 }
                guard n == expected else { return [] }
                expected += 1
                s = String(s[s.index(after: colon)...])
            }
            guard !s.isEmpty, s.count % 2 == 0, s.allSatisfy({ $0.isHexDigit }) else { continue }
            var bytes = [UInt8]()
            var hex = s[...]
            while !hex.isEmpty {
                guard let b = UInt8(hex.prefix(2), radix: 16) else { return [] }
                bytes.append(b)
                hex = hex.dropFirst(2)
            }
            if line.contains(":"), !line.filter({ !$0.isWhitespace }).hasPrefix("0:"), !result.isEmpty {
                result[result.count - 1] += bytes
            } else { result.append(bytes) }
        }
        return result
    }

    static func valid(_ vin: String) -> Bool {
        vin.utf8.count == 17 && Set(vin).count > 1 &&
        vin.allSatisfy { "ABCDEFGHJKLMNPRSTUVWXYZ0123456789".contains($0) }
    }

    static func vin(_ raw: String) -> String? {
        var candidates = Set<String>()
        var parts = [UInt8]()
        var next = 1
        for row in lines(raw) where row.starts(with: [0x49, 2]) {
            let payload = Array(row.dropFirst(2))
            var bytes = payload
            if payload.count == 5 {
                guard Int(payload[0]) == next else { return nil }
                next += 1
                parts += payload.dropFirst()
                guard next == 6 else { continue }
                bytes = Array(parts.drop(while: { $0 == 0 }))
                parts = []; next = 1
            } else if payload.first == 1 { bytes.removeFirst() }
            guard let value = String(bytes: bytes, encoding: .ascii), valid(value) else { return nil }
            candidates.insert(value)
        }
        return candidates.count == 1 && parts.isEmpty ? candidates.first : nil
    }

    static func supported(_ raw: String, base: Int) -> Set<Int>? {
        var ids = Set<Int>()
        var found = false
        for row in lines(raw) where row.count >= 6 && row[0] == 65 && Int(row[1]) == base {
            found = true
            for i in 0..<32 where row[2 + i / 8] & (0x80 >> (i % 8)) != 0 { ids.insert(base + i + 1) }
        }
        return found ? ids : nil
    }

    static func faults(_ raw: String) -> [String]? {
        var codes = Set<String>()
        var found = false
        for row in lines(raw) where row.first == 0x43 {
            var data = Array(row.dropFirst())
            guard !data.isEmpty else { return nil }
            if data.count % 2 == 1 {
                let count = Int(data.removeFirst())
                guard data.count >= count * 2 else { return nil }
                data = Array(data.prefix(count * 2))
            }
            found = true
            for i in stride(from: 0, to: data.count, by: 2) {
                let a = Int(data[i]), b = Int(data[i+1])
                if a != 0 || b != 0 {
                    codes.insert(["P","C","B","U"][a >> 6] + String(format: "%02X%02X", a & 63, b))
                }
            }
        }
        return found ? codes.sorted() : nil
    }
}


enum ELMCheck {
    static func adapter(_ response: String) -> Bool {
        guard response.contains(">") else { return false }
        let id = response.uppercased().replacingOccurrences(of: "ATI", with: "")
        return ["ELM", "STN", "OBD", "VLINK", "VGATE", "V1.", "V2.", "V3.", "OK"].contains { id.contains($0) }
    }

    static func payload(_ response: String, pid: String) -> [UInt8]? {
        let marker = "41" + String(pid.suffix(2))
        for line in response.uppercased().components(separatedBy: .newlines) {
            let compact = line.filter { !$0.isWhitespace && $0 != ">" }.replacingOccurrences(of: "SEARCHING...", with: "")
            guard let range = compact.range(of: marker) else { continue }
            let prefix = compact[..<range.lowerBound]
            guard prefix.isEmpty || prefix == pid || ([2,3,5,8,10].contains(prefix.count) && prefix.allSatisfy({ $0.isHexDigit })) else { continue }
            var tail = compact[range.upperBound...]
            var bytes = [UInt8]()
            while tail.count >= 2, let b = UInt8(tail.prefix(2), radix: 16) {
                bytes.append(b)
                tail = tail.dropFirst(2)
            }
            if !bytes.isEmpty { return bytes }
        }
        return nil
    }
}

struct OBDProfile {
    static let cars = ["Universal", "BMW F20 · 118d 150 CV (2018)", "BMW E91 · 320d 163 CV (2007)"]
    static let protocols = ["Automático", "1 · SAE J1850 PWM 41,6 kbit/s", "2 · SAE J1850 VPW 10,4 kbit/s",
        "3 · ISO 9141-2 (5 baudios)", "4 · ISO 14230-4 KWP (5 baudios)", "5 · ISO 14230-4 KWP (inicio rápido)",
        "6 · CAN 11 bits / 500 kbit/s", "7 · CAN 29 bits / 500 kbit/s",
        "8 · CAN 11 bits / 250 kbit/s", "9 · CAN 29 bits / 250 kbit/s"]
    let car: Int
    let number: Int
    init(_ profile: Int, _ choice: Int) {
        car = Self.cars.indices.contains(profile) ? profile : 0
        number = Self.protocols.indices.contains(choice) ? choice : 0
    }
    var setup: String {
        if number != 0 { return "ATSP" + String(number) }
        return car == 1 ? "ATSPA6" : "ATSP0"
    }
    func order(_ commands: [String]) -> [String] {
        guard car != 0 else { return commands }
        let first = car == 1 ? ["010C","010D","010B","0133","0123","0110","0105","015C"]
                             : ["010C","0105","0110","010B","0133","010D","0123"]
        return first.filter { commands.contains($0) } + commands.filter { !first.contains($0) }
    }
    static func detected(_ response: String) -> Int? {
        var value = response.uppercased().replacingOccurrences(of: "ATDPN", with: "")
            .filter { !$0.isWhitespace && $0 != ">" }
        if value.first == "A" { value.removeFirst() }
        guard value.count == 1, let n = Int(value), (1...9).contains(n) else { return nil }
        return n
    }
}


// Candidate DIDs: OBDb/BMW-1-Series and OBDb/BMW-3-Series, signalsets/v3/default.json.
// Only single-frame responses from the engine ECU. Never infer support from model alone.
enum BMWProbe {
    static func ids(_ car: Int) -> [String] {
        switch car {
        case 1: return ["4015","411E","4506","57C3","586F"]
        case 2: return ["4506","4408"]
        default: return []
        }
    }
    static func decode(_ did: String, _ raw: String) -> String? {
        for line in raw.uppercased().split(whereSeparator: { $0.isNewline || $0 == ">" }) {
            let hex = line.filter { !$0.isWhitespace }
            guard hex.hasPrefix("612F10"), hex.count >= 15, hex.count <= 19,
                  hex.count % 2 == 1, hex.allSatisfy({ $0.isHexDigit }),
                  let n = Int(hex.dropFirst(5).prefix(2), radix: 16), (4...6).contains(n),
                  hex.count >= 7 + n * 2, hex.dropFirst(7).hasPrefix("62" + did) else { continue }
            let data = String(hex.dropFirst(13).prefix((n-3)*2))
            guard let a = Int(data.prefix(2), radix:16), a != 255 else { continue }
            let word = Int(data.prefix(4), radix:16) ?? 0
            let value: String
            switch did {
            case "4506" where a <= 200: value = "Aceite · \(a) °C"
            case "4408" where n >= 5 && word <= 2000, "57C3" where n >= 5 && word <= 2000:
                value = "Aceite · \(Double(word)/10) °C"
            case "4015" where n >= 5 && word % 256 <= 150:
                value = "Admisión · \(word % 256) °C"
            case "411E" where n == 6:
                guard let c = Int(data.suffix(2), radix:16), c <= 150 else { continue }
                value = "Refrigerante · \(c) °C"
            case "586F" where n >= 5 && word <= 12000:
                value = "Presión aceite · \(Double(word)/1000) bar"
            default: continue
            }
            return value + " · " + data
        }
        return nil
    }
}

// SAE J1979 Mode 01. Require complete payloads and check each support mask.
enum DieselPID: String, CaseIterable {
    case regen = "018B", pressure = "017A", exhaust = "0178", temp = "017C"
    case turbo = "0170", egrPair = "0169", pedalE = "014A", oxygen = "018C", nox = "0183"
    case geometry = "0171", speed = "0174"
    case rail = "016D", fuel = "01A2", timing = "015D", balance = "0192"
    var number: Int { Int(rawValue.suffix(2), radix: 16)! }
    var title: String {
        switch self {
        case .exhaust: return "Escape · banco 1"
        case .egrPair: return "EGR A"
        case .pedalE: return "Acelerador"
        case .oxygen: return "Lambda · banco 1"
        case .nox: return "NOx · banco 1"
        case .geometry: return "Geometría variable"
        case .speed: return "Velocidad del turbo"
        case .turbo: return "Turbo · presión absoluta"
        case .regen: return "Regeneración del DPF"
        case .pressure: return "DPF · presión"
        case .temp: return "DPF · temperatura"
        case .rail: return "Inyección · presión del rail"
        case .fuel: return "Inyección · cantidad"
        case .timing: return "Inyección · ángulo"
        case .balance: return "Control de inyección"
        }
    }
    func decode(_ raw: String) -> [String] {
        let size: Int
        switch self {
        case .exhaust, .nox: size = 9
        case .oxygen: size = 17
        case .egrPair: size = 7
        case .pedalE: size = 1
        case .geometry: size = 6
        case .speed: size = 5
        case .turbo: size = 10
        case .regen, .pressure: size = 7
        case .temp: size = 9
        case .rail: size = 11
        default: size = 2
        }
        for row in OBDReply.lines(raw) where row.count == size+2 && row[0] == 65 && Int(row[1]) == number {
            let b = row.dropFirst(2).map { Int($0) }
            func word(_ i: Int) -> Int { b[i]*256 + b[i+1] }
            var lines: [String] = []
            func add(_ mask: Int, _ label: String, _ value: Double, _ unit: String) {
                if mask == 0 || b[0] & mask != 0 {
                    lines.append(label + " · " + String(format: "%.2f", value) + " " + unit)
                }
            }
            switch self {
            case .exhaust:
                for i in 0..<4 where word(1+2*i) != 65535 {
                    add(1 << i, "Sensor \(i+1)", Double(word(1+2*i))/10-40, "°C")
                }
            case .egrPair:
                add(1,"Solicitada",Double(b[1])*100/255,"%")
                add(2,"Real",Double(b[2])*100/255,"%")
            case .pedalE: add(0,"Pedal E",Double(b[0])*100/255,"%")
            case .oxygen:
                for i in 0..<2 where word(9+2*i) != 65535 {
                    add(16 << i, "Sonda \(i+1)", Double(word(9+2*i))/8192, "λ")
                }
            case .nox:
                for i in 0..<2 where b[0] & (1 << i) != 0 {
                    let ppm = word(1+2*i)
                    lines.append("Sensor \(i+1) · " + (ppm == 65535 ? "Sin dato válido" : "\(ppm) ppm"))
                }
            case .geometry:
                add(1,"Solicitada",Double(b[1])*100/255,"%")
                add(2,"Medida",Double(b[2])*100/255,"%")
            case .speed:
                if b[0] & 1 != 0 { lines.append("Turbo · \(word(1)*10) rpm") }
            case .turbo:
                add(1,"Solicitada",Double(word(1))/3200,"bar")
                add(2,"Medida",Double(word(3))/3200,"bar")
            case .regen:
                if b[0] & 1 != 0 {
                    var status = b[1] & 1 == 0 ? "Sin regeneración" : "En curso"
                    if b[1] & 1 != 0 && b[0] & 2 != 0 { status += b[1] & 2 == 0 ? " · pasiva" : " · activa" }
                    lines.append(status)
                }
                if b[0] & 4 != 0 { lines.append(b[1] & 4 != 0 ? "NOx · regenerando" : "NOx · sin regeneración") }
                if b[0] & 8 != 0 { lines.append(b[1] & 8 != 0 ? "NOx · desulfurando" : "NOx · sin desulfuración") }
                add(16,"Activación normalizada",Double(b[2])*100/255,"%")
                if b[0] & 32 != 0 { lines.append("Intervalo medio · \(word(3)) min") }
                if b[0] & 64 != 0 { lines.append("Distancia media · \(word(5)) km") }
            case .pressure:
                add(1,"Diferencial",Double(Int16(truncatingIfNeeded: word(1)))/10,"mbar")
                add(2,"Entrada",Double(word(3))/10,"mbar")
                add(4,"Salida",Double(word(5))/10,"mbar")
            case .temp:
                add(1,"Entrada",Double(word(1))/10-40,"°C")
                add(2,"Salida",Double(word(3))/10-40,"°C")
            case .rail:
                add(1,"Solicitada",Double(word(1))/10,"bar")
                add(2,"Medida",Double(word(3))/10,"bar")
                add(4,"Combustible",Double(b[5])-40,"°C")
            case .fuel: add(0,"Por cilindro",Double(word(0))/32,"mg/carrera")
            case .timing: add(0,"Respecto al PMS",Double(word(0))/128-210,"°")
            case .balance:
                for (bit,name) in [(2,"Cantidad"),(4,"Ángulo"),(8,"Equilibrado al ralentí")] where b[0] & bit != 0 {
                    lines.append(name + (b[1] & bit != 0 ? " · lazo cerrado" : " · sin lazo cerrado"))
                }
            }
            if !lines.isEmpty { return lines }
        }
        return []
    }
}

/*
 EdiabasX SGBD measurement tables:
 https://github.com/emdzej/ediabasx-docs-sgbd/tree/main/docs/sgbd
 d70bx7a0 / D83BX7C0: IMRUP, IMASOEL, IDSLRE, IMKZ1...4.
 D60M47A0: PFlt_mSot, PFlt_mAshOil, PFlt_lSnceRgnu16_mp, InjVlv_qFBCCyl.
 */
enum DDEReading: Int, CaseIterable {
    case soot, ash, injector1, injector2, injector3, injector4, distance
    func id(_ car: Int) -> String {
        (car == 1 ? ["44BE","44BD","5570","5571","5572","5573","44BF"]
                  : ["00D4","00D3","177A","177B","177C","177D","00D1"])[rawValue]
    }
    func label(_ car: Int) -> String {
        switch self {
        case .soot: return "Hollín"
        case .ash: return "Cenizas de aceite"
        case .distance: return "Desde la última regeneración completa"
        default: return (car == 1 ? "Orden de encendido · posición " : "Cilindro ") + String(rawValue-1)
        }
    }
    func request(_ car: Int, extended: Bool) -> String {
        if car == 2 { return "12042C10" + id(car) }
        return (extended ? "22" : "120322") + id(car)
    }
    func decode(_ raw: String, car: Int) -> UInt32? {
        guard car == 1 || car == 2 else { return nil }
        let frames = raw.uppercased().split { $0.isNewline || $0 == ">" }.map { $0.filter { !$0.isWhitespace } }
            .filter { $0.hasPrefix("612F1") }
        guard let first = frames.first, frames.allSatisfy({ $0.count <= 19 && $0.count % 2 == 1 && $0.allSatisfy { $0.isHexDigit } }) else { return nil }
        if car == 1 && self == .distance {
            guard frames.count == 2, first.count == 19, first.hasPrefix("612F110076244BF"),
                  frames[1].hasPrefix("612F121"), frames[1].count >= 11 else { return nil }
            let data = String(first.suffix(4)) + String(frames[1].dropFirst(7).prefix(4))
            guard let n = UInt32(data,radix:16), n < UInt32.max else { return nil }
            return n
        }
        let prefix = car == 1 ? "612F10562" + id(car) : "612F1046C10"
        guard frames.count == 1, first.hasPrefix(prefix), first.count >= prefix.count+4,
              let n = UInt32(first.dropFirst(prefix.count).prefix(4),radix:16), n < 65535 else { return nil }
        return n
    }
    func format(_ n: UInt32, car: Int, dde: Int) -> String {
        let v = Double(n)
        switch self {
        case .soot, .ash: return String(format:"%.2f g",v * (car == 1 ? 0.015259 : 0.01))
        case .distance: return String(format:"%.3f km",v * (car == 1 ? 0.001 : 0.128))
        default:
            if car == 1 && dde != 7 && dde != 8 { return String(format:"Bruto %04X",n) }
            let correction = car == 2 ? v * 0.003052 - 99.998993 :
                (dde == 8 ? v * 0.01 - 327.67 : v * 0.003052 - 100)
            return String(format:"%+.3f mg/carrera",correction)
        }
    }
}

// BMW address 12, F150 SGBD index or KWP 1A80 VAR/DIAG.
// https://www.bimmerguide.de/prg-identifikation-tabelle/
struct BMWIdentity {
    let code: String
    let name: String
    let scale: Int
    init?(code: String) {
        let uds = ["0F1F90":"7.01","0F1FA0":"7.41","0F1F70":"7.31","0F1F80":"7.51",
                   "0F1FE8":"8.32","0F1FF0":"8.02","0F1FF4":"8.12","0F1FF8":"8.02",
                   "0F2670":"8.03","0F2674":"8.53","0F2678":"8.03","0F267C":"8.53"]
        self.code = code
        if let version = uds[code] {
            name = "DDE " + version
            scale = version.hasPrefix("7.") ? 7 : (version == "8.32" ? 8 : 0)
        } else if ["LP.0020","LP.0021","LQ.0020","LQ.0021","LQ.0022"].contains(code) {
            name = "DDE 6.0 · M47TU2"
            scale = 6
        } else { return nil }
    }

    static func parse(_ raw: String, kwp: Bool) -> BMWIdentity? {
        var frames = [[UInt8]]()
        for line in raw.uppercased().split(whereSeparator: { $0.isNewline || $0 == ">" }) {
            let h = line.filter { !$0.isWhitespace }
            guard h.hasPrefix("612F1") else { continue }
            guard h.count <= 19, let bytes = OBDReply.lines(String(h.dropFirst(5))).first else { return nil }
            frames.append(bytes)
        }
        guard let first = frames.first else { return nil }
        if !kwp {
            guard frames.count == 1, first.count == 7, first.starts(with: [6,0x62,0xF1,0x50]) else { return nil }
            return BMWIdentity(code:first.suffix(3).map { String(format:"%02X",$0) }.joined())
        }
        guard first.count == 7, first.starts(with:[0x10,0x3C,0x5A,0x80]), frames.count == 11 else { return nil }
        var body = Array(first.dropFirst(2))
        for (index,frame) in frames.dropFirst().enumerated() {
            guard frame.first == UInt8(0x21+index), frame.count == 7 || (index == 9 && frame.count >= 2) else { return nil }
            body += frame.dropFirst()
        }
        guard let variant = String(bytes:body[12...13],encoding:.ascii) else { return nil }
        return BMWIdentity(code:variant + String(format:".%02X%02X",body[10],body[11]))
    }
}


enum ReadingMode: String, CaseIterable {
    case eco = "Eco", balanced = "Equilibrado", fast = "Rendimiento"
    var demoStep: Double { self == .eco ? 1 : (self == .fast ? 0.25 : 0.5) }
    func period(_ cmd: String, base: Double) -> Double {
        let factor = self == .eco ? 2.5 : (self == .fast ? 0.5 : 1)
        let seconds: Double
        switch cmd {
        case "010C": seconds = 0.2
        case "010B","010D","0170","0171","0174": seconds = 0.3
        case "0133","012F","0146": seconds = 15
        case "0105","010F","015C","017C": seconds = 3
        case "018B","0183","018C": seconds = 5
        case "0178","0169","014A","017A","016D","015D","01A2","0192": seconds = 1
        default:
            if cmd.hasPrefix("22") || cmd.hasPrefix("120322") || cmd.hasPrefix("12042C10") {
                switch String(cmd.suffix(4)) {
                case "44BE","44BD","00D4","00D3": seconds = 30
                case "44BF","00D1": seconds = 10
                default: seconds = 1
                }
            } else { seconds = base }
        }
        return max(0.1, seconds * factor)
    }
}

// One outstanding request. Old deadlines take precedence even with a slow adapter.
struct ReadingSchedule {
    private var initial: [String:Double] = [:]
    var last: [String:Double] = [:]
    var retry: [String:Double] = [:]
    mutating func record(_ cmd: String, at now: Double, failed: Bool) {
        last[cmd] = now
        if failed { retry[cmd] = min(60, (retry[cmd] ?? 2.5) * 2) }
        else { retry[cmd] = nil }
    }
    mutating func next(_ commands: [String], now: Double, mode: ReadingMode, base: Double) -> (String,Double)? {
        var best: (String,Double)?
        for command in commands {
            let period = max(mode.period(command,base:base),retry[command] ?? 0)
            if initial[command] == nil { initial[command] = now }
            let due = last[command].map { $0 + period } ?? initial[command] ?? now
            if best == nil || due < best!.1 { best = (command,due) }
        }
        return best
    }
}

struct BatterySample: Codable, Identifiable {
    let mode: String
    let start: Int
    let end: Int
    let seconds: Double
    var id: String { mode }
    var drop: Int { start - end }
    var hourly: Double { Double(drop) * 3600 / seconds }
    init?(mode: ReadingMode, start: Int, end: Int, seconds: Double) {
        guard seconds.isFinite, seconds > 0, (0...100).contains(start), (0...start).contains(end) else { return nil }
        self.mode = mode.rawValue
        self.start = start
        self.end = end
        self.seconds = seconds
    }
}

struct BatteryComparison: Codable, Identifiable {
    let id: UUID
    let date: Date
    let minutes: Int
    let samples: [BatterySample]
}
