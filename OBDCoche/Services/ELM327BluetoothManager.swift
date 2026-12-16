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
            case .connected: return "Conectado"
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
    private var pollTask: Task<Void, Never>?
    private var hasConfiguredELM = false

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
        guard state == .connected, garage.active == nil else { return }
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

    func readCodes() {
        guard state == .connected, let id = garage.active, scanOwner == nil else { return }
        scanOwner = id
        diagnostic = "Leyendo averías…"
        commandQueue.insert("03", at: 0)
        sendNextCommandIfPossible()
    }

    var interval = 2.5
    var selected = Set(LiveMetric.channels.map(\.id))
    private(set) var names: [UUID: String] = [:]
    private(set) var signal: [UUID: Int] = [:]
    private var sequence = 0

    func stopSearch() {
        central.stopScan()
        if state == .scanning { state = .idle }
    }

    override init() {
        super.init()
        central = CBCentralManager(delegate: self, queue: .main)
    }

    func scan() {
        guard central.state == .poweredOn else {
            state = .failed("Activa el Bluetooth del iPhone")
            return
        }
        peripherals.removeAll()
        names.removeAll()
        signal.removeAll()
        state = .scanning
        central.scanForPeripherals(withServices: nil, options: [CBCentralManagerScanOptionAllowDuplicatesKey: false])
    }

    func connect(to peripheral: CBPeripheral) {
        central.stopScan()
        activePeripheral = peripheral
        hasConfiguredELM = false
        state = .connecting
        central.connect(peripheral)
    }

    func disconnect() {
        garage.active = nil
        checked.removeAll()
        discovery.removeAll()
        diagnostic = ""
        scanOwner = nil
        stopSearch()
        pollTask?.cancel()
        sequence += 1
        writeCharacteristic = nil
        notifyCharacteristic = nil
        responseBuffer = ""
        commandQueue.removeAll()
        currentCommand = nil
        if let activePeripheral { central.cancelPeripheralConnection(activePeripheral) }
        activePeripheral = nil
        metrics.removeAll()
        state = .idle
    }

    private func enqueue(_ commands: [String]) {
        commandQueue.append(contentsOf: commands)
        sendNextCommandIfPossible()
    }

    private func sendNextCommandIfPossible() {
        guard currentCommand == nil, !commandQueue.isEmpty, let peripheral = activePeripheral, let characteristic = writeCharacteristic else { return }
        let command = commandQueue.removeFirst()
        sequence += 1
        let token = sequence
        currentCommand = command
        responseBuffer = ""
        let payload = Data((command + "\r").utf8)
        let type: CBCharacteristicWriteType = characteristic.properties.contains(.write) ? .withResponse : .withoutResponse
        peripheral.writeValue(payload, for: characteristic, type: type)

        Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(["0100","0902","03"].contains(command) ? 12 : 3))
            guard self?.sequence == token, self?.currentCommand == command else { return }
            self?.invalidate(command)
            self?.currentCommand = nil
            self?.handleReply(command, "")
            self?.sendNextCommandIfPossible()
        }
    }

    private func configureELM() {
        state = .configuring
        enqueue(["ATZ", "ATE0", "ATL0", "ATS0", "ATH0", "ATSP0", "0100", "0902"])
    }

    private func handleReply(_ command: String, _ response: String) {
        switch command {
        case "0100", "0120", "0140":
            guard let base = Int(command.suffix(2), radix: 16),
                  let supported = OBDReply.supported(response, base: base) else { return }
            checked.insert(base)
            discovery.formUnion(supported)
            if base < 64 {
                if supported.contains(base + 32) {
                    commandQueue.insert(base == 0 ? "0120" : "0140", at: 0)
                } else {
                    checked.formUnion(base == 0 ? [32,64] : [64])
                }
            }
        case "0902":
            guard state == .configuring else { return }
            if let vin = OBDReply.vin(response) { garage.identify(vin) }
            applyProfile()
            state = .connected
            startPolling()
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
        pollTask = Task { @MainActor [weak self] in
            guard let self else { return }
            while !Task.isCancelled, self.state == .connected {
                if self.commandQueue.isEmpty && self.currentCommand == nil {
                    let queries = OBDCommand.allCases.filter { command in
                        self.canRead(command) && (self.selected.contains(command.metricID) ||
                        (self.selected.contains("boost") && (command == .baro || command == .intakePressure)))
                    }
                    self.enqueue(queries.map(\.rawValue))
                }
                try? await Task.sleep(for: .seconds(max(1, self.interval)))
            }
        }
    }

    private func invalidate(_ raw: String) {
        guard let command = OBDCommand(rawValue: raw) else { return }
        metrics[command.metricID] = nil
        if command == .baro || command == .intakePressure { metrics["boost"] = nil }
    }

    private func consumeResponse(_ text: String) {
        responseBuffer += text
        guard responseBuffer.contains(">") else { return }
        let response = responseBuffer
        responseBuffer = ""
        let sentCommand = currentCommand
        currentCommand = nil
        defer { sendNextCommandIfPossible() }

        guard let sentCommand else { return }
        handleReply(sentCommand, response)
        invalidate(sentCommand)
        guard let command = OBDCommand(rawValue: sentCommand),
              let bytes = parsePIDResponse(response, expectedPID: sentCommand) else { return }
        if let metric = command.metric(from: bytes) { metrics[metric.id] = metric }
        if let map = metrics["intakePressure"], let baro = metrics["0133"], baro.value > 0 {
            metrics["boost"] = .boost(map.value, baro.value)
        }
    }

    private func parsePIDResponse(_ response: String, expectedPID: String) -> [UInt8]? {
        let compact = response.uppercased().components(separatedBy: CharacterSet.alphanumerics.inverted).joined()
        let modePID = "41" + String(expectedPID.dropFirst(2))
        guard let range = compact.range(of: modePID) else { return nil }
        let payload = String(compact[range.upperBound...])
        var bytes: [UInt8] = []
        var index = payload.startIndex
        while payload.distance(from: index, to: payload.endIndex) >= 2 {
            let end = payload.index(index, offsetBy: 2)
            guard let byte = UInt8(payload[index..<end], radix: 16) else { break }
            bytes.append(byte)
            index = end
        }
        return bytes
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
        peripheral.services?.forEach { peripheral.discoverCharacteristics(nil, for: $0) }
    }

    func peripheral(_ peripheral: CBPeripheral, didDiscoverCharacteristicsFor service: CBService, error: Error?) {
        guard activePeripheral === peripheral else { return }
        guard error == nil, let characteristics = service.characteristics else { return }
        for characteristic in characteristics {
            if characteristic.properties.contains(.notify) || characteristic.properties.contains(.indicate) {
                notifyCharacteristic = notifyCharacteristic ?? characteristic
                peripheral.setNotifyValue(true, for: characteristic)
            }
            if characteristic.properties.contains(.write) || characteristic.properties.contains(.writeWithoutResponse) {
                writeCharacteristic = writeCharacteristic ?? characteristic
            }
        }
        guard writeCharacteristic != nil, notifyCharacteristic != nil, !hasConfiguredELM else { return }
        hasConfiguredELM = true
        configureELM()
    }

    func peripheral(_ peripheral: CBPeripheral, didUpdateValueFor characteristic: CBCharacteristic, error: Error?) {
        guard activePeripheral === peripheral else { return }
        guard error == nil, let data = characteristic.value, let text = String(data: data, encoding: .utf8) else { return }
        consumeResponse(text)
    }
}
