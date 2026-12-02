import SwiftUI

struct DashboardView: View {
    @Bindable var bluetooth: ELM327BluetoothManager
    @State private var showingDevices = false

    private var orderedMetrics: [LiveMetric] {
        bluetooth.metrics.values.sorted { $0.title < $1.title }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 20) {
                    connectionCard

                    if orderedMetrics.isEmpty {
                        ContentUnavailableView(
                            bluetooth.state == .connected ? "Esperando datos del coche" : "Conecta el ELM327",
                            systemImage: bluetooth.state == .connected ? "waveform.path.ecg" : "car.fill",
                            description: Text(bluetooth.state == .connected ? "Estamos consultando los PIDs compatibles." : "Enchufa el adaptador, pon el contacto y selecciónalo.")
                        )
                        .padding(.top, 56)
                    } else {
                        LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 14) {
                            ForEach(orderedMetrics) { MetricCard(metric: $0) }
                        }
                    }
                }
                .padding()
            }
            .background(Color(uiColor: .systemGroupedBackground))
            .navigationTitle("Mi coche")
            .sheet(isPresented: $showingDevices) {
                DeviceListView(bluetooth: bluetooth)
            }
        }
    }

    private var connectionCard: some View {
        HStack(spacing: 14) {
            Image(systemName: bluetooth.state == .connected ? "dot.radiowaves.left.and.right" : "bluetooth")
                .font(.title2)
                .foregroundStyle(bluetooth.state == .connected ? .green : .blue)
                .frame(width: 42, height: 42)
                .background(.thinMaterial, in: Circle())
            VStack(alignment: .leading, spacing: 3) {
                Text(bluetooth.state.title).font(.headline)
                Text(bluetooth.state == .connected ? "ELM327 BLE" : "Adaptador OBD-II Bluetooth LE")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            if bluetooth.state == .connected {
                Button("Desconectar") { bluetooth.disconnect() }.buttonStyle(.bordered)
            } else {
                Button("Conectar") { showingDevices = true }.buttonStyle(.borderedProminent)
            }
        }
        .padding()
        .background(.background, in: RoundedRectangle(cornerRadius: 18))
    }
}

private struct MetricCard: View {
    let metric: LiveMetric

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Image(systemName: metric.symbol).font(.title3).foregroundStyle(color)
            Spacer(minLength: 4)
            Text(metric.formattedValue).font(.system(size: 30, weight: .bold, design: .rounded))
            Text(metric.unit).font(.subheadline).foregroundStyle(.secondary)
            Text(metric.title).font(.caption).foregroundStyle(.secondary).lineLimit(1)
        }
        .frame(maxWidth: .infinity, minHeight: 140, alignment: .leading)
        .padding()
        .background(.background, in: RoundedRectangle(cornerRadius: 18))
    }

    private var color: Color {
        switch metric.tintName {
        case "orange": return .orange; case "blue": return .blue; case "red": return .red
        case "purple": return .purple; case "green": return .green; case "cyan": return .cyan
        case "teal": return .teal; case "yellow": return .yellow; default: return .mint
        }
    }
}
