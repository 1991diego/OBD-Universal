import Foundation

@main struct GarageTests {
    static func main() throws {
        let v = "WBA12345678901234"
        let hex = v.utf8.map { String(format: "%02X", $0) }.joined()
        precondition(OBDReply.vin("0902\rSEARCHING...\r014\r0: 49 02 01 57 42 41\r1: 31 32 33 34 35 36 37\r2: 38 39 30 31 32 33 34\r>") == v)
        precondition(OBDReply.vin("490201" + hex + ">") == v)
        precondition(OBDReply.vin("49020100000057\r49020242413132\r49020333343536\r49020437383930\r49020531323334") == v)
        precondition(OBDReply.vin("490201" + hex + "\r490201" + String(hex.dropLast(2)) + "35") == nil)
        precondition(OBDReply.vin("NO DATA>") == nil)
        precondition(OBDReply.vin("4902015742") == nil)
        precondition(OBDReply.supported("410000180001", base: 0) == [12,13,32])
        precondition(OBDReply.faults("43 02 01 33 C1 23>") == ["P0133", "U0123"])
        precondition(OBDReply.faults("4300") == [])
        precondition(OBDReply.faults("NO DATA") == nil)
        let file = URL.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: file) }
        let g = Garage(file: file)
        g.identify(v)
        guard var first = g.current else { fatalError("VIN missing") }
        first.hidden = "rpm"
        first.history = [ScanRecord(codes: ["P0133"])]
        precondition(g.save(first))
        g.identify("VSS12345678901234")
        precondition(g.current?.hidden == "" && g.cars.count == 2)
        let again = Garage(file: file)
        again.identify(v)
        precondition(again.cars.count == 2 && again.current?.id == first.id && again.current?.hidden == "rpm" && again.current?.history.count == 1)
        precondition(!again.save(Car(vin: v)))
        var sample = Car(vin: v, model: "Mi modelo")
        let fixture = try JSONSerialization.data(withJSONObject: ["Results": [["VIN":v,"Model":"X","EngineModel":"Motor A","DisplacementL":"2.0","EngineKW":"110","FuelTypePrimary":"Gasoline","TransmissionStyle":"Automatic","ModelYear":"2021","ErrorCode":"0"]]])
        let filled = try VINDecoder.fill(&sample, from: fixture)
        precondition(filled && sample.model == "Mi modelo" && sample.engineCode == "Motor A")
        precondition(sample.displacement == "2000" && sample.power == "150" && sample.year == "2021" && sample.fuel == "Gasolina" && sample.transmission == "Automática")
        var other = Car(vin: "VSS12345678901234")
        let mismatch = try VINDecoder.fill(&other, from: fixture)
        precondition(!mismatch && other.decodedVIN == nil)
        let bad = try VINDecoder.fill(&other, from: JSONSerialization.data(withJSONObject: ["Results":[["VIN":other.vin, "ErrorCode":"5","Model":"Incorrecto"]]]))
        precondition(!bad && other.model.isEmpty)
        precondition(ELMCheck.adapter("ATI\rELM327 v1.5\r>"))
        precondition(!ELMCheck.adapter("") && !ELMCheck.adapter("ATI\r?>"))
        precondition(ELMCheck.payload("010C\rSEARCHING...\r41 0C 1A F8\r>", pid: "010C") == [26,248])
        precondition(ELMCheck.payload("7E8 03 41 0D 00\r>", pid: "010D") == [0])
        precondition(ELMCheck.payload("410C0000>", pid: "010C") == [0,0])
        precondition(ELMCheck.payload("NO DATA>", pid: "010C") == nil)
        precondition(ELMCheck.payload("410D40>", pid: "010C") == nil)
        precondition(OBDProfile(1,0).setup == "ATSPA6")
        precondition(OBDProfile(2,0).setup == "ATSP0")
        for car in 0...2 {
            for n in 1...9 {
                precondition(OBDProfile(car,n).setup == "ATSP" + String(n))
                precondition(OBDProfile.detected("A" + String(n) + "\r>") == n)
            }
        }
        precondition(OBDProfile.detected("?") == nil)
        precondition(OBDProfile(2,0).order(["010D","0105","0104"]) == ["0105","010D","0104"])
        precondition(BMWProbe.decode("586F","612 F1 05 62 58 6F 0B B8 00>")?.contains("3.0 bar") == true)
        precondition(BMWProbe.decode("4408","612F1056244080384")?.contains("90.0") == true)
        precondition(BMWProbe.decode("4506","612F10462450650")?.contains("80") == true)
        precondition(BMWProbe.decode("4015","612F105624015001E")?.contains("30") == true)
        precondition(BMWProbe.decode("411E","612F10662411E00005A")?.contains("90") == true)
        for bad in ["612F1037F2231","612F10562440803","618F1056244080384","612F1056257C30384","NO DATA"] {
            precondition(BMWProbe.decode("4408",bad) == nil)
        }
        precondition(DieselPID.regen.decode("418B7303FF003C012C").first == "En curso · activa")
        precondition(DieselPID.pressure.decode("417A01FFF600000000") == ["Diferencial · -1.00 mbar"])
        precondition(DieselPID.temp.decode("417C010578000000000000") == ["Entrada · 100.00 °C"])
        precondition(DieselPID.turbo.decode("00C\r0: 41 70 03 19 00 0C\r1: 80 00 00 00 00 00>") == ["Solicitada · 2.00 bar","Medida · 1.00 bar"])
        precondition(DieselPID.rail.decode("416D010FA00000000000000000") == ["Solicitada · 400.00 bar"])
        precondition(DieselPID.balance.decode("41920808").count == 1)
        precondition(DieselPID.timing.decode("415D6900") == ["Respecto al PMS · 0.00 °"])
        precondition(DieselPID.fuel.decode("41A20100") == ["Por cilindro · 8.00 mg/carrera"])
        precondition(DieselPID.regen.decode("418B00000000000000").isEmpty)
        precondition(DieselPID.turbo.decode("41700319").isEmpty)
        precondition(DieselPID.speed.decode("41740127100000") == ["Turbo · 100000 rpm"])
        precondition(DieselPID.geometry.decode("41710300FF000000").count == 2)
        let soot = DDEReading.soot
        precondition(soot.decode("612 F1 05 62 44 BE 03 E8 00>", car:1) == 1000)
        precondition(soot.decode("612 F1 05 62 44 BD 03 E8 00>", car:1) == nil)
        precondition(soot.decode("612F1046C1004D20000", car:2) == 1234)
        precondition(soot.decode("612F1037F2C31", car:2) == nil)
        precondition(soot.format(1234,car:2,dde:0) == "12.34 g")
        precondition(DDEReading.ash.format(1000,car:1,dde:0) == "15.26 g")
        let dist = DDEReading.distance
        precondition(dist.decode("612F110076244BF0001\r612F121E24000000000>",car:1) == 123456)
        precondition(dist.decode("612F110076244BF0001",car:1) == nil)
        precondition(dist.format(1000,car:2,dde:6) == "128.000 km")
        precondition(dist.format(123456,car:1,dde:0) == "123.456 km")
        precondition(DDEReading.injector4.request(2,extended:false) == "12042C10177D")
        precondition(DDEReading.injector1.format(32767,car:1,dde:8) == "+0.000 mg/carrera")
        precondition(DDEReading.injector1.format(32767,car:1,dde:0) == "Bruto 7FFF")
        for car in [1,2] {
            precondition(Set(DDEReading.allCases.map { $0.id(car) }).count == 7)
        }
        let uds = "612 F1 06 62 F1 50 0F 1F E8>"
        guard let found = BMWIdentity.parse(uds,kwp:false) else { fatalError("DDE 8") }
        precondition(found.scale == 8)
        precondition(BMWIdentity.parse("612F10662F1500F1F90",kwp:false)?.scale == 7)
        precondition(BMWIdentity.parse("612F10662F1500F1FF4",kwp:false)?.scale == 0)
        precondition(BMWIdentity.parse("612F10662F150FFFFFF",kwp:false) == nil)
        precondition(BMWIdentity.parse("618F10662F1500F1FE8",kwp:false) == nil)
        let kwp = "612F1103C5A80000007\r612F121803373000400\r612F122214C50200702" +
            (0x23...0x2A).map { String(format:"\r612F1%02X000000000000",$0) }.joined()
        precondition(BMWIdentity.parse(kwp,kwp:true)?.scale == 6)
        precondition(BMWIdentity.parse(String(kwp.dropLast(20)),kwp:true) == nil)
        let saved = Garage(file:file)
        saved.identify(v)
        precondition(saved.rememberDDE(found,vin:v))
        saved.identify("VSS12345678901234")
        precondition(!saved.rememberDDE(found,vin:v))
        let reload = Garage(file:file)
        precondition(reload.cars.first { $0.vin == v }?.dde?.scale == 8)
        precondition(reload.cars.first { $0.vin == "VSS12345678901234" }?.dde == nil)
        print("Garage tests passed including ELM and PID checks")
    }
}
