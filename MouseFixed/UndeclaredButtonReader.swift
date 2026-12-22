import CoreGraphics
import Foundation
import IOKit.hid
import MouseCore

/// Reads the buttons that macOS ignores straight from the mouse and turns them into normal mouse events.
///
/// It needs no permission beyond the one the event tap has. Mice that declare all their buttons are left alone.
// shortcut: macOS sends no drag events for these buttons, add them if someone wants to drag with one.
@MainActor
final class UndeclaredButtonReader {
    private final class Mouse {
        let layout: UndeclaredButtons
        let buffer: UnsafeMutableBufferPointer<UInt8>
        var pressed: Set<Int> = []

        init(layout: UndeclaredButtons, reportSize: Int) {
            self.layout = layout
            buffer = .allocate(capacity: reportSize)
        }

        deinit { buffer.deallocate() }
    }

    /// Called when any mouse disconnects, because it can't release its buttons any more.
    var onDisconnect: (() -> Void)?
    private var manager: IOHIDManager?
    private var mice: [IOHIDDevice: Mouse] = [:]

    func start() {
        guard manager == nil else { return }
        let manager = IOHIDManagerCreate(kCFAllocatorDefault, IOOptionBits(kIOHIDOptionsTypeNone))
        self.manager = manager
        IOHIDManagerSetDeviceMatching(
            manager, [kIOHIDDeviceUsagePageKey: kHIDPage_GenericDesktop, kIOHIDDeviceUsageKey: kHIDUsage_GD_Mouse] as CFDictionary)
        let context = Unmanaged.passUnretained(self).toOpaque()
        IOHIDManagerRegisterDeviceMatchingCallback(manager, { context, _, _, device in
            nonisolated(unsafe) let (context, device) = (context, device)
            MainActor.assumeIsolated { UndeclaredButtonReader.from(context)?.add(device) }
        }, context)
        IOHIDManagerRegisterDeviceRemovalCallback(manager, { context, _, _, device in
            nonisolated(unsafe) let (context, device) = (context, device)
            MainActor.assumeIsolated {
                let reader = UndeclaredButtonReader.from(context)
                reader?.remove(device)
                reader?.onDisconnect?()
            }
        }, context)
        IOHIDManagerScheduleWithRunLoop(manager, CFRunLoopGetMain(), CFRunLoopMode.commonModes.rawValue)
    }

    func stop() {
        guard let manager else { return }
        mice.keys.forEach(remove)
        IOHIDManagerUnscheduleFromRunLoop(manager, CFRunLoopGetMain(), CFRunLoopMode.commonModes.rawValue)
        self.manager = nil
    }

    private static func from(_ context: UnsafeMutableRawPointer?) -> UndeclaredButtonReader? {
        context.map { Unmanaged.fromOpaque($0).takeUnretainedValue() }
    }

    private func add(_ device: IOHIDDevice) {
        guard mice[device] == nil,
            let descriptor = IOHIDDeviceGetProperty(device, kIOHIDReportDescriptorKey as CFString) as? Data,
            let layout = UndeclaredButtons(descriptor: Array(descriptor)),
            let size = IOHIDDeviceGetProperty(device, kIOHIDMaxInputReportSizeKey as CFString) as? Int, size > 0,
            IOHIDDeviceOpen(device, IOOptionBits(kIOHIDOptionsTypeNone)) == kIOReturnSuccess
        else { return }
        let mouse = Mouse(layout: layout, reportSize: size)
        mice[device] = mouse
        IOHIDDeviceRegisterInputReportCallback(device, mouse.buffer.baseAddress!, size, { context, _, _, _, _, bytes, count in
            guard let context else { return }
            let report = Array(UnsafeBufferPointer(start: bytes, count: count))
            nonisolated(unsafe) let mouse = Unmanaged<Mouse>.fromOpaque(context).takeUnretainedValue()
            MainActor.assumeIsolated {
                if let pressed = mouse.layout.pressed(in: report) {
                    UndeclaredButtonReader.update(mouse, to: pressed)
                }
            }
        }, Unmanaged.passUnretained(mouse).toOpaque())
        IOHIDDeviceScheduleWithRunLoop(device, CFRunLoopGetMain(), CFRunLoopMode.commonModes.rawValue)
    }

    private func remove(_ device: IOHIDDevice) {
        guard let mouse = mice.removeValue(forKey: device) else { return }
        IOHIDDeviceUnscheduleFromRunLoop(device, CFRunLoopGetMain(), CFRunLoopMode.commonModes.rawValue)
        IOHIDDeviceClose(device, IOOptionBits(kIOHIDOptionsTypeNone))
        // A mouse that disconnects can't release its buttons any more.
        Self.update(mouse, to: [])
    }

    private static func update(_ mouse: Mouse, to pressed: Set<Int>) {
        let changed = mouse.pressed.symmetricDifference(pressed)
        mouse.pressed = pressed
        guard !changed.isEmpty, let position = CGEvent(source: nil)?.location else { return }
        for button in changed {
            guard let mouseButton = CGMouseButton(rawValue: UInt32(button)) else { continue }
            // Not marked as our own, so the event tap handles it like any other button.
            CGEvent(
                mouseEventSource: nil, mouseType: pressed.contains(button) ? .otherMouseDown : .otherMouseUp,
                mouseCursorPosition: position, mouseButton: mouseButton)?.post(tap: .cghidEventTap)
        }
    }
}
