import Foundation

/// Turns wheel notches into a glide that starts softly and slows down to a stop.
///
/// The motion follows a critically damped spring, solved exactly for any time step,
/// so the frame rate changes neither the distance nor the feel.
public struct ScrollEngine: Sendable {
    private static let pixelsPerNotch = 50.0
    /// Up to this many notches per second every notch moves the same distance. Faster scrolling moves further.
    private static let steadyRate = 8.0
    private static let maxAcceleration = 4.0

    /// Vertical in x, horizontal in y, each -1, 0 or 1.
    private var direction = SIMD2<Int>.zero
    private var remaining = 0.0
    private var velocity = 0.0
    /// The part of a pixel that is still owed, because events carry whole pixels.
    private var fraction = 0.0
    private var lastNotch = -Double.infinity
    private var lastGap = Double.infinity

    public init() {}

    public var isMoving: Bool { remaining > 0 }

    // shortcut: every wheel event counts as one notch, read the raw deltas if a high-resolution wheel scrolls too far.
    public mutating func addNotch(direction newDirection: SIMD2<Int>, at time: Double, speed: Double) {
        if newDirection != direction {
            stop()
            direction = newDirection
        }
        let gap = time - lastNotch
        // The mean of two gaps evens out notches that Bluetooth delivers in pairs.
        let rate = 2 / max(gap + lastGap, 0.001)
        let acceleration = min(max(rate / Self.steadyRate, 1), Self.maxAcceleration)
        remaining += Self.pixelsPerNotch * speed * acceleration
        lastNotch = time
        lastGap = gap
    }

    /// Moves time forward and returns the whole pixels to scroll now.
    public mutating func step(by time: Double, smoothness: ScrollSettings.Smoothness) -> SIMD2<Int> {
        guard isMoving else { return .zero }
        let rate = smoothness.settleRate
        let decay = exp(-rate * time)
        let pull = rate * remaining - velocity
        var left = (remaining + pull * time) * decay
        velocity = (velocity + rate * pull * time) * decay
        if left < 0.5 {
            left = 0
            velocity = 0
        }
        fraction += remaining - left
        remaining = left

        // The tiny extra keeps rounding errors from holding back a finished pixel.
        let pixels = (fraction + 1e-6).rounded(.down)
        fraction -= pixels
        return direction &* Int(pixels)
    }

    public mutating func stop() {
        self = ScrollEngine()
    }
}

extension ScrollSettings.Smoothness {
    /// How fast the glide closes in on its target, per second. 95% of the distance is done after about 4.7 / rate.
    fileprivate var settleRate: Double {
        switch self {
        case .off: 1000
        case .medium: 20
        case .high: 11
        }
    }
}
