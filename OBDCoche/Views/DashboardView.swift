import SwiftUI
import CoreBluetooth

struct DashboardView: View {
    @Bindable var bluetooth: ELM327BluetoothManager
    @Bindable var settings: AppSettings
    @State private var devices = false
    @State private var options = false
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
        return LiveMetric.channels.filter { !muted.contains($0.id) && (settings.isDemoMode || bluetooth.state != .connected || bluetooth.available.contains($0.id)) }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 16) {
                    Text(settings.isDemoMode ? "DEMO · Datos simulados" : bluetooth.state.title)
                        .font(.headline).foregroundStyle(settings.isDemoMode ? Color.orange : Color.primary)
                    HStack {
                        Button(settings.isDemoMode ? "Salir de demo" : "Probar demo") {
                            settings.isDemoMode.toggle()
                        }.buttonStyle(.borderedProminent)
                        if !settings.isDemoMode {
                            Button(bluetooth.state == .idle ? "Conectar" : "Desconectar") {
                                switch bluetooth.state {
                                case .idle, .failed: bluetooth.disconnect(); devices = true
                                default: bluetooth.disconnect()
                                }
                            }.buttonStyle(.bordered)
                        }
                    }
                    if !settings.isDemoMode {
                        GarageBanner(manager: bluetooth, showing: $showGarage)
                    }
                    Button("Elegir parámetros · \(channels.count) de 22") { options = true }
                    if !settings.isDemoMode {
                        Text("— Sin lectura. La disponibilidad depende del vehículo.").font(.caption).foregroundStyle(.secondary)
                    }
                    let data = settings.isDemoMode ? LiveMetric.simulation(elapsed) : bluetooth.metrics
                    LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 12) {
                        ForEach(channels) { item in
                            VStack(alignment: .leading, spacing: 6) {
                                Text(item.title).font(.subheadline).lineLimit(2).frame(minHeight: 40, alignment: .topLeading)
                                Text(data[item.id]?.value.formatted(.number.precision(.fractionLength(item.unit == "bar" ? 2 : ["rpm", "km/h", "s", "%"].contains(item.unit) ? 0 : 1))) ?? "—")
                                    .font(.title.bold()).monospacedDigit().minimumScaleFactor(0.6).lineLimit(1)
                                Text(item.unit).font(.caption).foregroundStyle(.secondary)
                            }.frame(maxWidth: .infinity, alignment: .leading).padding()
                                .background(.background, in: RoundedRectangle(cornerRadius: 16))
                        }
                    }
                }.padding()
            }
            .background(Color(uiColor: .systemGroupedBackground))
            .navigationTitle("Mi coche")
            .toolbar { Button("Ajustes") { options = true } }
            .sheet(isPresented: $devices) { AdapterPicker(manager: bluetooth) }
            .sheet(isPresented: $options) { ChannelPicker(settings: settings, hidden: selection, refresh: refresh, allowed: settings.isDemoMode || bluetooth.state != .connected ? nil : bluetooth.available) }
            .sheet(isPresented: $showGarage) { GarageScreen(manager: bluetooth) }
            .onChange(of: channels, initial: true) { _, _ in bluetooth.selected = Set(channels.map(\.id)) }
            .onChange(of: refresh.wrappedValue, initial: true) { _, v in bluetooth.interval = v }
            .task(id: settings.isDemoMode) {
                guard settings.isDemoMode else { return }
                bluetooth.disconnect()
                elapsed = 0
                while !Task.isCancelled {
                    do { try await Task.sleep(for: .milliseconds(500)) } catch { return }
                    elapsed += 0.5
                }
            }
        }
    }
}

private struct ChannelPicker: View {
    @Environment(\.dismiss) private var dismiss
    @Bindable var settings: AppSettings
    @Binding var hidden: String
    @Binding var refresh: Double
    let allowed: [String]?
    var body: some View {
        NavigationStack {
            Form {
                Section("Datos") {
                    Toggle("Modo demo", isOn: $settings.isDemoMode)
                    Picker("Intervalo de consulta", selection: $refresh) {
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
                Button("Restablecer ajustes") { hidden = ""; refresh = 2.5; settings.reset() }
            }.navigationTitle("Ajustes").toolbar { Button("Listo") { dismiss() } }
        }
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
