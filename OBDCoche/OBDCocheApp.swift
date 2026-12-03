import SwiftUI

@main
struct OBDCocheApp: App {
    @State private var settings = AppSettings()
    @State private var bluetooth: ELM327BluetoothManager

    init() {
        let settings = AppSettings()
        _settings = State(initialValue: settings)
        _bluetooth = State(initialValue: ELM327BluetoothManager(settings: settings))
    }

    var body: some Scene {
        WindowGroup {
            DashboardView(bluetooth: bluetooth, settings: settings)
        }
    }
}
