import SwiftUI
import PhotosUI

struct GarageBanner: View {
    @Bindable var manager: ELM327BluetoothManager
    @Binding var showing: Bool
    var body: some View {
        VStack(spacing: 8) {
            Button { showing = true } label: {
                Label(manager.garage.current?.title ?? "Mi garaje", systemImage: "car.2.fill")
            }.buttonStyle(.bordered)
            if manager.state == .connected {
                if !manager.identityStatus.isEmpty { Text(manager.identityStatus).font(.caption.bold()) }
                if manager.waitingVIN { Text("Identificando vehículo…").font(.caption) }
                else if manager.garage.current == nil {
                    Text("Sin VIN válido. Elige o añade un coche en Mi garaje.").font(.caption)
                } else {
                    Button("Leer averías") { manager.readCodes() }
                    if !manager.diagnostic.isEmpty { Text(manager.diagnostic).font(.caption) }
                }
                Text(manager.checked.count == 3 ? "\(manager.available.count) parámetros compatibles" : "Compatibilidad parcial · Se intentarán las lecturas restantes").font(.caption)
            }
            if !manager.garage.message.isEmpty { Text(manager.garage.message).foregroundStyle(.red) }
        }
    }
}

struct GarageScreen: View {
    @Environment(\.dismiss) private var dismiss
    @Bindable var manager: ELM327BluetoothManager
    @State private var edit: Car?
    var body: some View {
        NavigationStack {
            List {
                Section {
                    Button("Añadir coche", systemImage: "plus.circle") { edit = Car() }
                    if manager.garage.cars.isEmpty {
                        Text("Conecta el adaptador con el contacto puesto. Si el coche facilita su VIN, aparecerá aquí automáticamente.")
                    }
                }
                ForEach(manager.garage.cars.sorted { ($0.last ?? .distantPast) > ($1.last ?? .distantPast) }) { car in
                    Section {
                        Button { edit = car } label: {
                            HStack {
                                if let image = UIImage(contentsOfFile: car.photo.path) {
                                    Image(uiImage: image).resizable().scaledToFill().frame(width: 68, height: 54).clipShape(RoundedRectangle(cornerRadius: 9))
                                } else { Image(systemName: "car.fill").font(.title2) }
                                VStack(alignment: .leading) {
                                    Text(car.title).font(.headline)
                                    if let id = car.dde { Text(id.name + " · " + id.code).font(.caption.monospaced()) }
                                    if !car.engine.isEmpty { Text(car.engine) }
                                    Text(car.vin.isEmpty ? "Sin VIN" : "VIN · " + String(car.vin.suffix(6))).font(.caption)
                                    if let date = car.last { Text(date.formatted()).font(.caption) }
                                }
                                Spacer()
                                Image(systemName: "chevron.right")
                            }
                        }
                        if manager.garage.active == car.id { Text("Vehículo conectado").foregroundStyle(.green) }
                        else if manager.state == .connected && !manager.waitingVIN && manager.garage.active == nil {
                            Button("Usar en esta conexión") { manager.choose(car); dismiss() }
                        }
                    }
                }
            }
            .navigationTitle("Mi garaje")
            .toolbar { Button("Cerrar") { dismiss() } }
            .sheet(item: $edit) { car in CarEditor(manager: manager, draft: car) }
        }
    }
}

private struct CarEditor: View {
    @Environment(\.dismiss) private var dismiss
    @Bindable var manager: ELM327BluetoothManager
    @State var draft: Car
    @State private var picked: PhotosPickerItem?
    @State private var photo: Data?
    @State private var error = ""

    private func field(_ key: WritableKeyPath<Car, String?>) -> Binding<String> {
        Binding(get: { draft[keyPath: key] ?? "" }, set: { draft[keyPath: key] = $0 })
    }

    private func save() {
        var car = manager.garage.cars.first { $0.id == draft.id } ?? draft
        car.vin = draft.vin.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        let concurrent = car.decodedVIN != nil && draft.decodedVIN == nil
        if !concurrent || !draft.make.isEmpty { car.make = draft.make.trimmingCharacters(in: .whitespacesAndNewlines) }
        if !concurrent || !draft.model.isEmpty { car.model = draft.model.trimmingCharacters(in: .whitespacesAndNewlines) }
        if !concurrent || !draft.engine.isEmpty { car.engine = draft.engine }
        for key in [\Car.year, \Car.displacement, \Car.power, \Car.fuel, \Car.engineCode, \Car.transmission] {
            if !concurrent || draft[keyPath: key] != nil { car[keyPath: key] = draft[keyPath: key] }
        }
        guard !car.vin.isEmpty || !car.make.isEmpty || !car.model.isEmpty else { error = "Indica el VIN, la marca o el modelo."; return }
        guard manager.garage.save(car) else { error = manager.garage.message; return }
        if let photo {
            do { try photo.write(to: car.photo, options: [.atomic, .completeFileProtectionUnlessOpen]) }
            catch { self.error = "Ficha guardada. No se pudo guardar la foto."; return }
        }
        dismiss()
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("Vehículo") {
                    if let image = photo.flatMap({ UIImage(data: $0) }) ?? UIImage(contentsOfFile: draft.photo.path) {
                        Image(uiImage: image).resizable().scaledToFit().frame(maxHeight: 180)
                    }
                    PhotosPicker("Elegir foto", selection: $picked, matching: .images)
                    TextField("Marca", text: $draft.make)
                    TextField("Modelo", text: $draft.model)
                    TextField("Motorización", text: $draft.engine)
                    TextField("VIN opcional · 17 caracteres", text: $draft.vin)
                        .textInputAutocapitalization(.characters).autocorrectionDisabled()
                        .disabled(manager.garage.cars.contains { $0.id == draft.id && !$0.vin.isEmpty })
                    if !error.isEmpty { Text(error).foregroundStyle(.red) }
                }
                Section("Ficha técnica") {
                    TextField("Año modelo", text: field(\.year)).keyboardType(.numberPad)
                    TextField("Cilindrada (cm³)", text: field(\.displacement)).keyboardType(.numberPad)
                    TextField("Potencia (CV)", text: field(\.power)).keyboardType(.numberPad)
                    TextField("Combustible", text: field(\.fuel))
                    TextField("Código o modelo de motor", text: field(\.engineCode))
                    TextField("Transmisión", text: field(\.transmission))
                    if draft.decodedVIN != nil { Text("Datos de NHTSA vPIC y de tu ficha. Revisa los valores antes de usarlos.").font(.caption) }
                }
                if !draft.available.isEmpty {
                    Section("Parámetros compatibles en la última detección") {
                        ForEach(LiveMetric.channels.filter { draft.available.contains($0.id) }) { Text($0.title) }
                    }
                }
                Section("Historial de averías") {
                    if draft.history.isEmpty { Text("Pulsa Leer averías con el coche conectado para guardar un diagnóstico.") }
                    ForEach(draft.history) { record in
                        VStack(alignment: .leading) {
                            Text(record.date.formatted()).font(.caption)
                            Text(record.codes.isEmpty ? "Sin códigos almacenados" : record.codes.joined(separator: " · "))
                        }
                    }
                }
            }
            .navigationTitle("Ficha del coche")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancelar") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("Guardar") { save() } }
            }
            .task(id: picked) {
                guard let picked else { return }
                guard let data = try? await picked.loadTransferable(type: Data.self),
                      let image = UIImage(data: data), let thumb = await image.byPreparingThumbnail(ofSize: CGSize(width: 960, height: 960))
                else { error = "No se pudo leer la foto."; return }
                photo = thumb.jpegData(compressionQuality: 0.8)
            }
        }
    }
}
