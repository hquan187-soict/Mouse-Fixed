import CoreGraphics
import Foundation
import MouseCore

/// Moves Spaces, Mission Control and App Exposé step by step.
protocol Swiper: Sendable {
    /// Called on the tap thread, so it must return quickly.
    func send(_ swipe: ButtonEngine.Swipe)
}

/// Pretends to be fingers on a trackpad. Apple has no public way to do this, so any macOS update can break it.
/// The functions are looked up at run time: if one is gone, the app falls back to switching at once.
///
/// Since macOS 27 the Dock reads swipes from a HID event attached to the mouse event.
// shortcut: older versions read other fields, add them if someone needs this before macOS 27.
struct DockSwiper: Swiper {
    private typealias Create = @convention(c) (CFAllocator?, UInt32, UInt64, UInt32) -> Unmanaged<CFTypeRef>?
    private typealias SetInteger = @convention(c) (CFTypeRef, UInt32, CFIndex) -> Void
    private typealias SetDouble = @convention(c) (CFTypeRef, UInt32, Double) -> Void
    private typealias Append = @convention(c) (CFTypeRef, CFTypeRef, UInt32) -> Void
    private typealias Attach = @convention(c) (CGEvent, CFTypeRef) -> Void

    private static let dockEvent = CGEventType(rawValue: 30)!
    private static let swipeEvent: UInt32 = 23
    private static let velocityEvent: UInt32 = 9
    /// Fields are numbered per event type.
    private static let motion = swipeEvent << 16 | 1
    private static let progress = swipeEvent << 16 | 2
    private static let flavor = swipeEvent << 16 | 5

    private let create: Create
    private let setInteger: SetInteger
    private let setDouble: SetDouble
    private let append: Append
    private let attach: Attach

    init?() {
        guard #available(macOS 27, *),
            let ioKit = dlopen("/System/Library/Frameworks/IOKit.framework/IOKit", RTLD_LAZY),
            let skyLight = dlopen("/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight", RTLD_LAZY),
            let create = dlsym(ioKit, "IOHIDEventCreate"),
            let setInteger = dlsym(ioKit, "IOHIDEventSetIntegerValue"),
            let setDouble = dlsym(ioKit, "IOHIDEventSetDoubleValue"),
            let append = dlsym(ioKit, "IOHIDEventAppendEvent"),
            let attach = dlsym(skyLight, "SLEventSetIOHIDEvent")
        else { return nil }
        self.create = unsafeBitCast(create, to: Create.self)
        self.setInteger = unsafeBitCast(setInteger, to: SetInteger.self)
        self.setDouble = unsafeBitCast(setDouble, to: SetDouble.self)
        self.append = unsafeBitCast(append, to: Append.self)
        self.attach = unsafeBitCast(attach, to: Attach.self)
    }

    func send(_ swipe: ButtonEngine.Swipe) {
        let phase: UInt32 =
            switch swipe.phase {
            case .began: 1
            case .changed: 2
            case .ended: 4
            case .cancelled: 8
            }
        let isSideways = swipe.action == .spaceLeft || swipe.action == .spaceRight
        guard let hidEvent = create(nil, Self.swipeEvent, mach_absolute_time(), phase << 24)?.takeRetainedValue(),
            let event = CGEvent(source: nil)
        else { return }
        setInteger(hidEvent, Self.motion, isSideways ? 1 : 2)
        setInteger(hidEvent, Self.flavor, 3)  // The Dock, not a page in an app.
        setDouble(hidEvent, Self.progress, swipe.progress * sign(of: swipe.action))
        if swipe.phase == .ended || swipe.phase == .cancelled,
            let velocity = create(nil, Self.velocityEvent, mach_absolute_time(), 0)?.takeRetainedValue()
        {
            append(hidEvent, velocity, 0)
        }
        event.type = Self.dockEvent
        attach(event, hidEvent)
        event.post(tap: .cgSessionEventTap)
    }

    private func sign(of action: Action) -> Double {
        // macOS turns sideways swipes around when natural scrolling is off.
        let isNatural = UserDefaults.standard.scrollsNaturally
        return switch action {
        case .spaceRight: isNatural ? -1 : 1
        case .spaceLeft: isNatural ? 1 : -1
        case .appExpose: -1
        default: 1
        }
    }
}

extension UserDefaults {
    /// The "Natural scrolling" switch in System Settings.
    var scrollsNaturally: Bool { object(forKey: "com.apple.swipescrolldirection") as? Bool ?? true }
}
