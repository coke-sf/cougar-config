import CoreGraphics
import Foundation
import IOKit

// Private IOKit / CoreGraphics API. These are the same calls macOS uses internally to
// apply System Settings → Mouse values to each HID service, so we can target one device.

@_silgen_name("IOHIDEventSystemClientCreateWithType")
func IOHIDEventSystemClientCreateWithType(_ allocator: CFAllocator?, _ type: Int32, _ properties: CFDictionary?) -> Unmanaged<AnyObject>?

@_silgen_name("IOHIDEventSystemClientCopyServices")
func IOHIDEventSystemClientCopyServices(_ client: AnyObject) -> Unmanaged<CFArray>?

@_silgen_name("IOHIDServiceClientCopyProperty")
func IOHIDServiceClientCopyProperty(_ service: AnyObject, _ key: CFString) -> Unmanaged<AnyObject>?

@_silgen_name("IOHIDServiceClientSetProperty")
func IOHIDServiceClientSetProperty(_ service: AnyObject, _ key: CFString, _ value: AnyObject) -> Bool

@_silgen_name("IOHIDServiceClientGetRegistryID")
func IOHIDServiceClientGetRegistryID(_ service: AnyObject) -> Unmanaged<AnyObject>?

/// kIOHIDEventSystemClientTypeMonitor: the lowest client type allowed to write pointer resolution.
let kHIDClientTypeMonitor: Int32 = 1

enum HIDKey {
    static let mouseAcceleration = "HIDMouseAcceleration" as CFString
    static let scrollAcceleration = "HIDMouseScrollAcceleration" as CFString
    static let pointerResolution = "HIDPointerResolution" as CFString
    static let scrollResolution = "HIDScrollResolution" as CFString
}

/// macOS assumes every mouse is 400 DPI (26214400 = 400 << 16).
let kDefaultResolution = 400.0
let kFixedOne = 65536.0

private let rtld = dlopen(nil, RTLD_NOW)

private typealias CopyHIDEventFn = @convention(c) (OpaquePointer) -> OpaquePointer?
private typealias SenderIDFn = @convention(c) (OpaquePointer) -> UInt64
private typealias DockNotifyFn = @convention(c) (CFString, UnsafeMutableRawPointer?) -> Void

private let copyHIDEvent: CopyHIDEventFn? = dlsym(rtld, "CGEventCopyIOHIDEvent").map { unsafeBitCast($0, to: CopyHIDEventFn.self) }
private let getSenderID: SenderIDFn? = dlsym(rtld, "IOHIDEventGetSenderID").map { unsafeBitCast($0, to: SenderIDFn.self) }
private let dockNotify: DockNotifyFn? = {
    _ = dlopen("/System/Library/Frameworks/ApplicationServices.framework/ApplicationServices", RTLD_NOW)
    return dlsym(rtld, "CoreDockSendNotification").map { unsafeBitCast($0, to: DockNotifyFn.self) }
}()

/// Registry ID of the HID service that produced a CGEvent, so we only touch Cougar events.
func hidSenderID(of event: CGEvent) -> UInt64? {
    guard let copyHIDEvent, let getSenderID else { return nil }
    let ref = OpaquePointer(Unmanaged.passUnretained(event).toOpaque())
    guard let hidEvent = copyHIDEvent(ref) else { return nil }
    defer { Unmanaged<AnyObject>.fromOpaque(UnsafeRawPointer(hidEvent)).release() }
    let id = getSenderID(hidEvent)
    return id == 0 ? nil : id
}

/// Triggers Mission Control style Dock actions ("com.apple.expose.awake", etc.).
func sendDockNotification(_ name: String) -> Bool {
    guard let dockNotify else { return false }
    dockNotify(name as CFString, nil)
    return true
}
