import AppKit
import MouseCore
import os

/// Replaces the wheel's jumps with a glide drawn in step with the display. The trackpad is left alone.
@MainActor
final class SmoothScroller: NSObject {
    var settings: ScrollSettings {
        didSet {
            stop()
            let settings = settings
            tapSettings.withLock { $0 = settings }
        }
    }

    /// The tap thread's copy, because it has to decide on each event right away.
    private nonisolated let tapSettings: OSAllocatedUnfairLock<ScrollSettings>
    private var engine = ScrollEngine()
    /// Exists only while gliding, so an idle app draws no frames.
    private var link: CADisplayLink?
    private var lastFrame = 0.0
    private var flags: CGEventFlags = []

    init(settings: ScrollSettings) {
        self.settings = settings
        tapSettings = OSAllocatedUnfairLock(initialState: settings)
        super.init()
        NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.stop() }
        }
    }

    /// Runs on the tap thread. Returns false when the glide takes the event's place.
    nonisolated func handle(_ type: CGEventType, _ event: CGEvent) -> Bool {
        switch type {
        case .scrollWheel:
            return handleScroll(event)
        case .leftMouseDown, .rightMouseDown, .otherMouseDown:
            DispatchQueue.main.async { self.stop() }
            return true
        default:
            return true
        }
    }

    private nonisolated func handleScroll(_ event: CGEvent) -> Bool {
        guard event.getIntegerValueField(.scrollWheelEventIsContinuous) == 0 else {
            // A finger on the trackpad ends the glide. Its momentum does not, or it would fight the wheel.
            if event.getIntegerValueField(.scrollWheelEventMomentumPhase) == 0 {
                DispatchQueue.main.async { self.stop() }
            }
            return true
        }
        let flags = event.flags
        // These zoom the screen or the page, which works in notches.
        guard flags.isDisjoint(with: [.maskControl, .maskCommand]) else {
            DispatchQueue.main.async { self.stop() }
            return true
        }

        let settings = tapSettings.withLock { $0 }
        let vertical = event.getDoubleValueField(.scrollWheelEventFixedPtDeltaAxis1)
        let horizontal = event.getDoubleValueField(.scrollWheelEventFixedPtDeltaAxis2)
        guard settings.smoothness != .off else {
            if settings.reverseVertical {
                event.reverseScroll(.scrollWheelEventDeltaAxis1, .scrollWheelEventFixedPtDeltaAxis1, .scrollWheelEventPointDeltaAxis1)
            }
            if settings.reverseHorizontal {
                event.reverseScroll(.scrollWheelEventDeltaAxis2, .scrollWheelEventFixedPtDeltaAxis2, .scrollWheelEventPointDeltaAxis2)
            }
            return true
        }

        var direction = SIMD2(
            vertical.direction * (settings.reverseVertical ? -1 : 1),
            horizontal.direction * (settings.reverseHorizontal ? -1 : 1))
        // macOS turns Shift + wheel sideways only for events that move by notches, so the glide has to do it itself.
        if flags.contains(.maskShift), direction.y == 0 {
            direction = SIMD2(0, direction.x)
        }
        guard direction != .zero else { return true }
        let time = CACurrentMediaTime()
        DispatchQueue.main.async {
            self.scroll(direction, at: time, flags: flags)
        }
        return false
    }

    func stop() {
        link?.invalidate()
        link = nil
        engine.stop()
    }

    private func scroll(_ direction: SIMD2<Int>, at time: Double, flags: CGEventFlags) {
        engine.addNotch(direction: direction, at: time, speed: settings.speed)
        self.flags = flags
        // A link that went quiet belongs to a display that is gone.
        if link == nil || time - lastFrame > 0.25 {
            link?.invalidate()
            let pointer = NSEvent.mouseLocation
            let screen = NSScreen.screens.first { NSMouseInRect(pointer, $0.frame, false) } ?? NSScreen.main
            link = screen?.displayLink(target: self, selector: #selector(drawFrame))
            link?.add(to: .main, forMode: .common)
            lastFrame = time
        }
    }

    @objc private func drawFrame(_ link: CADisplayLink) {
        let pixels = engine.step(by: max(link.targetTimestamp - lastFrame, 0), smoothness: settings.smoothness)
        lastFrame = link.targetTimestamp
        if pixels != .zero {
            post(pixels)
        }
        if !engine.isMoving {
            link.invalidate()
            self.link = nil
        }
    }

    private func post(_ pixels: SIMD2<Int>) {
        guard
            let event = CGEvent(
                scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 2,
                wheel1: Int32(pixels.x), wheel2: Int32(pixels.y), wheel3: 0)
        else { return }
        event.flags = flags
        event.setIntegerValueField(.eventSourceUserData, value: EventTap.ownEventMark)
        event.post(tap: .cgSessionEventTap)
    }
}

extension CGEvent {
    /// Apps read different ones of these three, so all must agree.
    fileprivate func reverseScroll(_ lines: CGEventField, _ fixedPoint: CGEventField, _ pixels: CGEventField) {
        let oldLines = getIntegerValueField(lines)
        let oldFixedPoint = getDoubleValueField(fixedPoint)
        let oldPixels = getIntegerValueField(pixels)
        // Setting the lines makes macOS recompute the other two, so it goes first.
        setIntegerValueField(lines, value: -oldLines)
        setDoubleValueField(fixedPoint, value: -oldFixedPoint)
        setIntegerValueField(pixels, value: -oldPixels)
    }
}

extension Double {
    fileprivate var direction: Int { self > 0 ? 1 : self < 0 ? -1 : 0 }
}
