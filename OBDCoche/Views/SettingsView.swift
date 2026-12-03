import SwiftUI

struct SettingsView: View {
    @Environment(\.dismiss) private var dismiss
    @Bindable var settings: AppSettings

    var body: some View {
        NavigationStack {
            Form {
                Section("Datos") {
                    Toggle("Modo demo", isOn: $settings.isDemoMode)
                    Picker("Actualizar cada", selection: $settings.refreshInterval) {
                        Text("1 s").tag(1.0)
                        Text("2,5 s").tag(2.5)
                        Text("5 s").tag(5.0)
                    }
                }
                Section("Medidores") {
                    Toggle("Revoluciones", isOn: $settings.showRPM)
                    Toggle("Velocidad", isOn: $settings.showSpeed)
                    Toggle("Temperaturas", isOn: $settings.showTemperatures)
                    Toggle("Carga motor", isOn: $settings.showLoad)
                    Toggle("Acelerador", isOn: $settings.showThrottle)
                    Toggle("Combustible", isOn: $settings.showFuel)
                    Toggle("Voltaje", isOn: $settings.showVoltage)
                }
                Button("Restablecer", role: .destructive) { settings.reset() }
            }
            .navigationTitle("Ajustes")
            .toolbar { Button("Cerrar") { dismiss() } }
        }
    }
}
