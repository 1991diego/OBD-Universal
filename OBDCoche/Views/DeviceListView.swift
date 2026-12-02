import SwiftUI

struct DeviceListView: View {
    @Environment(\.dismiss) private var dismiss
    @Bindable var bluetooth: ELM327BluetoothManager

    var body: some View {
        NavigationStack {
            List {
                Section {
                    if bluetooth.peripherals.isEmpty {
                        HStack { Spacer(); ProgressView("Buscando dispositivos BLE…"); Spacer() }
                    } else {
                        ForEach(bluetooth.peripherals, id: \.identifier) { peripheral in
                            Button {
                                bluetooth.connect(to: peripheral)
                                dismiss()
                            } label: {
                                HStack {
                                    Image(systemName: "car.fill").foregroundStyle(.blue)
                                    Text(peripheral.name ?? "Dispositivo BLE sin nombre")
                                    Spacer()
                                    Image(systemName: "chevron.right").font(.caption).foregroundStyle(.tertiary)
                                }
                            }
                            .foregroundStyle(.primary)
                        }
                    }
                } header: {
                    Text("Selecciona tu ELM327")
                } footer: {
                    Text("Enchufa el adaptador, activa el contacto del coche y espera unos segundos. El nombre puede variar según la marca.")
                }
            }
            .navigationTitle("Conectar adaptador")
            .toolbar { ToolbarItem(placement: .topBarTrailing) { Button("Cerrar") { dismiss() } } }
            .onAppear { bluetooth.scan() }
        }
    }
}
