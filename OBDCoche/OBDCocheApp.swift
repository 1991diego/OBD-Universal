import SwiftUI

@main
struct OBDCocheApp: App {
    @UIApplicationDelegateAdaptor(RotationDelegate.self) private var delegate
    @State private var settings = AppSettings()
    @State private var bluetooth = ELM327BluetoothManager()

    var body: some Scene {
        WindowGroup {
            DashboardView(bluetooth: bluetooth, settings: settings)
                .modifier(ScreenPolicy(manager: bluetooth, settings: settings))
        }
    }
}

final class RotationDelegate: NSObject, UIApplicationDelegate {
    static var mask: UIInterfaceOrientationMask {
        switch UserDefaults.standard.string(forKey: "screenMode") {
        case "vertical": return .portrait
        case "horizontal": return .landscape
        default: return .allButUpsideDown
        }
    }

    func application(_ application: UIApplication, supportedInterfaceOrientationsFor window: UIWindow?) -> UIInterfaceOrientationMask {
        Self.mask
    }
}

private struct ScreenPolicy: ViewModifier {
    let manager: ELM327BluetoothManager
    let settings: AppSettings
    @Environment(\.scenePhase) private var phase
    @AppStorage("screenMode") private var mode = "auto"
    @AppStorage("stayOn") private var stayOn = false
    @State private var rotationFailed = false

    private func rotate() {
        guard let scene = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }).first(where: { $0.activationState == .foregroundActive }) else { return }
        var controller = scene.keyWindow?.rootViewController
        while let current = controller {
            current.setNeedsUpdateOfSupportedInterfaceOrientations()
            controller = current.presentedViewController
        }
        let requested = mode
        scene.requestGeometryUpdate(.iOS(interfaceOrientations: RotationDelegate.mask)) { _ in
            Task { @MainActor in
                if requested == mode && requested != "auto" { mode = "auto"; rotationFailed = true }
            }
        }
    }

    func body(content: Content) -> some View {
        let awake = stayOn && phase == .active && manager.state == .connected && !settings.isDemoMode
        content
            .onChange(of: mode, initial: true) { _, _ in rotate() }
            .onChange(of: phase) { _, value in if value == .active { rotate() } }
            .onChange(of: awake, initial: true) { _, value in UIApplication.shared.isIdleTimerDisabled = value }
            .onDisappear { UIApplication.shared.isIdleTimerDisabled = false }
            .alert("No se pudo fijar la orientación", isPresented: $rotationFailed) { Button("Aceptar") {} } message: { Text("Se ha restaurado el giro automático.") }
    }
}
