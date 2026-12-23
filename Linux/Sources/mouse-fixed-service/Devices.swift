import CInput
import FoundationEssentials
import MouseLinux
import Musl

struct Failure: Error, CustomStringConvertible {
    let description: String

    /// Adds what the system says about the last call.
    init(_ text: String) { description = "\(text): \(String(cString: strerror(errno)))" }
}

/// All our devices have names that start like this, so the service never reads its own events.
private let ownName = "Mouse Fixed"

/// A device that exists only in software and looks real to every program.
struct VirtualDevice {
    private let file: Int32

    private init(_ name: String, bus: Int32, product: UInt16, keys: [UInt16], relative: [UInt16] = [], axes: [mf_axis] = []) throws {
        file = mf_create(
            "\(ownName) \(name)", UInt16(bus), product, keys, Int32(keys.count), relative, Int32(relative.count), axes,
            Int32(axes.count))
        guard file >= 0 else { throw Failure("Can't create the virtual \(name)") }
    }

    static func mouse() throws -> VirtualDevice {
        try VirtualDevice(
            "mouse", bus: BUS_USB, product: 1, keys: Array(Code.btnLeft...Code.btnTask),
            relative: [Code.relX, Code.relY, Code.relHWheel, Code.relWheel, Code.relWheelHiRes, Code.relHWheelHiRes])
    }

    static func pad() throws -> VirtualDevice {
        let size = Translator.padSize
        func axis(_ code: UInt16, _ max: Int32, _ resolution: Int32 = 0) -> mf_axis {
            mf_axis(code: code, max: max, resolution: resolution)
        }
        // libinput takes Bluetooth touchpads for external ones, which are not turned off while the user types.
        return try VirtualDevice(
            "touchpad", bus: BUS_BLUETOOTH, product: 2,
            keys: [Code.btnLeft, Code.btnToolFinger, Code.btnToolDoubleTap, Code.btnToolTripleTap, Code.btnTouch],
            axes: [
                axis(Code.absX, size.width, size.resolution), axis(Code.absY, size.height, size.resolution),
                axis(Code.absSlot, 4), axis(Code.absTouchX, size.width, size.resolution),
                axis(Code.absTouchY, size.height, size.resolution), axis(Code.absTouchID, 65535),
            ])
    }

    static func keyboard() throws -> VirtualDevice {
        try VirtualDevice("keyboard", bus: BUS_USB, product: 3, keys: Array(1...248))
    }

    /// Without this device the mouse would be dead, so an error has to end the program. That gives the real mouse back.
    func send(_ frame: [Event]) throws {
        var events = (frame + [Event(.sync, 0, 0)]).map { event in
            var raw = input_event()
            raw.type = event.kind.rawValue
            raw.code = event.code
            raw.value = event.value
            return raw
        }
        let size = events.count * MemoryLayout<input_event>.stride
        guard write(file, &events, size) == size else { throw Failure("Can't send events") }
    }
}

/// A real mouse that only this program can read.
final class Mouse {
    enum Attempt {
        case taken(Mouse)
        /// A button is down. Taking the mouse now would leave it down forever.
        case busy
        case notForUs
    }

    let file: Int32
    let name: String
    private var frame: [Event] = []
    private var isMissingEvents = false

    static func take(_ path: String) -> Attempt {
        let file = open(path, O_RDONLY | O_NONBLOCK | O_CLOEXEC)
        guard file >= 0 else { return .notForUs }
        var buffer = [CChar](repeating: 0, count: 256)
        mf_name(file, &buffer, 255)
        let name = String(decoding: buffer.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }, as: UTF8.self)
        let isMouse =
            mf_has(file, EV_KEY, Int32(Code.btnLeft)) && mf_has(file, EV_REL, Int32(Code.relX))
            && mf_has(file, EV_REL, Int32(Code.relWheel))
            // Tablets and touchpads have positions, and a keyboard would lose its keys.
            && !mf_has(file, EV_ABS, Int32(Code.absX)) && !mf_has(file, EV_KEY, Int32(Code.keyA))
        guard isMouse, !name.hasPrefix(ownName) else {
            close(file)
            return .notForUs
        }
        guard mf_buttons(file) == 0 else {
            close(file)
            return .busy
        }
        guard mf_grab(file) == 0 else {
            log("Can't take \(name), another program may be using it")
            close(file)
            return .notForUs
        }
        return .taken(Mouse(file, name))
    }

    private init(_ file: Int32, _ name: String) {
        self.file = file
        self.name = name
    }

    deinit { close(file) }

    enum Report {
        case events([Event])
        /// Some events were lost. These buttons are down now.
        case buttons(Set<Int>)
    }

    /// Everything that is waiting, or nil when the mouse is gone.
    func read() -> [Report]? {
        var reports: [Report] = []
        var buffer = [input_event](repeating: input_event(), count: 64)
        while true {
            let size = Musl.read(file, &buffer, buffer.count * MemoryLayout<input_event>.stride)
            guard size > 0 else {
                return size < 0 && (errno == EAGAIN || errno == EINTR) ? reports : nil
            }
            for raw in buffer.prefix(size / MemoryLayout<input_event>.stride) {
                if raw.type == UInt16(EV_SYN), raw.code == UInt16(SYN_DROPPED) {
                    isMissingEvents = true
                } else if raw.type == UInt16(EV_SYN), raw.code == UInt16(SYN_REPORT) {
                    if isMissingEvents {
                        let down = mf_buttons(file)
                        guard down >= 0 else { return nil }
                        reports.append(.buttons(Set((0..<8).filter { down >> $0 & 1 == 1 })))
                    } else {
                        reports.append(.events(frame))
                    }
                    frame = []
                    isMissingEvents = false
                } else if let kind = Event.Kind(rawValue: raw.type) {
                    frame.append(Event(kind, raw.code, raw.value))
                }
            }
        }
    }
}
