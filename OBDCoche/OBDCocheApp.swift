import SwiftUI

@main
struct OBDCocheApp: App {
    @State private var bluetooth = ELM327BluetoothManager()

    var body: some Scene {
        WindowGroup {
            DashboardView(bluetooth: bluetooth)
        }
    }
}
