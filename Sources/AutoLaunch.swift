import AppKit
import XPC

/// A per-user launchd agent that starts the app whenever the Cougar is plugged in
/// (launchd watches IOKit for the USB device, so nothing has to stay running).
enum AutoLaunch {
    static let label = "local.cougarconfig.autolaunch"
    static let backgroundArgument = "--background"
    private static let stream = "com.apple.iokit.matching"

    static var plistURL: URL {
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/LaunchAgents/\(label).plist")
    }

    static var isInstalled: Bool { FileManager.default.fileExists(atPath: plistURL.path) }

    static var launchedByDevice: Bool { CommandLine.arguments.contains(backgroundArgument) }

    static func install() throws {
        guard let executable = Bundle.main.executablePath else { return }
        let plist: [String: Any] = [
            "Label": label,
            "ProgramArguments": [executable, backgroundArgument],
            "LimitLoadToSessionType": "Aqua",
            "ProcessType": "Interactive",
            "LaunchEvents": [
                stream: [
                    "cougar-connected": [
                        "IOProviderClass": "IOUSBHostDevice",
                        "idVendor": DeviceManager.vendorID,
                        "idProduct": DeviceManager.productID,
                        "IOMatchLaunchStream": true,
                    ],
                ],
            ],
        ]
        try FileManager.default.createDirectory(at: plistURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        let data = try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
        try data.write(to: plistURL)
        launchctl("bootout", "gui/\(getuid())/\(label)")
        launchctl("bootstrap", "gui/\(getuid())", plistURL.path)
    }

    static func uninstall() {
        launchctl("bootout", "gui/\(getuid())/\(label)")
        try? FileManager.default.removeItem(at: plistURL)
    }

    /// launchd keeps relaunching the job until its match event is read, so always drain the stream.
    static func consumeEvents(_ handler: @escaping () -> Void = {}) {
        xpc_set_event_stream_handler(stream, DispatchQueue.main) { _ in handler() }
    }

    private static func launchctl(_ arguments: String...) {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/launchctl")
        process.arguments = arguments
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        try? process.run()
        process.waitUntilExit()
    }
}
