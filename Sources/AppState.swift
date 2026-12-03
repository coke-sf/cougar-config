import AppKit
import ApplicationServices
import ServiceManagement

final class AppState: ObservableObject {
    static let shared = AppState()

    let store = ConfigStore()
    let devices = DeviceManager()
    private(set) lazy var tap = EventTapController(store: store, devices: devices)

    @Published private(set) var accessibilityGranted = AXIsProcessTrusted()
    @Published private(set) var tapRunning = false
    @Published var seenButtons: Set<Int> = [2, 3, 4]
    @Published var autoLaunch = AutoLaunch.isInstalled {
        didSet {
            guard autoLaunch != oldValue else { return }
            if autoLaunch { try? AutoLaunch.install() } else { AutoLaunch.uninstall() }
            autoLaunch = AutoLaunch.isInstalled
        }
    }

    static let quitOnDisconnectKey = "quitOnDisconnect"
    private var permissionTimer: Timer?

    func start() {
        setUpAutoLaunch()
        store.onChange = { [weak self] config in self?.devices.update(config) }
        devices.onDisconnect = {
            if UserDefaults.standard.object(forKey: Self.quitOnDisconnectKey) as? Bool ?? true { NSApp.terminate(nil) }
        }
        devices.start(with: store.config)
        tap.onButtonSeen = { [weak self] button in
            DispatchQueue.main.async { self?.seenButtons.insert(button) }
        }
        startTapIfPossible()
        // Accessibility can be granted while we're running; pick it up without a relaunch.
        permissionTimer = Timer.scheduledTimer(withTimeInterval: 1.5, repeats: true) { [weak self] _ in
            self?.startTapIfPossible()
        }
    }

    private func setUpAutoLaunch() {
        // The old "open at login" item is replaced by launching when the mouse is plugged in.
        if SMAppService.mainApp.status == .enabled { try? SMAppService.mainApp.unregister() }
        let defaults = UserDefaults.standard
        let installedPath = (NSDictionary(contentsOf: AutoLaunch.plistURL)?["ProgramArguments"] as? [String])?.first
        if !defaults.bool(forKey: "autoLaunchConfigured") || (AutoLaunch.isInstalled && installedPath != Bundle.main.executablePath) {
            try? AutoLaunch.install()
            defaults.set(true, forKey: "autoLaunchConfigured")
        }
        autoLaunch = AutoLaunch.isInstalled
    }

    private func startTapIfPossible() {
        accessibilityGranted = AXIsProcessTrusted()
        if accessibilityGranted && !tapRunning { tap.start() }
        tapRunning = tap.isRunning
    }

    func requestAccessibility() {
        let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
        AXIsProcessTrustedWithOptions(options)
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!)
    }

    func openInputMonitoringSettings() {
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ListenEvent")!)
    }

    func resetToMacDefaults() {
        var config = Config()
        config.enabled = store.config.enabled
        store.config = config
    }
}
