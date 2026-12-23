import MouseCore

#if canImport(Darwin)
    import Darwin
#elseif canImport(Glibc)
    import Glibc
#else
    import Musl
#endif

/// Three fingers on a touchpad that does not exist, so the desktop sees a real swipe and moves the screen with it.
///
/// The numbers follow the rules of libinput 1.28 and GNOME 48.
struct Touchpad {
    static let width = 240.0
    static let height = 180.0
    /// Units per millimeter, much finer than one step of a mouse.
    static let resolution = 200.0
    static let interval = 0.002

    private static let fingerGap = 20.0
    /// How far the fingers move for one workspace, and for the overview.
    private static let sideways = 34.2
    private static let upOrDown = 25.6
    /// Mice report 125 to 1000 times a second and never in step with the display. This evens it out.
    private static let smoothing = 0.012
    /// In mm/s. libinput drops a touch that speeds up by more than 7 mm in 12 ms.
    private static let maxSpeed = 400.0
    /// libinput needs 2 mm to recognize a swipe and GNOME another 1.4 mm to choose its direction. Nothing moves until
    /// then, so the fingers do that part by themselves, slowly enough not to look like a faulty touchpad.
    private static let leadIn = [2.1, 1.3]
    private static let leadInPause = 0.008
    /// GNOME finishes a swipe before the halfway point only if the fingers were fast when they left.
    private static let coastTime = 0.1
    private static let coastSpeed = 103.0

    private struct Touch {
        /// Where the fingers go when the progress grows.
        let direction: SIMD2<Double>
        let length: Double
        var lead = 0
        var last: Double
        var target = 0.0
        /// Without the lead-in.
        var position = 0.0
        var speed = 0.0
        var coastEnd: Double?
    }

    private var touch: Touch?
    private var id: Int32 = 0
    private var sent = SIMD2<Int32>.zero

    var isActive: Bool { touch != nil }

    mutating func handle(_ swipe: ButtonEngine.Swipe, at time: Double) -> [Output] {
        switch swipe.phase {
        case .began:
            let lifted = lift()
            guard let direction = swipe.action.fingers else { return lifted }
            touch = Touch(direction: direction, length: direction.x == 0 ? Self.upOrDown : Self.sideways, last: time)
            return lifted + place()
        case .changed:
            if let length = touch?.length {
                touch?.target = swipe.progress * length
            }
            return []
        case .ended:
            // It ends towards the side the screen has gone to, which can be the opposite of where it began.
            if let speed = touch?.speed {
                touch?.speed = max(abs(speed), Self.coastSpeed) * (swipe.progress < 0 ? -1 : 1)
            }
            touch?.coastEnd = time + Self.coastTime
            return []
        case .cancelled:
            return lift()
        }
    }

    /// Call it every `interval` while a swipe is active.
    mutating func advance(to time: Double) -> [Output] {
        guard var touch else { return [] }
        let step = time - touch.last
        if touch.lead < Self.leadIn.count {
            guard step >= Self.leadInPause else { return [] }
            touch.lead += 1
            touch.last = time
            self.touch = touch
            return slide()
        }
        // The mouse and the clock can both call within microseconds, which looks like an impossible speed to libinput.
        guard step >= Self.interval * 0.75 else { return [] }
        if let end = touch.coastEnd {
            guard time < end else { return lift() }
            touch.target += touch.speed * step
        }
        let distance = (touch.target - touch.position) * (1 - exp(-step / Self.smoothing))
        let limited = min(max(distance, -Self.maxSpeed * step), Self.maxSpeed * step)
        touch.position += limited
        touch.last = time
        if touch.coastEnd == nil {
            touch.speed = limited / step
        }
        self.touch = touch
        return slide()
    }

    /// The middle finger, in units.
    private var point: SIMD2<Int32> {
        guard let touch else { return .zero }
        let distance = Self.leadIn.prefix(touch.lead).reduce(0, +) + touch.position
        // The fingers stop at the edge.
        let edge = SIMD2(Self.fingerGap + 1, 1)
        let center = (SIMD2(Self.width, Self.height) / 2 + touch.direction * distance)
            .clamped(lowerBound: edge, upperBound: SIMD2(Self.width, Self.height) - edge)
        return SIMD2(Self.units(center.x), Self.units(center.y))
    }

    private mutating func place() -> [Output] {
        var events: [Event] = []
        for finger in Int32(0)..<3 {
            id = (id + 1) % 65536
            events += [Event(.absolute, Code.absSlot, finger), Event(.absolute, Code.absTouchID, id)]
            events += position(of: finger)
        }
        events += [Event(.key, Code.btnTouch, 1), Event(.key, Code.btnToolTripleTap, 1)]
        return finish(events)
    }

    private mutating func slide() -> [Output] {
        guard point != sent else { return [] }
        return finish((Int32(0)..<3).flatMap { [Event(.absolute, Code.absSlot, $0)] + position(of: $0) })
    }

    private mutating func finish(_ events: [Event]) -> [Output] {
        sent = point
        // Old programs only know one finger.
        let single = position(of: 0).enumerated().map { Event(.absolute, $0.offset == 0 ? Code.absX : Code.absY, $0.element.value) }
        return [.pad(events + single)]
    }

    private mutating func lift() -> [Output] {
        guard touch != nil else { return [] }
        touch = nil
        return [
            .pad(
                (Int32(0)..<3).flatMap { [Event(.absolute, Code.absSlot, $0), Event(.absolute, Code.absTouchID, -1)] }
                    + [Event(.key, Code.btnTouch, 0), Event(.key, Code.btnToolTripleTap, 0)])
        ]
    }

    private func position(of finger: Int32) -> [Event] {
        [
            Event(.absolute, Code.absTouchX, point.x + (finger - 1) * Self.units(Self.fingerGap)),
            Event(.absolute, Code.absTouchY, point.y),
        ]
    }

    private static func units(_ length: Double) -> Int32 { Int32((length * resolution).rounded()) }
}

extension Action {
    /// Which way three fingers move for it. The screen follows them, so the next workspace comes when they go left.
    fileprivate var fingers: SIMD2<Double>? {
        switch self {
        case .spaceLeft: SIMD2(1, 0)
        case .spaceRight: SIMD2(-1, 0)
        case .missionControl: SIMD2(0, -1)
        // GNOME has nothing for the windows of one app. There this way leaves the overview.
        case .appExpose: SIMD2(0, 1)
        default: nil
        }
    }
}
