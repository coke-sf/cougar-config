import AppKit
import SwiftUI

struct ContentView: View {
    @EnvironmentObject var app: AppState
    @EnvironmentObject var store: ConfigStore
    @EnvironmentObject var devices: DeviceManager

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            TabView {
                PointerTab().tabItem { Label("Puntero", systemImage: "cursorarrow.motionlines") }
                ScrollTab().tabItem { Label("Rueda", systemImage: "arrow.up.and.down") }
                ButtonsTab().tabItem { Label("Botones", systemImage: "computermouse") }
                DetectorTab().tabItem { Label("Detector", systemImage: "waveform.path.ecg") }
                InfoTab().tabItem { Label("Info", systemImage: "info.circle") }
            }
            .padding(12)
        }
        .frame(minWidth: 620, minHeight: 560)
    }

    private var header: some View {
        HStack(spacing: 12) {
            if let logo = Bundle.main.image(forResource: "logo") {
                Image(nsImage: logo).resizable().interpolation(.high).frame(width: 40, height: 40)
            } else {
                Image(systemName: "computermouse.fill").font(.system(size: 26)).foregroundStyle(.orange)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text("COUGAR \(devices.productName)").font(.headline)
                HStack(spacing: 6) {
                    Circle().fill(devices.connected ? .green : .red).frame(width: 8, height: 8)
                    Text(devices.connected ? "Conectado por USB" : "No conectado").font(.caption).foregroundStyle(.secondary)
                }
            }
            Spacer()
            Toggle("Ajustes activos", isOn: $store.config.enabled).toggleStyle(.switch)
        }
        .padding(.horizontal, 16).padding(.vertical, 12)
        .overlay(alignment: .bottom) {
            if !app.accessibilityGranted { permissionBanner }
        }
        .padding(.bottom, app.accessibilityGranted ? 0 : 44)
    }

    private var permissionBanner: some View {
        HStack {
            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.yellow)
            Text("Para invertir la rueda y reasignar botones, dale permiso de Accesibilidad.").font(.callout)
            Spacer()
            Button("Dar permiso") { app.requestAccessibility() }
        }
        .padding(8)
        .background(.yellow.opacity(0.15), in: RoundedRectangle(cornerRadius: 8))
        .padding(.horizontal, 12)
        .offset(y: 44)
    }
}

struct PointerTab: View {
    @EnvironmentObject var store: ConfigStore

    var body: some View {
        Form {
            Section {
                LabeledContent("Sensibilidad") {
                    HStack {
                        Slider(value: $store.config.sensitivity, in: 0.2...4, step: 0.05)
                        Text(String(format: "%.2f×", store.config.sensitivity)).monospacedDigit().frame(width: 52, alignment: .trailing)
                    }
                }
                Text("Multiplicador lineal solo para este mouse. 1.00× es lo que usa macOS. Si cambias el DPI con el botón del mouse, esto se suma a ese cambio.")
                    .font(.caption).foregroundStyle(.secondary)
            } header: { Text("Velocidad") }

            Section {
                Toggle("Aceleración del puntero", isOn: $store.config.accelerationEnabled)
                if store.config.accelerationEnabled {
                    LabeledContent("Curva de aceleración") {
                        HStack {
                            Slider(value: $store.config.acceleration, in: 0...3, step: 0.0625)
                            Text(String(format: "%.3f", store.config.acceleration)).monospacedDigit().frame(width: 52, alignment: .trailing)
                        }
                    }
                }
                Text(store.config.accelerationEnabled
                     ? "Moverlo rápido recorre más distancia. Es el comportamiento estándar de macOS."
                     : "Movimiento 1:1 (\"raw\"): la misma distancia física siempre mueve el cursor lo mismo. Ideal para juegos y diseño.")
                    .font(.caption).foregroundStyle(.secondary)
            } header: { Text("Aceleración") }

            Section {
                Button("Volver a los valores de macOS") { AppState.shared.resetToMacDefaults() }
            }
        }
        .formStyle(.grouped)
    }
}

struct ScrollTab: View {
    @EnvironmentObject var store: ConfigStore

    var body: some View {
        Form {
            Section {
                Toggle("Invertir rueda vertical", isOn: $store.config.reverseVertical)
                Toggle("Invertir rueda horizontal / inclinación", isOn: $store.config.reverseHorizontal)
                Text("Solo afecta a este mouse: el trackpad sigue con su propia dirección (\"natural\" o no).")
                    .font(.caption).foregroundStyle(.secondary)
            } header: { Text("Dirección") }

            Section {
                Picker("Modo", selection: $store.config.scrollMode) {
                    ForEach(ScrollMode.allCases) { Text($0.label).tag($0) }
                }
                .pickerStyle(.segmented)
                if store.config.scrollMode == .system {
                    LabeledContent("Velocidad") {
                        HStack {
                            Slider(value: $store.config.scrollAcceleration, in: 0...3, step: 0.0625)
                            Text(String(format: "%.3f", store.config.scrollAcceleration)).monospacedDigit().frame(width: 52, alignment: .trailing)
                        }
                    }
                } else {
                    Stepper("Líneas por muesca: \(store.config.scrollLines)", value: $store.config.scrollLines, in: 1...20)
                    Text("Cada clic de la rueda avanza siempre lo mismo, sin importar qué tan rápido gires.")
                        .font(.caption).foregroundStyle(.secondary)
                }
            } header: { Text("Velocidad") }
        }
        .formStyle(.grouped)
    }
}

struct ButtonsTab: View {
    @EnvironmentObject var app: AppState
    @EnvironmentObject var store: ConfigStore

    var body: some View {
        Form {
            Section {
                ForEach(app.seenButtons.sorted(), id: \.self) { button in
                    ButtonRow(button: button)
                }
            } header: {
                Text("Botones")
            } footer: {
                Text("Si tu mouse tiene más botones, presiónalos una vez y aparecerán aquí. Los botones de DPI y los que el mouse envía como teclas se configuran en su memoria interna (ver Info).")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }
}

struct ButtonRow: View {
    let button: Int
    @EnvironmentObject var store: ConfigStore
    @State private var recording = false
    @State private var monitor: Any?

    private var action: Binding<ButtonAction> {
        Binding(get: { store.action(for: button) }, set: { store.config.buttons[button] = $0 })
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Picker(buttonName(button), selection: action.kind) {
                ForEach(ActionKind.allCases) { Text($0.label).tag($0) }
            }
            if action.wrappedValue.kind == .custom {
                HStack {
                    Spacer()
                    Text(recording ? "Presiona la combinación…" : (action.wrappedValue.shortcutLabel ?? "Sin atajo"))
                        .font(.system(.body, design: .rounded)).foregroundStyle(recording ? .orange : .primary)
                    Button(recording ? "Cancelar" : "Grabar atajo") { recording ? stopRecording() : startRecording() }
                }
            }
        }
        .onDisappear(perform: stopRecording)
    }

    private func startRecording() {
        recording = true
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            var updated = action.wrappedValue
            updated.keyCode = event.keyCode
            updated.flags = cgFlags(event.modifierFlags).rawValue
            updated.shortcutLabel = shortcutLabel(event)
            action.wrappedValue = updated
            stopRecording()
            return nil
        }
    }

    private func stopRecording() {
        recording = false
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
    }

    private func cgFlags(_ flags: NSEvent.ModifierFlags) -> CGEventFlags {
        var result: CGEventFlags = []
        if flags.contains(.command) { result.insert(.maskCommand) }
        if flags.contains(.option) { result.insert(.maskAlternate) }
        if flags.contains(.control) { result.insert(.maskControl) }
        if flags.contains(.shift) { result.insert(.maskShift) }
        if flags.contains(.function) { result.insert(.maskSecondaryFn) }
        return result
    }

    private func shortcutLabel(_ event: NSEvent) -> String {
        let flags = event.modifierFlags
        var label = ""
        if flags.contains(.control) { label += "⌃" }
        if flags.contains(.option) { label += "⌥" }
        if flags.contains(.shift) { label += "⇧" }
        if flags.contains(.command) { label += "⌘" }
        let names: [UInt16: String] = [36: "↩", 48: "⇥", 49: "Espacio", 51: "⌫", 53: "⎋", 123: "←", 124: "→", 125: "↓", 126: "↑",
                                       122: "F1", 120: "F2", 99: "F3", 118: "F4", 96: "F5", 97: "F6", 98: "F7", 100: "F8",
                                       101: "F9", 109: "F10", 103: "F11", 111: "F12"]
        return label + (names[event.keyCode] ?? (event.charactersIgnoringModifiers ?? "?").uppercased())
    }
}

struct DetectorTab: View {
    @EnvironmentObject var app: AppState
    @EnvironmentObject var devices: DeviceManager

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Presiona cada botón, gira o inclina la rueda y mueve el mouse. Aquí ves la señal real que envía el Cougar.")
                .font(.callout).foregroundStyle(.secondary)
            HStack {
                Label("Movimiento acumulado  X \(devices.motion.x)   Y \(devices.motion.y)", systemImage: "move.3d")
                    .monospacedDigit()
                Spacer()
                Button("Limpiar") { devices.clearLog() }
            }
            if let error = devices.monitorError {
                HStack {
                    Text(error).font(.caption).foregroundStyle(.orange)
                    Spacer()
                    Button("Abrir ajustes") { app.openInputMonitoringSettings() }
                }
            }
            List(devices.log) { entry in
                HStack {
                    Text(entry.time, format: .dateTime.hour().minute().second()).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                    Text(entry.text)
                }
            }
            .listStyle(.bordered(alternatesRowBackgrounds: true))
        }
        .padding(8)
        .onAppear { devices.startMonitor() }
        .onDisappear { devices.stopMonitor() }
    }
}

struct InfoTab: View {
    @EnvironmentObject var app: AppState
    @EnvironmentObject var devices: DeviceManager
    @AppStorage(AppState.quitOnDisconnectKey) private var quitOnDisconnect = true
    @AppStorage(MenuIconStyle.key) private var iconStyle = MenuIconStyle.orange.rawValue

    var body: some View {
        Form {
            Section("Lo que expone el mouse (descriptor HID)") {
                row("Identificador USB", "VID 0x12CF · PID 0x0436")
                row("Botones", "5 (izq., der., rueda, 2 laterales)")
                row("Rueda vertical", "Sí, 8 bits por evento")
                row("Rueda horizontal", "Sí (AC Pan)")
                row("Movimiento X/Y", "16 bits por eje (−32768 a 32767)")
                row("Interfaz de teclado", "Sí: macros y teclas enviadas desde la memoria del mouse")
                row("Configuración interna", "Reportes privados de Cougar (DPI, RGB, polling, macros)")
            }
            Section("Valores aplicados ahora (este mouse)") {
                row("Aceleración", devices.liveValues["HIDMouseAcceleration"].map { $0.hasPrefix("-") ? "Desactivada" : $0 } ?? "—")
                row("Aceleración de rueda", devices.liveValues["HIDMouseScrollAcceleration"] ?? "—")
                row("Resolución supuesta (DPI)", devices.liveValues["HIDPointerResolution"] ?? "—")
                row("Intercepción de rueda/botones", app.tapRunning ? "Activa" : "Inactiva (falta permiso)")
            }
            Section {
                Text("El DPI, la iluminación y la tasa de sondeo se guardan dentro del mouse y solo se cambian con COUGAR UIX (Windows) o con el botón DPI del propio mouse. Cougar no publica ese protocolo, y escribirle a ciegas puede dejar el mouse mal configurado, así que esta app no lo toca. Lo que configures en UIX se mantiene al conectarlo al Mac.")
                    .font(.callout).foregroundStyle(.secondary)
            } header: { Text("DPI e iluminación") }
            Section {
                Toggle("Abrir sola al conectar el mouse", isOn: $app.autoLaunch)
                Toggle("Cerrar sola al desconectar el mouse", isOn: $quitOnDisconnect)
                Picker("Ícono en la barra de menú", selection: $iconStyle) {
                    ForEach(MenuIconStyle.allCases) { style in
                        Label {
                            Text(style.label)
                        } icon: {
                            Image(nsImage: style.image)
                        }
                        .tag(style.rawValue)
                    }
                }
            } header: { Text("App") }
        }
        .formStyle(.grouped)
    }

    private func row(_ title: String, _ value: String) -> some View {
        LabeledContent(title) { Text(value).foregroundStyle(.secondary).multilineTextAlignment(.trailing) }
    }
}

struct MenuContent: View {
    @EnvironmentObject var store: ConfigStore
    @EnvironmentObject var devices: DeviceManager
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        Text(devices.connected ? "Cougar \(devices.productName) conectado" : "Cougar no conectado")
        Toggle("Ajustes activos", isOn: $store.config.enabled)
        Divider()
        Button("Abrir configuración…") {
            openWindow(id: "main")
            NSApp.activate(ignoringOtherApps: true)
        }
        Button("Salir") { NSApp.terminate(nil) }.keyboardShortcut("q")
    }
}
