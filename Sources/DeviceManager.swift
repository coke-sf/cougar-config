import Foundation
import IOKit
import IOKit.hid

struct HIDLogEntry: Identifiable {
    let id = UUID()
    let time = Date()
    let text: String
}

/// Finds the Cougar's HID services, writes per-device pointer/scroll properties,
/// and (on demand) streams raw HID input so every control can be identified.
final class DeviceManager: ObservableObject {
    static let vendorID = 0x12CF
    static let productID = 0x0436

    @Published private(set) var connected = false
    @Published private(set) var productName = "DUALBLADER"
    @Published private(set) var liveValues: [String: String] = [:]
    @Published private(set) var log: [HIDLogEntry] = []
    @Published private(set) var monitorError: String?
    @Published private(set) var motion = (x: 0, y: 0)

    /// Registry IDs of the Cougar services; read from the event tap on the main run loop.
    private(set) var serviceIDs: Set<UInt64> = []

    /// Kept alive while its services are in use.
    private var client: AnyObject?
    private var services: [AnyObject] = []
    private var timer: Timer?
    private var config = Config()
    private var hidManager: IOHIDManager?
    private var wasConnected = false
    private var disconnectedSince: Date?
    /// Called once the mouse has been unplugged for a few seconds (ignores brief USB hiccups).
    var onDisconnect: (() -> Void)?

    private func usbDevicePresent() -> Bool {
        let matching = IOServiceMatching("IOUSBHostDevice") as NSMutableDictionary
        matching["idVendor"] = Self.vendorID
        matching["idProduct"] = Self.productID
        let service = IOServiceGetMatchingService(kIOMainPortDefault, matching)
        defer { if service != 0 { IOObjectRelease(service) } }
        return service != 0
    }

    private func registryEntryExists(_ id: UInt64) -> Bool {
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IORegistryEntryIDMatching(id))
        defer { if service != 0 { IOObjectRelease(service) } }
        return service != 0
    }

    func start(with config: Config) {
        self.config = config
        refresh()
        // Reconnects and System Settings changes reset the per-device values; re-check often.
        timer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in self?.refresh() }
    }

    func update(_ config: Config) {
        self.config = config
        apply()
    }

    private func refresh() {
        // An unscheduled event-system client never drops unplugged services, so ask the
        // USB registry whether the mouse is present and only then (re)list its services.
        if !usbDevicePresent() {
            services = []
        } else if services.isEmpty || serviceIDs.contains(where: { !registryEntryExists($0) }) {
            let client = IOHIDEventSystemClientCreateWithType(kCFAllocatorDefault, kHIDClientTypeMonitor, nil)?.takeRetainedValue()
            let all = client.flatMap { IOHIDEventSystemClientCopyServices($0)?.takeRetainedValue() as? [AnyObject] } ?? []
            services = all.filter {
                intProperty($0, "VendorID") == Self.vendorID && intProperty($0, "ProductID") == Self.productID
            }
            self.client = client
        }
        serviceIDs = Set(services.compactMap { (IOHIDServiceClientGetRegistryID($0)?.takeUnretainedValue() as? NSNumber)?.uint64Value })
        if let name = services.first.flatMap({ IOHIDServiceClientCopyProperty($0, "Product" as CFString)?.takeRetainedValue() as? String }) {
            productName = name
        }
        connected = !services.isEmpty
        if connected {
            wasConnected = true
            disconnectedSince = nil
        } else if wasConnected {
            let since = disconnectedSince ?? Date()
            disconnectedSince = since
            if Date().timeIntervalSince(since) >= 3 { onDisconnect?() }
        }
        apply()
        readLiveValues()
    }

    private func targetValues() -> [(CFString, Int)] {
        guard config.enabled else { return systemDefaults() }
        let accel = config.accelerationEnabled ? Int(config.acceleration * kFixedOne) : -Int(kFixedOne)
        let resolution = Int(kDefaultResolution / max(config.sensitivity, 0.05) * kFixedOne)
        let scroll = config.scrollMode == .system
            ? Int(config.scrollAcceleration * kFixedOne)
            : Int(Config.systemValue("com.apple.scrollwheel.scaling", fallback: 0.3125) * kFixedOne)
        return [(HIDKey.mouseAcceleration, accel), (HIDKey.pointerResolution, resolution), (HIDKey.scrollAcceleration, scroll)]
    }

    private func systemDefaults() -> [(CFString, Int)] {
        [
            (HIDKey.mouseAcceleration, Int(Config.systemValue("com.apple.mouse.scaling", fallback: 0.875) * kFixedOne)),
            (HIDKey.pointerResolution, Int(kDefaultResolution * kFixedOne)),
            (HIDKey.scrollAcceleration, Int(Config.systemValue("com.apple.scrollwheel.scaling", fallback: 0.3125) * kFixedOne)),
        ]
    }

    private func apply() {
        let values = targetValues()
        for service in services {
            for (key, value) in values where intProperty(service, key as String) != value {
                _ = IOHIDServiceClientSetProperty(service, key, value as CFNumber)
            }
        }
    }

    private func readLiveValues() {
        guard let service = services.first else { liveValues = [:]; return }
        var values: [String: String] = [:]
        for key in ["HIDMouseAcceleration", "HIDMouseScrollAcceleration", "HIDPointerResolution", "HIDScrollResolution"] {
            if let raw = intProperty(service, key) {
                values[key] = String(format: "%.4f", Double(raw) / kFixedOne)
            }
        }
        liveValues = values
    }

    private func intProperty(_ service: AnyObject, _ key: String) -> Int? {
        (IOHIDServiceClientCopyProperty(service, key as CFString)?.takeRetainedValue() as? NSNumber)?.intValue
    }

    // MARK: - Raw HID monitor

    func startMonitor() {
        guard hidManager == nil else { return }
        let manager = IOHIDManagerCreate(kCFAllocatorDefault, IOOptionBits(kIOHIDOptionsTypeNone))
        IOHIDManagerSetDeviceMatching(manager, [kIOHIDVendorIDKey: Self.vendorID, kIOHIDProductIDKey: Self.productID] as CFDictionary)
        let context = Unmanaged.passUnretained(self).toOpaque()
        IOHIDManagerRegisterInputValueCallback(manager, { context, _, _, value in
            guard let context else { return }
            Unmanaged<DeviceManager>.fromOpaque(context).takeUnretainedValue().handle(value)
        }, context)
        IOHIDManagerScheduleWithRunLoop(manager, CFRunLoopGetMain(), CFRunLoopMode.defaultMode.rawValue)
        let result = IOHIDManagerOpen(manager, IOOptionBits(kIOHIDOptionsTypeNone))
        monitorError = result == kIOReturnSuccess ? nil
            : "macOS bloqueó parte de la lectura (código \(String(format: "0x%x", result))). Da permiso en Ajustes → Privacidad → Monitorización de entrada."
        hidManager = manager
    }

    func stopMonitor() {
        guard let hidManager else { return }
        IOHIDManagerUnscheduleFromRunLoop(hidManager, CFRunLoopGetMain(), CFRunLoopMode.defaultMode.rawValue)
        IOHIDManagerClose(hidManager, IOOptionBits(kIOHIDOptionsTypeNone))
        self.hidManager = nil
    }

    func clearLog() {
        log.removeAll()
        motion = (0, 0)
    }

    private func handle(_ value: IOHIDValue) {
        let element = IOHIDValueGetElement(value)
        let page = Int(IOHIDElementGetUsagePage(element))
        let usage = Int(IOHIDElementGetUsage(element))
        let v = IOHIDValueGetIntegerValue(value)

        let text: String?
        switch (page, usage) {
        case (0x01, 0x30): motion.x += v; text = nil
        case (0x01, 0x31): motion.y += v; text = nil
        case (0x01, 0x38): text = v == 0 ? nil : "Rueda vertical  \(v > 0 ? "▲ +" : "▼ ")\(v)"
        case (0x0C, 0x238): text = v == 0 ? nil : "Rueda horizontal / inclinación (AC Pan)  \(v > 0 ? "▶ +" : "◀ ")\(v)"
        case (0x09, _): text = "Botón \(usage)  \(v != 0 ? "presionado ↓" : "soltado ↑")"
        case (0x07, _) where usage >= 4 && usage <= 0xE7:
            text = v == 0 ? nil : "Tecla de teclado enviada por el mouse  (HID 0x\(String(usage, radix: 16)))"
        case (0x0C, _): text = v == 0 ? nil : "Tecla multimedia  (0x\(String(v, radix: 16)))"
        case (0xFF00, _): text = v == 0 ? nil : "Dato del fabricante  0x\(String(usage, radix: 16)) = \(v)"
        default: text = v == 0 ? nil : "Página 0x\(String(page, radix: 16)) uso 0x\(String(usage, radix: 16)) = \(v)"
        }
        guard let text else { return }
        log.insert(HIDLogEntry(text: text), at: 0)
        if log.count > 200 { log.removeLast(log.count - 200) }
    }
}
