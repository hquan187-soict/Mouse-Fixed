/// An input event of the Linux kernel. The names and numbers are those of linux/input-event-codes.h.
public struct Event: Equatable, Sendable {
    public enum Kind: UInt16, Sendable {
        case sync = 0
        case key = 1
        case relative = 2
        case absolute = 3
    }

    public var kind: Kind
    public var code: UInt16
    public var value: Int32

    public init(_ kind: Kind, _ code: UInt16, _ value: Int32) {
        self.kind = kind
        self.code = code
        self.value = value
    }
}

public enum Code {
    public static let relX: UInt16 = 0x00
    public static let relY: UInt16 = 0x01
    public static let relHWheel: UInt16 = 0x06
    public static let relWheel: UInt16 = 0x08
    public static let relWheelHiRes: UInt16 = 0x0b
    public static let relHWheelHiRes: UInt16 = 0x0c

    public static let absX: UInt16 = 0x00
    public static let absY: UInt16 = 0x01
    public static let absSlot: UInt16 = 0x2f
    public static let absTouchX: UInt16 = 0x35
    public static let absTouchY: UInt16 = 0x36
    public static let absTouchID: UInt16 = 0x39

    /// The mouse buttons are numbered without gaps from here: left, right, middle, side, extra and three more.
    public static let btnLeft: UInt16 = 0x110
    public static let btnTask: UInt16 = 0x117
    public static let btnToolFinger: UInt16 = 0x145
    public static let btnTouch: UInt16 = 0x14a
    public static let btnToolDoubleTap: UInt16 = 0x14d
    public static let btnToolTripleTap: UInt16 = 0x14e

    public static let keyA: UInt16 = 30
}

/// What to send, and to which of the devices that only exist in software.
public enum Output: Equatable, Sendable {
    /// One frame of events for the mouse.
    case mouse([Event])
    /// One frame of events for the touchpad.
    case pad([Event])
    /// One frame of events for the keyboard.
    case keyboard([Event])
    /// The program in the user's session has to do this, because only it may start apps.
    case openApp(String)
    /// The answer to `Translator.isCapturing`.
    case captured(button: Int)
}
