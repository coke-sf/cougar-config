import CoreGraphics
import Foundation

enum ScrollMode: String, Codable, CaseIterable, Identifiable {
    case system, fixedLines
    var id: String { rawValue }
    var label: String { self == .system ? "macOS (con aceleración)" : "Líneas fijas por muesca" }
}

enum ActionKind: String, Codable, CaseIterable, Identifiable {
    case passthrough, disabled, back, forward, middleClick
    case missionControl, appWindows, showDesktop, spaceLeft, spaceRight
    case copy, paste, undo, screenshot, custom

    var id: String { rawValue }
    var label: String {
        switch self {
        case .passthrough: "Por defecto (sin cambio)"
        case .disabled: "Desactivado"
        case .back: "Atrás (⌘[)"
        case .forward: "Adelante (⌘])"
        case .middleClick: "Clic central"
        case .missionControl: "Mission Control"
        case .appWindows: "Ventanas de la app"
        case .showDesktop: "Mostrar escritorio"
        case .spaceLeft: "Escritorio a la izquierda"
        case .spaceRight: "Escritorio a la derecha"
        case .copy: "Copiar (⌘C)"
        case .paste: "Pegar (⌘V)"
        case .undo: "Deshacer (⌘Z)"
        case .screenshot: "Captura de área (⇧⌘4)"
        case .custom: "Atajo de teclado…"
        }
    }
}

struct ButtonAction: Codable, Hashable {
    var kind: ActionKind = .passthrough
    var keyCode: UInt16? = nil
    var flags: UInt64? = nil
    var shortcutLabel: String? = nil
}

struct Config: Codable, Equatable {
    var enabled = true
    /// Linear multiplier applied through HIDPointerResolution (1 = macOS default).
    var sensitivity = 1.0
    var accelerationEnabled = true
    var acceleration = Config.systemValue("com.apple.mouse.scaling", fallback: 0.875)
    var scrollMode = ScrollMode.system
    var scrollAcceleration = Config.systemValue("com.apple.scrollwheel.scaling", fallback: 0.3125)
    var scrollLines = 3
    var reverseVertical = false
    var reverseHorizontal = false
    /// Keyed by CGEvent button number (2 = wheel click, 3 = back side, 4 = front side).
    var buttons: [Int: ButtonAction] = [:]

    static func systemValue(_ key: String, fallback: Double) -> Double {
        let value = CFPreferencesCopyValue(key as CFString, kCFPreferencesAnyApplication, kCFPreferencesCurrentUser, kCFPreferencesAnyHost)
        guard let number = value as? NSNumber, number.doubleValue >= 0 else { return fallback }
        return number.doubleValue
    }
}

final class ConfigStore: ObservableObject {
    private static let key = "config.v1"
    var onChange: ((Config) -> Void)?

    @Published var config: Config {
        didSet {
            guard config != oldValue else { return }
            if let data = try? JSONEncoder().encode(config) {
                UserDefaults.standard.set(data, forKey: Self.key)
            }
            onChange?(config)
        }
    }

    init() {
        if let data = UserDefaults.standard.data(forKey: Self.key),
           let saved = try? JSONDecoder().decode(Config.self, from: data) {
            config = saved
        } else {
            config = Config()
        }
    }

    func action(for button: Int) -> ButtonAction {
        config.buttons[button] ?? ButtonAction()
    }
}

/// Human-facing button name for a CGEvent button number.
func buttonName(_ number: Int) -> String {
    switch number {
    case 0: "Clic izquierdo"
    case 1: "Clic derecho"
    case 2: "Clic de rueda (botón 3)"
    case 3: "Lateral trasero (botón 4)"
    case 4: "Lateral delantero (botón 5)"
    default: "Botón \(number + 1)"
    }
}
