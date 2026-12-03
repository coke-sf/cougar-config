import AppKit
import SwiftUI

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        if AutoLaunch.launchedByDevice {
            let others = NSRunningApplication.runningApplications(withBundleIdentifier: Bundle.main.bundleIdentifier ?? "")
                .filter { $0 != .current }
            if !others.isEmpty {
                // Already running (opened by hand): just acknowledge launchd's event and leave.
                AutoLaunch.consumeEvents { NSApp.terminate(nil) }
                DispatchQueue.main.asyncAfter(deadline: .now() + 3) { NSApp.terminate(nil) }
                return
            }
            AutoLaunch.consumeEvents()
        } else {
            NSApp.activate(ignoringOtherApps: true)
        }
        AppState.shared.start()
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool { true }

    // Keep running from the menu bar after the window closes so settings stay applied.
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }
}

@main
struct CougarConfigApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    private let app = AppState.shared

    var body: some Scene {
        Window("Cougar Config", id: "main") {
            ContentView()
                .environmentObject(app)
                .environmentObject(app.store)
                .environmentObject(app.devices)
        }
        .windowResizability(.contentMinSize)
        // Plugging in the mouse starts the app quietly in the menu bar.
        .defaultLaunchBehavior(AutoLaunch.launchedByDevice ? .suppressed : .presented)
        .restorationBehavior(.disabled)

        MenuBarExtra {
            MenuContent()
                .environmentObject(app.store)
                .environmentObject(app.devices)
        } label: {
            Image(nsImage: MenuIconStyle(rawValue: iconStyle)?.image ?? MenuIconStyle.orange.image)
        }
    }

    @AppStorage(MenuIconStyle.key) private var iconStyle = MenuIconStyle.orange.rawValue
}

enum MenuIconStyle: String, CaseIterable, Identifiable {
    case orange, system
    static let key = "menuIconStyle"

    var id: String { rawValue }
    var label: String { self == .orange ? "Naranjo Cougar" : "Gris (como los demás)" }

    var image: NSImage {
        let name = self == .orange ? "menu-orange" : "menu-template"
        let image = Bundle.main.image(forResource: name) ?? NSImage(systemSymbolName: "computermouse.fill", accessibilityDescription: nil)!
        let copy = image.copy() as! NSImage
        copy.size = NSSize(width: 24, height: 16)
        // Template images are tinted by macOS like every other menu bar icon.
        copy.isTemplate = self == .system
        return copy
    }
}
