import SwiftUI

struct DashboardView: View {
    @Bindable var bluetooth: ELM327BluetoothManager
    @Bindable var settings: AppSettings
    @State private var showingDevices = false
    @State private var showingSettings = false
    @State private var demoMetrics: [LiveMetric] = []
    private var metrics: [LiveMetric] {
        let source = settings.isDemoMode ? demoMetrics : Array(bluetooth.metrics.values)
        return source.filter { settings.isMetricEnabled($0.id) }.sorted { $0.title < $1.title }
    }
    var body: some View {
        NavigationStack {
            ScrollView { VStack(spacing: 20) {
                connectionCard
                if metrics.isEmpty { ContentUnavailableView("Conecta el ELM327", systemImage: "car.fill", description: Text(settings.isDemoMode ? "Activa medidores en Ajustes." : "O activa el modo demo.")) }
                else { LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 14) { ForEach(metrics) { MetricCard(metric: $0) } } }
            }.padding() }
            .background(Color(uiColor: .systemGroupedBackground)).navigationTitle("Mi coche")
            .toolbar { ToolbarItem(placement: .topBarTrailing) { Button { showingSettings = true } label: { Image(systemName: "gearshape") } } }
            .sheet(isPresented: $showingDevices) { DeviceListView(bluetooth: bluetooth) }
            .sheet(isPresented: $showingSettings) { SettingsView(settings: settings) }
            .task { while !Task.isCancelled { if settings.isDemoMode { demoMetrics = LiveMetric.demo }; try? await Task.sleep(for: .seconds(settings.refreshInterval)) } }
        }
    }
    private var connectionCard: some View { HStack { Image(systemName: settings.isDemoMode ? "play.circle.fill" : "bluetooth").font(.title2).foregroundStyle(settings.isDemoMode ? .orange : .blue); VStack(alignment: .leading) { Text(settings.isDemoMode ? "Modo demo activo" : bluetooth.state.title).font(.headline); Text(settings.isDemoMode ? "Datos simulados" : "Adaptador OBD-II Bluetooth LE").font(.caption).foregroundStyle(.secondary) }; Spacer(); if settings.isDemoMode { Button("Detener demo") { settings.isDemoMode = false }.buttonStyle(.bordered) } else { Button("Conectar") { showingDevices = true }.buttonStyle(.borderedProminent) } }.padding().background(.background, in: RoundedRectangle(cornerRadius: 18)) }
}
private struct MetricCard: View { let metric: LiveMetric; var body: some View { VStack(alignment: .leading) { Image(systemName: metric.symbol).foregroundStyle(.blue); Spacer(); Text(metric.formattedValue).font(.system(size: 30, weight: .bold, design: .rounded)); Text(metric.unit).foregroundStyle(.secondary); Text(metric.title).font(.caption).foregroundStyle(.secondary) }.frame(maxWidth: .infinity, minHeight: 140, alignment: .leading).padding().background(.background, in: RoundedRectangle(cornerRadius: 18)) } }
