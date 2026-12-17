@preconcurrency import CoreBluetooth
import Foundation
import Observation

@MainActor
@Observable
final class ELM327BluetoothManager: NSObject {
    enum ConnectionState: Equatable {
        case idle, scanning, connecting, configuring, connected, failed(String)

        var title: String {
            switch self {
            case .idle: return "Sin conectar"
            case .scanning: return "Buscando ELM327…"
            case .connecting: return "Conectando…"
            case .configuring: return "Configurando adaptador…"
            case .connected: return "Centralita conectada"
            case .failed(let reason): return reason
            }
        }
    }

    private(set) var state: ConnectionState = .idle
    private(set) var peripherals: [CBPeripheral] = []
    private(set) var metrics: [String: LiveMetric] = [:]
    private(set) var isBluetoothReady = false

    private var central: CBCentralManager!
    private var activePeripheral: CBPeripheral?
    private var writeCharacteristic: CBCharacteristic?
    private var notifyCharacteristic: CBCharacteristic?
    private var commandQueue: [String] = []
    private var currentCommand: String?
    private var responseBuffer = ""
    @ObservationIgnored private var schedule = ReadingSchedule()
    @ObservationIgnored private var paused = false
    @ObservationIgnored private var timeoutTask: Task<Void,Never>?
    @ObservationIgnored private var scanTask: Task<Void,Never>?
    var readingMode = ReadingMode.balanced { didSet { if readingMode != oldValue { startPolling() } } }
    @ObservationIgnored private var connectionStart: Double?
    @ObservationIgnored private var pollTask: Task<Void, Never>?
    private var pendingServices = Set<ObjectIdentifier>()
    private var pairs: [(CBCharacteristic, CBCharacteristic)] = []
    private(set) var waitingVIN = false
    private var profile = OBDProfile(0, 0)
    private(set) var activeProtocol = ""
    private var validated = false
    private var phase = ""
    private var misses = 0
    private(set) var log = [String]()
    var title: String { state == .configuring ? phase : state.title }
    var canConnect: Bool {
        switch state { case .failed, .idle: return true; default: return false }
    }
    private func note(_ text: String) {
        log.append(text)
        if log.count > 30 { log.removeFirst() }
    }
    private func fail(_ reason: String) {
        note(reason)
        disconnect()
        state = .failed(reason)
    }

    let garage = Garage()
    private(set) var discovery = Set<Int>()
    private(set) var checked = Set<Int>()
    private(set) var diagnostic = ""
    private var scanOwner: UUID?

    func canRead(_ command: OBDCommand) -> Bool {
        guard let pid = Int(command.rawValue.suffix(2), radix: 16) else { return true }
        return !checked.contains(((pid - 1) / 32) * 32) || discovery.contains(pid)
    }

    var available: [String] {
        var list = OBDCommand.allCases.filter { canRead($0) }.map(\.metricID)
        if canRead(.baro) && canRead(.intakePressure) { list.append("boost") }
        return list
    }

    func choose(_ car: Car) {
        guard !waitingVIN, state == .connected, garage.active == nil else { return }
        var copy = car
        copy.last = Date()
        if checked.count == 3 { copy.available = available }
        if garage.save(copy) { garage.active = copy.id; applyProfile() }
    }

    func applyProfile() {
        guard var car = garage.current else { return }
        interval = car.interval
        selected = Set(LiveMetric.channels.map(\.id)).subtracting(car.hidden.components(separatedBy: ","))
        if checked.count == 3 && car.available != available {
            car.available = available
            garage.save(car)
        }
    }

    private(set) var identity: BMWIdentity?
    private(set) var identityStatus = ""
    private var identifyingVIN: String?
    private var idAddress = false
    private var idFlow = false
    private var idCleanup = false

    private func identifyBMW(_ vin: String) {
        guard Car.manufacturer(vin) == "BMW" || Car.manufacturer(vin) == "BMW M" else { return }
        guard activeProtocol == OBDProfile.protocols[6] else {
            identityStatus = "DDE sin confirmar · Se requiere CAN 11/500"
            return
        }
        identifyingVIN = vin
        testingBMW = true
        idAddress = false
        idFlow = false
        idCleanup = false
        identityStatus = "Identificando DDE…"
        enqueue(["ATH1","ATSH6F1","ATCRA612","ATCAF0","120322F150"])
    }

    private func handleIdentity(_ command: String, _ raw: String, vin: String) {
        let answer = raw.uppercased().trimmingCharacters(in: CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: ">")))
        if idCleanup {
            guard answer == "OK" else { fail("No se pudo restaurar OBD tras identificar la DDE. Vuelve a conectar."); return }
            if command == "ATCAF1" {
                identifyingVIN = nil
                testingBMW = false
            }
            return
        }
        if command.hasPrefix("AT") && answer == "OK" {
            if command == "ATCEA12" { idAddress = true }
            if command == "ATFCSM1" { idFlow = true }
            return
        }
        if command == "120322F150" || command == "1A80" {
            if let detected = BMWIdentity.parse(raw,kwp:command == "1A80") {
                identity = detected
                identityStatus = detected.name
                if !garage.rememberDDE(detected,vin:vin) { identityStatus += " · sin guardar" }
                if profile.car != 0 && ((detected.scale == 6) != (profile.car == 2)) {
                    identityStatus += " · Revisa el perfil BMW"
                }
            } else if command == "120322F150" && !answer.isEmpty && !answer.contains("62F150") && !answer.contains("62 F1 50") {
                commandQueue = ["ATCAF1","ATCEA12","ATFCSH6F1","ATFCSD12300000","ATFCSM1","1A80"]
                return
            }
        }
        if identity == nil { identityStatus = "DDE sin confirmar en esta conexión" }
        idCleanup = true
        commandQueue = (idFlow ? ["ATFCSM0"] : []) + (idAddress ? ["ATCEA"] : []) + restoreBMW
    }

    private(set) var ddeLive = false
    private(set) var ddeNotice = ""
    private(set) var ddeRaw: [DDEReading:UInt32] = [:]
    private(set) var ddeDates: [DDEReading:Date] = [:]
    private var extended = false
    private var flow = false
    private var restoring = false
    private var ddeCycle: [String] {
        DDEReading.allCases.filter { $0 != .distance || profile.car == 2 || (extended && flow) }
            .map { $0.request(profile.car,extended: extended) }
    }
    func startDDE() {
        guard canTestBMW, dieselLive, !testingBMW, scanOwner == nil, !waitingVIN else { return }
        testingBMW = true
        ddeLive = true
        extended = false
        flow = false
        restoring = false
        ddeRaw = [:]
        ddeDates = [:]
        ddeNotice = "Preparando el adaptador…"
        commandQueue.removeAll()
        var setup = ["ATH1","ATSH6F1","ATCRA612"]
        if profile.car == 1 { setup += ["ATCEA12","ATFCSH6F1","ATFCSD12300000","ATFCSM1"] }
        else { setup.append("ATCAF0") }
        enqueue(setup)
    }

    func stopDDE() {
        guard ddeLive else { return }
        ddeLive = false
        restoring = true
        commandQueue.removeAll()
        if flow || currentCommand == "ATFCSM1" { commandQueue.append("ATFCSM0") }
        if extended || currentCommand == "ATCEA12" { commandQueue.append("ATCEA") }
        enqueue(restoreBMW)
    }

    private func processDDE(_ command: String, _ response: String) {
        let answer = response.uppercased().trimmingCharacters(in: CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: ">")))
        if answer.isEmpty {
            fail("Sin respuesta del adaptador durante la consulta BMW. Vuelve a conectar.")
            return
        }
        if command.hasPrefix("AT") {
            if answer == "OK" {
                if command == "ATCEA12" { extended = true }
                if command == "ATFCSM1" { flow = true }
            } else if command == "ATCEA12" {
                commandQueue = ["ATCAF0"]
                ddeNotice = "Sin dirección extendida. Distancia no disponible."
            } else if command.hasPrefix("ATFC") {
                commandQueue.removeAll()
                ddeNotice = "El adaptador no confirmó el control de flujo para la distancia."
            } else {
                ddeNotice = "Adaptador incompatible con " + command
                stopDDE()
                return
            }
            if commandQueue.isEmpty {
                if profile.car == 2 || flow { ddeNotice = "" }
                schedule = ReadingSchedule()
            }
        } else if let field = DDEReading.allCases.first(where: { $0.request(profile.car,extended: extended) == command }) {
            let value = field.decode(response,car: profile.car)
            if ddeRaw[field] != value { ddeRaw[field] = value }
            if value == nil { schedule.retry[command] = max(5,schedule.retry[command] ?? 0) }
            ddeDates[field] = Date()
        }
    }

    private(set) var testingBMW = false
    private(set) var bmwResults: [String] = []
    var bmwCar: Int { profile.car }
    var canTestBMW: Bool {
        if let identity, (identity.scale == 6) != (profile.car == 2) { return false }
        return state == .connected && profile.car != 0 && activeProtocol == OBDProfile.protocols[6]
    }
    private let restoreBMW = ["ATSH7DF","ATAR","ATH0","ATCAF1"]
    func testBMW() {
        guard canTestBMW, !testingBMW, scanOwner == nil, !waitingVIN else { return }
        testingBMW = true
        bmwResults = []
        let ids = BMWProbe.ids(profile.car).map { "120322" + $0 }
        commandQueue.removeAll()
        enqueue(["ATCAF0","ATH1","ATSH6F1","ATCRA612"] + ids + restoreBMW)
    }

    private(set) var dieselLive = false
    private(set) var dieselValues: [DieselPID:[String]] = [:]
    private(set) var dieselTime: [DieselPID:Date] = [:]
    private(set) var issues: [DieselPID:String] = [:]
    private(set) var trigger: Double?
    private(set) var regeneration: Bool?
    private(set) var notice = ""
    private var lastRegen: Bool?
    private var pressureDates: [String:Double] = [:]
    private var probed = Set<DieselPID>()
    func retryDiesel() {
        guard dieselLive, !testingBMW else { return }
        probed.removeAll()
        schedule = ReadingSchedule()
        startPolling()
    }
    func setDiesel(_ on: Bool) {
        dieselLive = on && state == .connected && !waitingVIN && !testingBMW
        dieselValues.removeAll()
        dieselTime.removeAll()
        issues.removeAll()
        probed.removeAll()
        trigger = nil
        regeneration = nil
        lastRegen = nil
        notice = ""
        guard !waitingVIN, !testingBMW else { return }
        commandQueue.removeAll { $0.hasPrefix("01") && !["0160","0180","01A0"].contains($0) }
        schedule = ReadingSchedule()
        startPolling()
    }
    private var dieselQueries: [String] {
        let extra = DieselPID.allCases.filter { discovery.contains($0.number) || !probed.contains($0) }.map(\.rawValue)
        let basic = [OBDCommand.engineRPM,.intakePressure,.baro,.rail,.pedal].filter { canRead($0) }.map(\.rawValue)
        return extra + basic
    }

    func readCodes() {
        guard !testingBMW else { return }
        guard state == .connected, let id = garage.active, scanOwner == nil else { return }
        scanOwner = id
        diagnostic = "Leyendo averías…"
        commandQueue.insert("03", at: 0)
        sendNextCommandIfPossible()
    }

    var interval = 2.5 { didSet { if interval != oldValue { startPolling() } } }
    var selected = Set(LiveMetric.channels.map(\.id)) { didSet { if selected != oldValue { startPolling() } } }
    private(set) var names: [UUID: String] = [:]
    private(set) var signal: [UUID: Int] = [:]
    private var sequence = 0

    func setBackground(_ background: Bool) {
        guard background != paused else { return }
        paused = background
        if background {
            pollTask?.cancel()
            stopSearch()
        } else {
            schedule = ReadingSchedule()
            sendNextCommandIfPossible()
        }
    }

    func stopSearch() {
        scanTask?.cancel()
        central.stopScan()
        if state == .scanning { state = .idle }
    }

    override init() {
        super.init()
        central = CBCentralManager(delegate: self, queue: .main)
    }

    func scan() {
        guard !paused else { return }
        scanTask?.cancel()
        guard central.state == .poweredOn else {
            state = .failed("Activa el Bluetooth del iPhone")
            return
        }
        peripherals.removeAll()
        names.removeAll()
        signal.removeAll()
        state = .scanning
        scanTask = Task { @MainActor [weak self] in
            do { try await Task.sleep(for: .seconds(15)) } catch { return }
            if self?.state == .scanning { self?.stopSearch() }
        }
        central.scanForPeripherals(withServices: nil, options: [CBCentralManagerScanOptionAllowDuplicatesKey: false])
    }

    func connect(to peripheral: CBPeripheral) {
        stopSearch()
        activePeripheral = peripheral
        log.removeAll()
        connectionStart = ProcessInfo.processInfo.systemUptime
        note("Conexión BLE iniciada")
        sequence += 1
        let token = sequence
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(10))
            guard let self, self.sequence == token, self.state == .connecting else { return }
            self.fail("El adaptador no ofrece un canal BLE compatible.")
        }
        state = .connecting
        central.connect(peripheral)
    }

    func disconnect() {
        pendingServices.removeAll()
        pairs.removeAll()
        validated = false
        waitingVIN = false
        misses = 0
        garage.active = nil
        identity = nil
        identifyingVIN = nil
        identityStatus = ""
        ddeLive = false
        restoring = false
        ddeNotice = ""
        ddeRaw = [:]
        ddeDates = [:]
        dieselLive = false
        dieselValues.removeAll()
        dieselTime.removeAll()
        issues.removeAll()
        probed.removeAll()
        trigger = nil
        regeneration = nil
        lastRegen = nil
        notice = ""
        checked.removeAll()
        pressureDates.removeAll()
        discovery.removeAll()
        diagnostic = ""
        scanOwner = nil
        stopSearch()
        pollTask?.cancel()
        timeoutTask?.cancel()
        schedule = ReadingSchedule()
        sequence += 1
        writeCharacteristic = nil
        notifyCharacteristic = nil
        responseBuffer = ""
        commandQueue.removeAll()
        currentCommand = nil
        if let activePeripheral { central.cancelPeripheralConnection(activePeripheral) }
        activePeripheral = nil
        metrics.removeAll()
        activeProtocol = ""
        testingBMW = false
        bmwResults = []
        state = .idle
    }

    private func enqueue(_ commands: [String]) {
        commandQueue.append(contentsOf: commands)
        sendNextCommandIfPossible()
    }

    private func sendNextCommandIfPossible() {
        guard !paused, currentCommand == nil else { return }
        if commandQueue.isEmpty { startPolling(); return }
        guard let peripheral = activePeripheral, let characteristic = writeCharacteristic else { return }
        let command = commandQueue.removeFirst()
        sequence += 1
        let token = sequence
        currentCommand = command
        responseBuffer = ""
        let payload = Data((command + "\r").utf8)
        let type: CBCharacteristicWriteType = characteristic.properties.contains(.writeWithoutResponse) ? .withoutResponse : .withResponse
        peripheral.writeValue(payload, for: characteristic, type: type)

        timeoutTask?.cancel()
        timeoutTask = Task { @MainActor [weak self] in
            let seconds = command == "0100" && self?.state == .configuring ? 9 : (command == "03" || command == "0902" || command == "1A80" ? 5 : 2)
            do { try await Task.sleep(for: .seconds(seconds)) } catch { return }
            guard self?.sequence == token, self?.currentCommand == command else { return }
            self?.schedule.record(command,at:ProcessInfo.processInfo.systemUptime,failed:true)
            self?.invalidate(command)
            self?.currentCommand = nil
            self?.handleReply(command, "")
            self?.sendNextCommandIfPossible()
        }
    }

    private func tryPair() {
        sequence += 1
        let token = sequence
        currentCommand = nil
        commandQueue.removeAll()
        responseBuffer = ""
        guard !pairs.isEmpty, let peripheral = activePeripheral else {
            fail("Bluetooth disponible, pero el ELM327 no responde.")
            return
        }
        let (tx, rx) = pairs.removeFirst()
        writeCharacteristic = tx
        notifyCharacteristic = rx
        state = .configuring
        phase = "Bluetooth conectado · Verificando ELM327…"
        note("TX " + tx.uuid.uuidString + " · RX " + rx.uuid.uuidString)
        if rx.isNotifying { enqueue(["ATI"]); return }
        peripheral.setNotifyValue(true, for: rx)
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(2))
            guard let self, self.sequence == token else { return }
            self.tryPair()
        }
    }

    private func handleReply(_ command: String, _ response: String) {
        let reply = response.uppercased()
        let status = ["NO DATA","UNABLE TO CONNECT","CAN ERROR","BUS ERROR","STOPPED","?"].first { reply.contains($0) }
        let summary = response.isEmpty ? "Sin respuesta" : (status ?? "Respuesta recibida")
        if command == "0100", let start = connectionStart {
            note(String(format:"Consulta 0100 · %.2f s desde BLE",ProcessInfo.processInfo.systemUptime - start))
        }
        if state != .connected || command == "0902" || command == "03" || misses > 0 { note(command + " · " + summary) }
        if command == "ATI" {
            guard ELMCheck.adapter(response) else { tryPair(); return }
            validated = true
            waitingVIN = true
            phase = "ELM327 detectado · Buscando centralita…"
            let prefs = UserDefaults.standard
            let car = prefs.integer(forKey: "obdProfile")
            profile = OBDProfile(car, prefs.integer(forKey: "obdProtocol_\(car)"))
            activeProtocol = ""
            testingBMW = false
            bmwResults = []
            note(OBDProfile.cars[profile.car] + " · " + profile.setup)
            enqueue(["ATD", "ATE0", "ATL0", "ATH0", profile.setup, "0100", "010C", "010D", "ATDPN", "0105", "0902"])
            return
        }
        if let vin = identifyingVIN {
            handleIdentity(command,response,vin:vin)
            return
        }
        if restoring {
            if restoreBMW.contains(command) || ["ATCEA","ATFCSM0"].contains(command) {
                guard reply.trimmingCharacters(in: CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: ">"))) == "OK" else {
                    fail("No se pudo restaurar el modo OBD. Vuelve a conectar.")
                    return
                }
                if command == "ATCAF1" { restoring = false; testingBMW = false }
            }
            return
        }
        if ddeLive && !command.hasPrefix("01") {
            processDDE(command,response)
            return
        }
        if testingBMW && command.hasPrefix("120322") {
            let id = String(command.suffix(4))
            let result = BMWProbe.decode(id, response) ?? (status ?? "Sin lectura válida")
            bmwResults.append(id + " · " + result)
            return
        }
        if testingBMW && command.hasPrefix("AT") {
            if reply.trimmingCharacters(in: CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: ">"))) != "OK" {
                if response.isEmpty || restoreBMW.contains(command) {
                    fail("No se pudo confirmar la configuración del ELM327. Vuelve a conectar.")
                } else {
                    bmwResults.append("Adaptador incompatible con " + command)
                    commandQueue = restoreBMW
                }
            } else if command == "ATCAF1" { testingBMW = false }
            return
        }
        if command == "ATDPN" {
            if state == .configuring {
                fail("ELM327 detectado, sin respuesta OBD válida. Comprueba el contacto.")
                return
            }
            if let n = OBDProfile.detected(response) {
                if profile.number != 0 && profile.number != n {
                    fail("El adaptador usa otro protocolo. Prueba Automático.")
                    return
                }
                activeProtocol = OBDProfile.protocols[n]
                note(activeProtocol)
            } else { activeProtocol = "Sin confirmar" }
            return
        }
        if command.hasPrefix("ATSP") && !reply.contains("OK") {
            if command == "ATSPA6" { commandQueue.insert("ATSP0", at: 0) }
            else { fail("El ELM327 no confirmó el protocolo. Revisa Ajustes.") }
            return
        }
        if command.hasPrefix("AT") && response.isEmpty {
            fail("El ELM327 dejó de responder durante el inicio.")
            return
        }
        if let pid = DieselPID(rawValue: command) {
            if dieselLive {
                let values = pid.decode(response)
                probed.insert(pid)
                if !values.isEmpty { discovery.insert(pid.number) }
                issues[pid] = values.isEmpty ? (response.isEmpty ? "Sin respuesta" : status ?? "Trama incompleta o sin campos válidos") : nil
                if pid == .regen {
                    trigger = nil
                    regeneration = nil
                    if let row = OBDReply.lines(response).first(where: { $0.count == 9 && $0.starts(with: [65,139]) }) {
                        if row[2] & 16 != 0 { trigger = Double(row[4])*100/255 }
                        if row[2] & 1 != 0 {
                            let active = row[3] & 1 != 0
                            if let previous = lastRegen, previous != active {
                                notice = (active ? "Regeneración iniciada · " : "Regeneración terminada · ") + Date().formatted(date: .omitted, time: .standard)
                            }
                            lastRegen = active
                            regeneration = active
                        }
                    }
                }
                if dieselValues[pid] != values { dieselValues[pid] = values }
                if values.isEmpty { schedule.retry[command] = max(5,schedule.retry[command] ?? 0) }
                dieselTime[pid] = Date()
            }
            return
        }
        let live = OBDCommand(rawValue: command)
        var metric: LiveMetric?
        if let live, let bytes = ELMCheck.payload(response, pid: command) {
            metric = live.metric(from: bytes)
        }
        if let metric {
            if let start = connectionStart {
                note(String(format:"Primera lectura · %.2f s",ProcessInfo.processInfo.systemUptime - start))
                connectionStart = nil
            }
            if metrics[metric.id]?.value != metric.value { metrics[metric.id] = metric }
            if command == "010B" || command == "0133" { pressureDates[command] = ProcessInfo.processInfo.systemUptime }
            misses = 0
            if state == .configuring {
                state = .connected
                note("Centralita confirmada · " + command)
                startPolling()
            }
        } else if live != nil && state == .connected {
            invalidate(command)
            misses += 1
            if misses >= 5 && metrics.isEmpty {
                fail("Sin lecturas válidas. Comprueba el contacto y los parámetros.")
                return
            }
        }
        switch command {
        case "0100", "0120", "0140", "0160", "0180", "01A0":
            guard let base = Int(command.suffix(2), radix: 16),
                  let supported = OBDReply.supported(response, base: base) else {
                if command == "0100" && state == .configuring {
                    phase = "Probando RPM y velocidad…"
                }
                return
            }
            if state == .configuring {
                state = .connected
                note("Centralita confirmada · 0100")
                startPolling()
            }
            if base >= 96 {
                discovery.formUnion(supported)
                if base < 160 && supported.contains(base+32) {
                    commandQueue.insert(base == 96 ? "0180" : "01A0", at: 0)
                }
                return
            }
            if base == 64 && profile.car != 0 && supported.contains(96) {
                commandQueue.insert("0160", at: 0)
            }
            checked.insert(base)
            discovery.formUnion(supported)
            if base < 64 {
                if supported.contains(base + 32) {
                    commandQueue.insert(base == 0 ? "0120" : "0140", at: commandQueue.firstIndex(of: "0902") ?? commandQueue.count)
                } else {
                    checked.formUnion(base == 0 ? [32,64] : [64])
                }
            }
        case "0902":
            waitingVIN = false
            guard state == .connected else { return }
            if let vin = OBDReply.vin(response) {
                garage.identify(vin)
                if garage.current?.vin == vin { identifyBMW(vin) }
            }
            applyProfile()
        case "03":
            defer { scanOwner = nil }
            guard var car = garage.current, car.id == scanOwner, let codes = OBDReply.faults(response) else {
                diagnostic = "Sin respuesta válida de diagnóstico."
                return
            }
            car.history.insert(ScanRecord(codes: codes), at: 0)
            diagnostic = garage.save(car) ? (codes.isEmpty ? "Sin códigos almacenados" : codes.joined(separator: " · ")) : garage.message
        default: break
        }
    }

    private func startPolling() {
        pollTask?.cancel()
        guard !paused, state == .connected, commandQueue.isEmpty, currentCommand == nil,
              !waitingVIN, !testingBMW || ddeLive else { return }
        let queries: [String]
        if ddeLive { queries = ddeCycle }
        else if dieselLive { queries = dieselQueries }
        else {
            queries = profile.order(OBDCommand.allCases.filter { command in
                canRead(command) && (selected.contains(command.metricID) ||
                    (selected.contains("boost") && (command == .baro || command == .intakePressure)))
            }.map(\.rawValue))
        }
        let now = ProcessInfo.processInfo.systemUptime
        guard let (command,due) = schedule.next(queries,now:now,mode:readingMode,base:interval) else { return }
        pollTask = Task { @MainActor [weak self] in
            if due > now {
                do { try await Task.sleep(for: .seconds(due-now)) } catch { return }
            }
            guard !Task.isCancelled, let self, !self.paused, self.state == .connected,
                  self.commandQueue.isEmpty, self.currentCommand == nil else { return }
            self.enqueue([command])
        }
    }

    private func invalidate(_ raw: String) {
        guard let command = OBDCommand(rawValue: raw) else { return }
        metrics[command.metricID] = nil
        if command == .baro || command == .intakePressure { pressureDates[raw] = nil; metrics["boost"] = nil }
    }

    private func consumeResponse(_ text: String) {
        responseBuffer += text
        guard responseBuffer.contains(">") else { return }
        let response = responseBuffer
        responseBuffer = ""
        timeoutTask?.cancel()
        let sentCommand = currentCommand
        currentCommand = nil
        defer { sendNextCommandIfPossible() }

        guard let sentCommand else { return }
        let upper = response.uppercased()
        let failed = upper.contains("7F22") || upper.contains("7F 22") || upper.contains("NO DATA") || upper.contains("ERROR") || upper.contains("STOPPED") || upper.contains("UNABLE") || upper.contains("?")
        schedule.record(sentCommand,at:ProcessInfo.processInfo.systemUptime,failed:failed)
        handleReply(sentCommand, response)
        if (sentCommand == "010B" || sentCommand == "0133"), let map = metrics["intakePressure"], let baro = metrics["0133"], baro.value > 0 {
            guard let a = pressureDates["010B"], let b = pressureDates["0133"], abs(a-b) <= 10 else {
                metrics["boost"] = nil
                return
            }
            let boost = LiveMetric.boost(map.value, baro.value)
            if metrics["boost"]?.value != boost.value { metrics["boost"] = boost }
        }
    }

}

extension ELM327BluetoothManager: @MainActor CBCentralManagerDelegate {
    func centralManagerDidUpdateState(_ central: CBCentralManager) {
        isBluetoothReady = central.state == .poweredOn
        if central.state != .poweredOn { disconnect(); state = .failed("Bluetooth no disponible") }
    }

    func centralManager(_ central: CBCentralManager, didDiscover peripheral: CBPeripheral, advertisementData: [String : Any], rssi RSSI: NSNumber) {
        guard state == .scanning, (advertisementData[CBAdvertisementDataIsConnectable] as? NSNumber)?.boolValue != false else { return }
        let name = (advertisementData[CBAdvertisementDataLocalNameKey] as? String) ?? peripheral.name ?? ""
        names[peripheral.identifier] = name
        signal[peripheral.identifier] = RSSI.intValue
        guard !peripherals.contains(where: { $0.identifier == peripheral.identifier }) else { return }
        peripherals.append(peripheral)
    }

    func centralManager(_ central: CBCentralManager, didConnect peripheral: CBPeripheral) {
        guard activePeripheral === peripheral else { return }
        peripheral.delegate = self
        peripheral.discoverServices(nil)
    }

    func centralManager(_ central: CBCentralManager, didFailToConnect peripheral: CBPeripheral, error: Error?) {
        guard activePeripheral === peripheral else { return }
        state = .failed("No se pudo conectar al adaptador")
    }

    func centralManager(_ central: CBCentralManager, didDisconnectPeripheral peripheral: CBPeripheral, error: Error?) {
        guard activePeripheral?.identifier == peripheral.identifier else { return }
        activePeripheral = nil
        disconnect()
        state = .idle
    }
}

extension ELM327BluetoothManager: @MainActor CBPeripheralDelegate {
    func peripheral(_ peripheral: CBPeripheral, didDiscoverServices error: Error?) {
        guard activePeripheral === peripheral else { return }
        guard error == nil else { state = .failed("No se encontraron servicios BLE"); return }
        let services = (peripheral.services ?? []).filter { !["1800","1801","180A","180F","180D","1812"].contains($0.uuid.uuidString) }
        pendingServices = Set(services.map { ObjectIdentifier($0) })
        if services.isEmpty { fail("Sin servicio serie BLE compatible."); return }
        services.forEach { peripheral.discoverCharacteristics(nil, for: $0) }
    }

    func peripheral(_ peripheral: CBPeripheral, didDiscoverCharacteristicsFor service: CBService, error: Error?) {
        guard activePeripheral === peripheral else { return }
        guard pendingServices.remove(ObjectIdentifier(service)) != nil else { return }
        let chars = service.characteristics ?? []
        let tx = chars.filter { $0.properties.contains(.write) || $0.properties.contains(.writeWithoutResponse) }
        let rx = chars.filter { $0.properties.contains(.notify) || $0.properties.contains(.indicate) }
        for writer in tx {
            for reader in rx { pairs.append((writer,reader)) }
        }
        guard pendingServices.isEmpty else { return }
        func score(_ pair: (CBCharacteristic,CBCharacteristic)) -> Int {
            let tx = pair.0.uuid.uuidString, rx = pair.1.uuid.uuidString
            if tx.hasPrefix("6E400002") && rx.hasPrefix("6E400003") { return 100 }
            if ["FFF2","FFE2","FF02"].contains(tx) && ["FFF1","FFE1","FF01"].contains(rx) { return 90 }
            if tx == "FFE1" && rx == "FFE1" { return 85 }
            return pair.0 === pair.1 ? 2 : 1
        }
        pairs.sort { score($0) > score($1) }
        pairs = Array(pairs.prefix(5))
        tryPair()
    }

    func peripheral(_ peripheral: CBPeripheral, didUpdateNotificationStateFor characteristic: CBCharacteristic, error: Error?) {
        guard activePeripheral === peripheral, characteristic === notifyCharacteristic,
              !validated, currentCommand == nil else { return }
        guard error == nil, characteristic.isNotifying else { tryPair(); return }
        enqueue(["ATI"])
    }

    func peripheral(_ peripheral: CBPeripheral, didWriteValueFor characteristic: CBCharacteristic, error: Error?) {
        guard activePeripheral === peripheral, characteristic === writeCharacteristic, error != nil else { return }
        if validated { fail("Error de escritura BLE.") } else { tryPair() }
    }

    func peripheral(_ peripheral: CBPeripheral, didUpdateValueFor characteristic: CBCharacteristic, error: Error?) {
        guard activePeripheral === peripheral else { return }
        guard characteristic === notifyCharacteristic, error == nil, let data = characteristic.value, let text = String(data: data, encoding: .utf8) else { return }
        consumeResponse(text)
    }
}
