import SwiftUI
import Combine
import UIKit
import CoreBluetooth

struct DashboardView: View {
    @Bindable var bluetooth: ELM327BluetoothManager
    @Bindable var settings: AppSettings
    @State private var diesel = false
    @State private var devices = false
    @State private var options = false
    @Environment(\.scenePhase) private var phase
    @AppStorage("appearance38") private var appearance = "Sistema"
    @AppStorage("readingMode38") private var readingMode = ReadingMode.balanced
    @State private var elapsed = 0.0
    @State private var showGarage = false
    @AppStorage("hiddenChannels") private var globalHidden = ""
    @AppStorage("demoHidden") private var demoHidden = ""
    private var hidden: String {
        if settings.isDemoMode { return demoHidden }
        return bluetooth.garage.current?.hidden ?? globalHidden
    }
    private var selection: Binding<String> {
        Binding(get: { hidden }, set: { value in
            if settings.isDemoMode { demoHidden = value }
            else if var car = bluetooth.garage.current {
                car.hidden = value
                bluetooth.garage.save(car)
            } else { globalHidden = value }
        })
    }
    private var refresh: Binding<Double> {
        Binding(get: { bluetooth.garage.current?.interval ?? settings.refreshInterval }, set: { value in
            if var car = bluetooth.garage.current, !settings.isDemoMode {
                car.interval = value
                bluetooth.garage.save(car)
            } else { settings.refreshInterval = value }
        })
    }

    private var channels: [LiveMetric] {
        let muted = Set(hidden.components(separatedBy: ","))
        let available: Set<String>? = settings.isDemoMode || bluetooth.state != .connected ? nil : Set(bluetooth.available)
        return LiveMetric.channels.filter { !muted.contains($0.id) && available?.contains($0.id) != false }
    }

    @Environment(\.verticalSizeClass) private var vertical
    @State private var expanded = false
    private var wide: Bool { vertical == .compact }
    private var instruments: some View {
                    let data = settings.isDemoMode ? LiveMetric.simulation(elapsed) : nil
                    return LazyVGrid(columns: Array(repeating: GridItem(.flexible()), count: wide ? 4 : 2), spacing: 12) {
                        ForEach(channels) { item in
                            InstrumentCard(title:item.title, unit:item.unit, value:data == nil ? bluetooth.metrics[item.id]?.value : data?[item.id]?.value, wide:wide, expanded:expanded).equatable()
                        }
                    }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 16) {
                    if expanded {
                        HStack {
                            Text(settings.isDemoMode ? "DEMO · Datos simulados" : bluetooth.title).font(.caption.bold())
                            Spacer()
                            Button("Salir de pantalla completa", systemImage: "arrow.down.right.and.arrow.up.left") { expanded = false }
                                .labelStyle(.iconOnly).frame(width: 44, height: 44)
                        }
                    } else {
                    Text(settings.isDemoMode ? "DEMO · Datos simulados" : bluetooth.title)
                        .font(.headline).foregroundStyle(settings.isDemoMode ? Color.orange : Color.primary)
                    HStack {
                        Button(settings.isDemoMode ? "Salir de demo" : "Probar demo") {
                            settings.isDemoMode.toggle()
                        }.buttonStyle(.borderedProminent)
                        if !settings.isDemoMode {
                            Button(bluetooth.canConnect ? "Conectar" : "Desconectar") {
                                switch bluetooth.state {
                                case .idle, .failed: bluetooth.disconnect(); devices = true
                                default: bluetooth.disconnect()
                                }
                            }.buttonStyle(.bordered)
                        }
                    }
                    if !settings.isDemoMode {
                        GarageBanner(manager: bluetooth, showing: $showGarage)
                        DieselButton(manager: bluetooth, presented: $diesel)
                    }
                    Button("Elegir parámetros · \(channels.count) de 22") { options = true }
                    if !settings.isDemoMode {
                        Text("— Sin lectura. La disponibilidad depende del vehículo.").font(.caption).foregroundStyle(.secondary)
                    }
                    }
                    if channels.isEmpty { Button("Seleccionar indicadores") { options = true } }
                    instruments
                }.padding()
            }
            .background(Color(uiColor: .systemGroupedBackground))
            .navigationTitle("Mi coche")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar(expanded ? .hidden : .visible, for: .navigationBar)
            .statusBarHidden(expanded)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Pantalla completa", systemImage: "arrow.up.left.and.arrow.down.right") { expanded = true }.labelStyle(.iconOnly)
                }
                if !expanded {
                    ToolbarItem(placement: .bottomBar) {
                        Button { options = true } label: {
                            Label("Ajustes",systemImage:"gearshape").labelStyle(.titleAndIcon)
                        }
                    }
                }
            }
            .modifier(AutomaticVIN(manager: bluetooth, demo: settings.isDemoMode))
            .sheet(isPresented: $devices) { AdapterPicker(manager: bluetooth) }
            .sheet(isPresented: $options) { ChannelPicker(manager: bluetooth, settings: settings, hidden: selection, refresh: refresh, allowed: settings.isDemoMode || bluetooth.state != .connected ? nil : bluetooth.available) }
            .sheet(isPresented: $showGarage) { GarageScreen(manager: bluetooth) }
            .onChange(of: channels, initial: true) { _, _ in bluetooth.selected = Set(channels.map(\.id)) }
            .onChange(of: refresh.wrappedValue, initial: true) { _, v in bluetooth.interval = v }
        }
        .preferredColorScheme(appearance == "Claro" ? .light : (appearance == "Oscuro" ? .dark : nil))
        .onChange(of: readingMode,initial:true) { _, value in bluetooth.readingMode = value }
        .onChange(of: phase,initial:true) { _, value in
            bluetooth.setBackground(value == .background)
            if value == .active && devices && bluetooth.canConnect { bluetooth.scan() }
        }
        .onChange(of: settings.isDemoMode,initial:true) { _, demo in
            if demo { bluetooth.disconnect(); elapsed = 0 }
        }
        .task(id: settings.isDemoMode && phase == .active && !options ? readingMode.rawValue : "") {
            guard settings.isDemoMode, phase == .active, !options else { return }
            let step = readingMode.demoStep
            while !Task.isCancelled {
                do { try await Task.sleep(for: .seconds(step)) } catch { return }
                elapsed += step
            }
        }
    }
}

private struct InstrumentCard: View, Equatable {
    let title: String
    let unit: String
    let value: Double?
    let wide: Bool
    let expanded: Bool
    var body: some View {
        let digits = unit == "bar" ? 2 : (["rpm","km/h","s","%"].contains(unit) ? 0 : 1)
        VStack(alignment:.leading,spacing:6) {
            Text(title).font(.subheadline).lineLimit(2).frame(minHeight:wide ? 32 : 40,alignment:.topLeading)
            Text(value?.formatted(.number.precision(.fractionLength(digits))) ?? "—")
                .font(.system(size:wide || expanded ? 38 : 28,weight:.bold,design:.rounded))
                .monospacedDigit().minimumScaleFactor(0.6).lineLimit(1)
            Text(unit).font(.caption).foregroundStyle(.secondary)
        }.frame(maxWidth:.infinity,alignment:.leading).padding(wide ? 10 : 16)
            .background(Color(uiColor:.secondarySystemGroupedBackground),in:RoundedRectangle(cornerRadius:18))
    }
}

private struct ChannelPicker: View {
    let manager: ELM327BluetoothManager
    @Environment(\.dismiss) private var dismiss
    @Bindable var settings: AppSettings
    @Binding var hidden: String
    @Binding var refresh: Double
    @AppStorage("appearance38") private var appearance = "Sistema"
    @AppStorage("readingMode38") private var readingMode = ReadingMode.balanced
    @AppStorage("screenMode") private var mode = "auto"
    @AppStorage("stayOn") private var stayOn = false
    @AppStorage("vinPermission") private var permission = "ask"
    let allowed: [String]?
    var body: some View {
        NavigationStack {
            Form {
                Section("OBD Universal") {
                    LabeledContent("Versión", value: Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "—")
                    LabeledContent("Compilación", value: Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "—")
                    DisclosureGroup("Diagnóstico de conexión") {
                        Text(manager.title)
                        Text(manager.log.isEmpty ? "Sin intentos en esta sesión" : manager.log.joined(separator: "\n"))
                            .font(.caption.monospaced()).textSelection(.enabled)
                    }
                }
                Section("Apariencia") {
                    Picker("Apariencia", selection:$appearance) {
                        ForEach(["Sistema","Claro","Oscuro"],id:\.self) { Text($0).tag($0) }
                    }.pickerStyle(.segmented)
                }
                Section("Rendimiento y batería") {
                    Picker("Modo",selection:$readingMode) {
                        ForEach(ReadingMode.allCases,id:\.self) { Text($0.rawValue).tag($0) }
                    }.pickerStyle(.segmented)
                    Text(readingMode == .eco ? "Reduce las consultas para ahorrar batería." : (readingMode == .fast ? "Lecturas más frecuentes según la velocidad del adaptador. Puede consumir más batería." : "Prioriza RPM, velocidad y turbo con menos consultas a los sensores lentos.")).font(.footnote).foregroundStyle(.secondary)
                }
                Section {
                    NavigationLink("Comparar consumo de batería") { BatteryLab(manager:manager) }
                }
                ProtocolOptions(manager: manager)
                BMWReadings(manager: manager)
                Section("Pantalla") {
                    Picker("Orientación", selection: $mode) {
                        Text("Automática").tag("auto")
                        Text("Vertical").tag("vertical")
                        Text("Horizontal").tag("horizontal")
                    }
                    Toggle("Mantener encendida al conectar", isOn: $stayOn)
                }
                Section("Identificación por VIN") {
                    Text("Al permitirlo, se enviará el VIN de cada coche nuevo a la NHTSA (EE. UU.) para consultar su ficha. La cobertura europea es parcial.").font(.caption)
                    Picker("Consulta en Internet", selection: $permission) {
                        Text("Preguntar").tag("ask")
                        Text("Permitir automáticamente").tag("allow")
                        Text("Desactivada").tag("deny")
                    }
                }
                Section("Datos") {
                    Toggle("Modo demo", isOn: $settings.isDemoMode)
                    Picker("Intervalo base de otros sensores", selection: $refresh) {
                        Text("1 s").tag(1.0)
                        Text("2,5 s").tag(2.5)
                        Text("5 s").tag(5.0)
                    }
                    Text("Turbo estimado en bar = (admisión absoluta − presión atmosférica) / 100, con ambas lecturas en kPa.").font(.caption)
                }
                Section("Parámetros") {
                    Button("Mostrar todos") { hidden = "" }
                    Button("Solo RPM, velocidad y turbo") {
                        hidden = LiveMetric.channels.map(\.id).filter { !["rpm", "speed", "boost"].contains($0) }.joined(separator: ",")
                    }
                    ForEach(LiveMetric.channels) { c in
                        Toggle(c.title + " · " + c.unit + (allowed?.contains(c.id) == false ? " (no disponible)" : ""), isOn: Binding(get: {
                            !hidden.components(separatedBy: ",").contains(c.id)
                        }, set: { enabled in
                            var ids = Set(hidden.split(separator: ",").map(String.init))
                            if enabled { ids.remove(c.id) } else { ids.insert(c.id) }
                            hidden = ids.sorted().joined(separator: ",")
                        }))
                    }
                }
                Button("Restablecer ajustes") { appearance = "Sistema"; readingMode = .balanced; hidden = ""; refresh = 2.5; mode = "auto"; stayOn = false; permission = "ask"; for id in OBDProfile.cars.indices { UserDefaults.standard.removeObject(forKey: "obdProtocol_\(id)") }; UserDefaults.standard.removeObject(forKey: "obdProfile"); settings.reset() }
            }.navigationTitle("Ajustes").toolbar { Button("Listo") { dismiss() } }
        }.preferredColorScheme(appearance == "Claro" ? .light : (appearance == "Oscuro" ? .dark : nil))
    }
}

private struct AdapterPicker: View {
    @Environment(\.dismiss) private var dismiss
    @Bindable var manager: ELM327BluetoothManager
    @State private var all = false
    private var devices: [CBPeripheral] {
        manager.peripherals.filter { device in
            let name = (manager.names[device.identifier] ?? "").uppercased()
            return all || ["OBD", "ELM", "VLINK", "VEEPEAK", "CARISTA", "VGATE", "KONNWEI"].contains { name.contains($0) }
        }.sorted { (manager.signal[$0.identifier] ?? -128) > (manager.signal[$1.identifier] ?? -128) }
    }
    var body: some View {
        NavigationStack {
            List {
                Toggle("Mostrar todos los BLE", isOn: $all)
                Text(manager.state.title)
                if devices.isEmpty { Text("Si tu adaptador tiene otro nombre, activa Mostrar todos los BLE.") }
                ForEach(devices, id: \.identifier) { device in
                    Button {
                        manager.connect(to: device)
                        dismiss()
                    } label: {
                        let name = manager.names[device.identifier] ?? ""
                        VStack(alignment: .leading) {
                            Text(name.isEmpty ? "Sin nombre" : name)
                            Text(String(device.identifier.uuidString.prefix(8)) + " · " + String(manager.signal[device.identifier] ?? 0) + " dBm").font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
                Button("Volver a buscar") { manager.stopSearch(); manager.scan() }
            }.navigationTitle("Adaptadores")
                .toolbar { Button("Cerrar") { dismiss() } }
                .onAppear { manager.scan() }.onDisappear { manager.stopSearch() }
        }
    }
}


private struct AutomaticVIN: ViewModifier {
    let manager: ELM327BluetoothManager
    let demo: Bool
    @AppStorage("vinPermission") private var permission = "ask"
    @State private var ask = false
    @State private var notice = ""
    @State private var attempt = 0

    private var pending: String {
        guard !demo, manager.state == .connected, let car = manager.garage.current,
              OBDReply.valid(car.vin), car.decodedVIN != car.vin else { return "" }
        return car.vin
    }

    func body(content: Content) -> some View {
        content
            .alert("¿Completar las fichas por Internet?", isPresented: $ask) {
                Button("Permitir para mis coches") { permission = "allow" }
                Button("Solo en el iPhone", role: .cancel) { permission = "deny" }
            } message: {
                Text("Se enviará el VIN completo de este coche y los siguientes a la NHTSA de EE. UU. para buscar el modelo y el motor. Puedes cambiarlo en Ajustes.")
            }
            .safeAreaInset(edge: .bottom) {
                if !notice.isEmpty && !pending.isEmpty && permission == "allow" {
                    HStack {
                        Text(notice).font(.caption)
                        if notice != "Consultando VIN…" { Button("Reintentar") { attempt += 1 } }
                        Button("Cerrar") { notice = "" }
                    }.padding(10).background(.regularMaterial)
                }
            }
            .task(id: pending + permission + String(attempt)) {
                let vin = pending
                notice = ""
                ask = false
                guard !vin.isEmpty else { return }
                if permission == "ask" { ask = true; return }
                guard permission == "allow" else { return }
                notice = "Consultando VIN…"
                do {
                    let data = try await VINDecoder.fetch(vin)
                    guard !Task.isCancelled, permission == "allow", pending == vin, var car = manager.garage.current else { return }
                    guard try VINDecoder.fill(&car, from: data) else { notice = "Sin datos fiables. Completa la ficha en el garaje."; return }
                    notice = manager.garage.save(car) ? "" : manager.garage.message
                } catch {
                    if !Task.isCancelled { notice = "No se pudo consultar la ficha. Los indicadores siguen disponibles." }
                }
            }
    }
}

private struct ProtocolOptions: View {
    let manager: ELM327BluetoothManager
    @AppStorage("obdProfile") private var car = 0

    var body: some View {
        Section("Conexión OBD") {
            Picker("Perfil", selection: $car) {
                ForEach(OBDProfile.cars.indices, id: \.self) { i in
                    Text(OBDProfile.cars[i]).tag(i)
                }
            }.pickerStyle(.navigationLink)
            ProtocolChoice(car: car).id(car)
            if manager.state == .connected && !manager.activeProtocol.isEmpty {
                LabeledContent("Protocolo activo", value: manager.activeProtocol)
            }
            Text("Elige el perfil antes de conectar. Cada perfil recuerda su protocolo. Si ya estás conectado, desconecta y vuelve a conectar.").font(.footnote)
        }
    }
}

private struct ProtocolChoice: View {
    let car: Int
    @AppStorage private var choice: Int
    init(car: Int) {
        self.car = car
        _choice = AppStorage(wrappedValue: 0, "obdProtocol_\(car)")
    }
    var body: some View {
        Picker("Protocolo", selection: $choice) {
            ForEach(OBDProfile.protocols.indices, id: \.self) { i in
                Text(OBDProfile.protocols[i]).tag(i)
            }
        }.pickerStyle(.navigationLink)
        if car == 1 {
            Text("Prioriza turbo y presión de combustible. En automático prueba primero CAN 11 bits a 500 kbit/s.").font(.caption)
        } else if car == 2 {
            Text("Prioriza refrigerante, caudal de aire y turbo. Empieza en automático.").font(.caption)
        }
    }
}


private struct BMWReadings: View {
    let manager: ELM327BluetoothManager
    var body: some View {
        if manager.state == .connected && manager.bmwCar != 0 {
            Section("BMW · Lectura experimental") {
                Text(OBDProfile.cars[manager.bmwCar])
                if manager.canTestBMW {
                    Button(manager.testingBMW ? "Consultando…" : "Consultar parámetros BMW") { manager.testBMW() }
                        .disabled(manager.testingBMW || manager.waitingVIN)
                    ForEach(manager.bmwResults, id: \.self) { row in Text(row).font(.caption.monospaced()) }
                    Text("Lectura puntual. Se pausa el cuadro durante la consulta. Valores orientativos según OBDb, sin validar en tu motor. Se muestra el DID y, si se reconoce, el dato hexadecimal.").font(.footnote)
                } else {
                    Text("Requiere CAN 11 bits a 500 kbit/s confirmado por el adaptador.").font(.footnote)
                }
            }
        }
    }
}

private struct DieselButton: View {
    let manager: ELM327BluetoothManager
    @Binding var presented: Bool
    var body: some View {
        if manager.state == .connected {
            Button("Diésel en directo", systemImage: "gauge.with.dots.needle.67percent") { presented = true }
                .disabled(manager.waitingVIN || manager.testingBMW)
                .sheet(isPresented: $presented) { DieselPanel(manager: manager) }
        }
    }
}

private struct FilterStatus: View {
    let manager: ELM327BluetoothManager
    var body: some View {
        Section("Filtro de partículas") {
            if let active = manager.regeneration {
                Label(manager.dieselValues[.regen]?.first ?? "DPF", systemImage: active ? "flame.fill" : "leaf.fill")
                    .foregroundStyle(active ? Color.orange : Color.green)
                    .font(.headline)
            } else {
                Text(manager.issues[.regen] ?? "Esperando estado del DPF…")
            }
            if let value = manager.trigger {
                Gauge(value: value, in: 0...100) {
                    Text("Activación normalizada")
                } currentValueLabel: {
                    Text(String(format: "%.2f %%",value))
                }.tint(.orange)
                Text("Indicador de activación de la regeneración. La masa de hollín se mide aparte.").font(.caption)
            }
            if !manager.notice.isEmpty {
                Text(manager.notice).bold().foregroundStyle(.orange)
            }
            Text("Avisos de inicio y fin mientras este panel está en directo.").font(.caption)
            Button("Volver a probar sensores") { manager.retryDiesel() }
        }
        .sensoryFeedback(.success, trigger: manager.notice) { _, value in !value.isEmpty }
    }
}

private struct DieselPanel: View {
    let manager: ELM327BluetoothManager
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        NavigationStack {
            List {
                if manager.bmwCar != 0 { DDEPanel(manager: manager) }
                if !manager.testingBMW {
                FilterStatus(manager: manager)
                Section(OBDProfile.cars[manager.bmwCar]) {
                    ForEach(["rpm","boost","intakePressure","0133","0123","0149"], id: \.self) { key in
                        if let m = manager.metrics[key] {
                            LabeledContent(m.title, value: String(format: "%.2f",m.value) + " " + m.unit)
                        }
                    }
                    Text("Solo se actualizan los datos de este panel mientras está abierto. La cantidad por cilindro es común. Las correcciones individuales requieren diagnóstico BMW.").font(.caption)
                }
                ForEach(DieselPID.allCases, id: \.self) { pid in
                    Section(pid.title + " · " + pid.rawValue) {
                        if let reason = manager.issues[pid] {
                            Text(reason).foregroundStyle(.secondary)
                        } else if let rows = manager.dieselValues[pid], let date = manager.dieselTime[pid] {
                            if rows.isEmpty { Text("Sin lectura válida") }
                            ForEach(rows, id: \.self) { row in Text(row).monospacedDigit() }
                            Text(date.formatted(.dateTime.hour().minute().second())).font(.caption).foregroundStyle(.secondary)
                        } else { ProgressView("Esperando lectura…") }
                    }
                }
                }
            }
            .navigationTitle("Diésel en directo")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("Cerrar") { dismiss() } }
        }
        .onAppear { manager.setDiesel(true) }
        .onDisappear { manager.stopDDE(); manager.setDiesel(false) }
    }
}

private struct DDEPanel: View {
    let manager: ELM327BluetoothManager
    @State private var scale = 0
    @State private var confirmed = false
    var body: some View {
        Section("BMW DDE · Experimental") {
            if let id = manager.identity, (id.scale == 6) != (manager.bmwCar == 2) {
                Text("La DDE detectada no coincide con el perfil. Cambia de perfil y vuelve a conectar.")
            } else if !manager.canTestBMW {
                Text("Se necesita CAN 11 bits a 500 kbit/s confirmado. Esta consulta no admite línea K.")
            } else if manager.ddeLive {
                Button("Volver a los PID estándar") { manager.stopDDE() }
                if manager.bmwCar == 1 {
                    if let id = manager.identity, id.scale != 0 {
                        Text(id.name + " · Escala automática")
                    } else {
                    Picker("Escala de inyectores", selection: $scale) {
                        Text("Sin confirmar").tag(0)
                        Text("DDE 7 · B47").tag(7)
                        Text("DDE 8.32").tag(8)
                    }
                    }
                    Text("Las posiciones siguen el orden de encendido y pueden diferir de la numeración física.").font(.caption)
                }
                ForEach(DDEReading.allCases, id: \.self) { item in
                    VStack(alignment: .leading, spacing: 4) {
                        Text(item.label(manager.bmwCar)).font(.subheadline)
                        if let n = manager.ddeRaw[item] {
                            Text(item.format(n,car: manager.bmwCar,dde: (manager.identity?.scale ?? 0) == 0 ? scale : (manager.identity?.scale ?? 0))).font(.title3.bold()).monospacedDigit()
                        } else {
                            Text(manager.ddeDates[item] == nil ? "—" : "Sin lectura válida").foregroundStyle(.secondary)
                        }
                        HStack {
                            Text(item.id(manager.bmwCar))
                            if let date = manager.ddeDates[item] {
                                Text(date.formatted(.dateTime.hour().minute().second()))
                            }
                        }.font(.caption.monospaced()).foregroundStyle(.secondary)
                    }
                }
            } else if manager.testingBMW {
                ProgressView("Restaurando OBD…")
            } else {
                if manager.bmwCar == 2 && manager.identity?.scale != 6 {
                    Toggle("Confirmo M47TU2 con DDE 6.0",isOn: $confirmed)
                }
                Button("Ver DPF e inyectores BMW en directo") { manager.startDDE() }
                    .disabled(manager.bmwCar == 2 && manager.identity?.scale != 6 && !confirmed)
                Text("Consulta la DDE en lugar del cuadro estándar. Valores calculados por la centralita. La compatibilidad depende de su versión y del adaptador.").font(.caption)
            }
            if !manager.ddeNotice.isEmpty { Text(manager.ddeNotice).font(.footnote) }
        }
    }
}


private struct BatteryLab: View {
    let manager: ELM327BluetoothManager
    @Environment(\.scenePhase) private var phase
    @AppStorage("batteryHistory39") private var data = Data()
    @State private var minutes = 20
    @State private var running = false
    @State private var task: Task<Void,Never>?
    @State private var previous = ReadingMode.balanced
    @State private var wasAwake = false
    @State private var wasMonitoring = false
    @State private var lowPower = false
    @State private var startLevel = 0
    @State private var endTime = Date()
    @State private var samples = [BatterySample]()
    @State private var message = ""
    private var history: [BatteryComparison] {
        (try? JSONDecoder().decode([BatteryComparison].self,from:data)) ?? []
    }
    private var ready: Bool {
        manager.state == .connected && !manager.waitingVIN && !manager.testingBMW &&
        !manager.dieselLive && !manager.selected.isEmpty && phase == .active
    }
    private var level: Int? {
        let d = UIDevice.current
        guard d.batteryState == .unplugged, (0...1).contains(d.batteryLevel) else { return nil }
        return Int((d.batteryLevel * 100).rounded())
    }
    private func finish(_ reason: String) {
        guard running else { return }
        running = false
        task?.cancel()
        task = nil
        manager.readingMode = previous
        UIApplication.shared.isIdleTimerDisabled = wasAwake
        UIDevice.current.isBatteryMonitoringEnabled = wasMonitoring
        message = reason
    }
    private func begin() {
        guard ready, !running else { return }
        previous = manager.readingMode
        wasAwake = UIApplication.shared.isIdleTimerDisabled
        wasMonitoring = UIDevice.current.isBatteryMonitoringEnabled
        lowPower = ProcessInfo.processInfo.isLowPowerModeEnabled
        running = true
        samples = []
        message = ""
        UIDevice.current.isBatteryMonitoringEnabled = true
        guard level != nil else { finish("Desconecta el cargador y comprueba que iOS indique la carga."); return }
        UIApplication.shared.isIdleTimerDisabled = true
        let modes = ReadingMode.allCases
        let offset = ((history.first.flatMap { $0.samples.first }.flatMap { sample in modes.firstIndex { $0.rawValue == sample.mode } } ?? -1) + 1) % modes.count
        task = Task { @MainActor in
            for index in modes.indices {
                guard !Task.isCancelled, running else { return }
                let mode = modes[(index+offset) % modes.count]
                guard let initial = level else { finish("Batería no disponible."); return }
                startLevel = initial
                manager.readingMode = mode
                let start = ProcessInfo.processInfo.systemUptime
                let duration = Double(minutes*60)
                endTime = Date().addingTimeInterval(duration)
                do { try await Task.sleep(for:.seconds(duration)) } catch { return }
                guard !Task.isCancelled, running else { return }
                let actual = ProcessInfo.processInfo.systemUptime - start
                guard ready, actual < duration + 5, let final = level,
                      let sample = BatterySample(mode:mode,start:initial,end:final,seconds:actual) else {
                    finish("Prueba interrumpida. No se guardó una comparación incompleta.")
                    return
                }
                samples.append(sample)
            }
            let result = BatteryComparison(id:UUID(),date:Date(),minutes:minutes,samples:samples)
            guard let encoded = try? JSONEncoder().encode(Array(([result] + history).prefix(10))) else {
                finish("No se pudo guardar la prueba."); return
            }
            data = encoded
            finish("Prueba guardada. Se ha restaurado el modo anterior.")
        }
    }
    private func results(_ rows: [BatterySample]) -> some View {
        ForEach(rows) { sample in
            VStack(alignment:.leading,spacing:4) {
                LabeledContent(sample.mode,value:"\(sample.start)% → \(sample.end)%")
                Text(sample.drop == 0 ? "Sin cambio detectable" : String(format:"%d puntos · ≈ %.1f puntos/h",sample.drop,sample.hourly))
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
    }
    var body: some View {
        List {
            Section("Comparación automática") {
                Text("Mide la descarga total del iPhone durante las lecturas OBD. Mantén el mismo brillo y evita usar otras apps. La pantalla se mantendrá encendida.").font(.footnote)
                Picker("Minutos por modo",selection:$minutes) {
                    ForEach([10,20,30,60],id:\.self) { Text("\($0)").tag($0) }
                }.disabled(running)
                if running {
                    LabeledContent("Fase \(samples.count+1) de 3", value:manager.readingMode.rawValue)
                    LabeledContent("Carga inicial",value:"\(startLevel)%")
                    LabeledContent("Tiempo restante de fase") { Text(endTime,style:.timer).monospacedDigit() }
                    ForEach(["rpm","speed","boost"],id:\.self) { key in
                        if let m = manager.metrics[key] {
                            LabeledContent(m.title,value:String(format:"%.2f",m.value) + " " + m.unit)
                        }
                    }
                    results(samples)
                    Button("Cancelar prueba",role:.destructive) { finish("Prueba cancelada.") }
                } else {
                    Button("Iniciar prueba · \(minutes*3) min") { begin() }.disabled(!ready)
                    if !ready { Text("Conecta el coche y selecciona indicadores reales para iniciar.").font(.caption) }
                }
                if !message.isEmpty { Text(message).font(.footnote) }
                Text("Permanece aquí sin cargar el teléfono. La estimación por hora es aproximada. Si los resultados son muy parecidos, repite con fases más largas.").font(.caption).foregroundStyle(.secondary)
            }
            ForEach(history) { run in
                Section(run.date.formatted(date:.abbreviated,time:.shortened) + " · \(run.minutes) min/modo") {
                    results(run.samples)
                }
            }
        }
        .navigationTitle("Batería")
        .onChange(of:ready) { _, ok in if !ok { finish("Se interrumpió la conexión o la app dejó de estar activa.") } }
        .onReceive(NotificationCenter.default.publisher(for:UIDevice.batteryStateDidChangeNotification)) { _ in
            if running && level == nil { finish("Prueba cancelada al cambiar la alimentación.") }
        }
        .onReceive(NotificationCenter.default.publisher(for:.NSProcessInfoPowerStateDidChange)) { _ in
            if running && ProcessInfo.processInfo.isLowPowerModeEnabled != lowPower { finish("Cambió el modo de bajo consumo de iOS.") }
        }
        .onDisappear { finish("Prueba cancelada.") }
    }
}
