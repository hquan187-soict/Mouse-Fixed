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
    /// One slow notch zooms by about 16%.
    private static let zoomPerPixel = 0.003

    private var engine = ScrollEngine()
    /// Exists only while gliding or zooming, so an idle app draws no frames.
    private var link: CADisplayLink?
    private var lastFrame = 0.0
    private var flags: CGEventFlags = []
    private var isZooming = false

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
        let settings = tapSettings.withLock { $0 }
        let effect = settings.effect(of: event.flags.modifierKeys)
        guard effect != .nothing else {
            DispatchQueue.main.async { self.stop() }
            return true
        }
        let time = CACurrentMediaTime()
        let vertical = event.getDoubleValueField(.scrollWheelEventFixedPtDeltaAxis1)
        let horizontal = event.getDoubleValueField(.scrollWheelEventFixedPtDeltaAxis2)
        if effect == .zoom {
            guard vertical != 0 else { return true }
            // Turning the wheel away from the hand zooms in, whatever the scroll direction is.
            let direction = SIMD2(vertical.direction * (UserDefaults.standard.scrollsNaturally ? -1 : 1), 0)
            DispatchQueue.main.async {
                self.zoom(direction, at: time)
            }
            return false
        }
        var flags = event.flags
        if effect == .scrollSideways, let key = settings.sidewaysKey {
            // Apps would give the key a meaning of its own.
            flags.remove(key.flag)
        }
        guard settings.smoothness != .off else {
            if settings.reverseVertical {
                event.reverseScroll(.scrollWheelEventDeltaAxis1, .scrollWheelEventFixedPtDeltaAxis1, .scrollWheelEventPointDeltaAxis1)
            }
            if settings.reverseHorizontal {
                event.reverseScroll(.scrollWheelEventDeltaAxis2, .scrollWheelEventFixedPtDeltaAxis2, .scrollWheelEventPointDeltaAxis2)
            }
            if effect == .scrollSideways, horizontal == 0 {
                event.turnScrollSideways()
                event.flags = flags
            }
            return true
        }

        var direction = SIMD2(
            vertical.direction * (settings.reverseVertical ? -1 : 1),
            horizontal.direction * (settings.reverseHorizontal ? -1 : 1))
        if effect == .scrollSideways, direction.y == 0 {
            direction = SIMD2(0, direction.x)
        }
        guard direction != .zero else { return true }
        DispatchQueue.main.async { [flags] in
            self.scroll(direction, at: time, flags: flags)
        }
        return false
    }

    func stop() {
        link?.invalidate()
        link = nil
        engine.stop()
        if isZooming {
            isZooming = false
            CGEvent.postPinch(.ended)
        }
    }

    private func scroll(_ direction: SIMD2<Int>, at time: Double, flags: CGEventFlags) {
        if isZooming {
            stop()
        }
        engine.addNotch(direction: direction, at: time, speed: settings.speed)
        self.flags = flags
        startLink(at: time)
    }

    private func zoom(_ direction: SIMD2<Int>, at time: Double) {
        if !isZooming {
            stop()
            isZooming = true
            CGEvent.postPinch(.began)
        }
        engine.addNotch(direction: direction, at: time, speed: 1)
        startLink(at: time)
    }

    private func startLink(at time: Double) {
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
            if isZooming {
                CGEvent.postPinch(.changed, by: Double(pixels.x) * Self.zoomPerPixel)
            } else {
                post(pixels)
            }
        }
        // Until the key is up the fingers stay on the pretend trackpad. Chrome ignores a pinch as short as one notch.
        if !engine.isMoving, !(isZooming && isZoomKeyDown) {
            stop()
        }
    }

    private var isZoomKeyDown: Bool {
        settings.zoomKey.map { CGEventSource.flagsState(.combinedSessionState).contains($0.flag) } ?? false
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

extension CGEvent {
    /// Pretends to be two fingers on a trackpad, for the app in front.
    ///
    /// The functions are public but these numbers are not, so a macOS update can break it. Then the zoom does nothing.
    fileprivate static func postPinch(_ phase: CGGesturePhase, by magnification: Double = 0) {
        guard
            let event = CGEvent(source: nil),
            let gesture = CGEventType(rawValue: 29),
            let kindField = CGEventField(rawValue: 110),
            let magnificationField = CGEventField(rawValue: 113),
            let phaseField = CGEventField(rawValue: 132)
        else { return }
        event.type = gesture
        event.flags = []
        event.setIntegerValueField(kindField, value: 8)
        event.setDoubleValueField(magnificationField, value: magnification)
        event.setIntegerValueField(phaseField, value: Int64(phase.rawValue))
        event.setIntegerValueField(.eventSourceUserData, value: EventTap.ownEventMark)
        event.post(tap: .cgSessionEventTap)
    }

    /// Makes a vertical notch horizontal.
    fileprivate func turnScrollSideways() {
        let lines = getIntegerValueField(.scrollWheelEventDeltaAxis1)
        let fixedPoint = getDoubleValueField(.scrollWheelEventFixedPtDeltaAxis1)
        let pixels = getIntegerValueField(.scrollWheelEventPointDeltaAxis1)
        // Setting the lines makes macOS recompute the other two, so it goes first.
        setIntegerValueField(.scrollWheelEventDeltaAxis1, value: 0)
        setDoubleValueField(.scrollWheelEventFixedPtDeltaAxis1, value: 0)
        setIntegerValueField(.scrollWheelEventPointDeltaAxis1, value: 0)
        setIntegerValueField(.scrollWheelEventDeltaAxis2, value: lines)
        setDoubleValueField(.scrollWheelEventFixedPtDeltaAxis2, value: fixedPoint)
        setIntegerValueField(.scrollWheelEventPointDeltaAxis2, value: pixels)
    }
}

extension Double {
    fileprivate var direction: Int { self > 0 ? 1 : self < 0 ? -1 : 0 }
}
