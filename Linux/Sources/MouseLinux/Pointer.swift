import MouseCore

#if canImport(Darwin)
    import Darwin
#elseif canImport(Glibc)
    import Glibc
#else
    import Musl
#endif

/// What the desktop does with the steps of a mouse.
public struct PointerSpeed: Codable, Equatable, Sendable {
    /// The size of the screen in the pixels that the pointer moves in.
    public var width: Double
    public var height: Double
    /// The setting of the desktop, from -1 to 1.
    public var speed: Double
    /// Without acceleration.
    public var isFlat: Bool

    public init(width: Double = 1920, height: Double = 1080, speed: Double = 0, isFlat: Bool = false) {
        self.width = width
        self.height = height
        self.speed = speed
        self.isFlat = isFlat
    }
}

/// Moves the pointer as far as the screen moves during a drag, like a hand that holds on to it.
///
/// Normally the desktop makes fast movements longer, so the pointer would run away from the screen. The steps are made
/// shorter by as much as libinput 1.28 is going to make them longer.
struct Pointer {
    /// Long enough for the kernel to measure almost the same time again.
    private static let interval = 0.003
    /// The same as for the fingers, so both arrive together.
    private static let smoothing = 0.012
    /// GNOME leaves this gap between two workspaces.
    private static let gap = 100.0

    var speed = PointerSpeed()
    /// Pixels that the hand has moved but not the pointer.
    private var owed = SIMD2<Double>.zero
    /// Pixels for one step of the mouse.
    private var scale = 1.0
    private var last = 0.0
    private var lastVelocity = 0.0

    var isMoving: Bool { abs(owed.x) >= 0.5 || abs(owed.y) >= 0.5 }

    mutating func begin(isSideways: Bool, at time: Double) {
        let size =
            isSideways ? (speed.width + Self.gap) / Translator.sideways : speed.height / Translator.upOrDown
        // Any program of the user can send these, so they have to make sense.
        scale = min(max(size, 0.1), 10)
        owed = .zero
        last = time
        lastVelocity = 0
    }

    mutating func add(_ steps: SIMD2<Int32>) {
        owed += SIMD2(Double(steps.x), Double(steps.y)) * scale
    }

    mutating func advance(to time: Double) -> [Event] {
        let passed = time - last
        guard isMoving, passed >= Self.interval else { return [] }
        let pixels = owed * (1 - exp(-passed / Self.smoothing))
        let milliseconds = min(passed, 1) * 1000
        let velocity = stepVelocity(for: length(pixels) / milliseconds)
        let steps = (pixels / factor(at: velocity)).rounded(.toNearestOrAwayFromZero)
            .clamped(lowerBound: SIMD2(repeating: -30000), upperBound: SIMD2(repeating: 30000))
        guard steps != .zero else { return [] }
        // libinput takes the mean between the last speed and this one. What whole steps make too much or too little is
        // left for the next time.
        let real = length(steps) / milliseconds
        let mean = (factor(at: lastVelocity) + 4 * factor(at: (lastVelocity + real) / 2) + factor(at: real)) / 6
        owed -= steps * mean
        last = time
        lastVelocity = real
        return [(Code.relX, steps.x), (Code.relY, steps.y)].filter { $0.1 != 0 }
            .map { Event(.relative, $0.0, Int32($0.1)) }
    }

    /// How much longer libinput makes a movement of so many steps per millisecond.
    func factor(at velocity: Double) -> Double {
        let speed = min(max(speed.speed, -1), 1)
        if self.speed.isFlat { return max(0.005, 1 + speed) }
        let threshold = max(0.4 - 0.25 * speed, 0.2)
        let most = 2 + 1.5 * speed
        if velocity < 0.07 { return min(10 * velocity + 0.3, most) }
        if velocity < threshold { return min(1, most) }
        return min(1 + (1.1 + 0.75 * speed) * (velocity - threshold), most)
    }

    /// The steps per millisecond that become this many pixels. More steps are always more pixels, so it can be narrowed down.
    private func stepVelocity(for pixels: Double) -> Double {
        var low = 0.0
        var high = pixels / 0.005
        for _ in 0..<40 {
            let middle = (low + high) / 2
            if middle * factor(at: middle) < pixels { low = middle } else { high = middle }
        }
        return high
    }
}

private func length(_ vector: SIMD2<Double>) -> Double { (vector * vector).sum().squareRoot() }
