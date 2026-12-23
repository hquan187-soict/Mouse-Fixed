import AppKit
import MouseCore
import os

/// Hides the presses that have an action from other apps and runs the action instead.
final class ButtonHandler: Sendable {
    private struct State {
        var engine = ButtonEngine()
        /// The hidden presses, kept to send them again if they turn out to be plain clicks.
        var presses: [Int: CGEvent] = [:]
        var capture: (@MainActor (Int) -> Void)?
        /// Where the pointer stays while the screen follows the mouse.
        var anchor: CGPoint?
    }

    /// Locked because the tap thread has to decide on each event right away, while timers and settings use the main thread.
    private let state = OSAllocatedUnfairLock(uncheckedState: State())
    private let runner: any ActionRunner
    private let swiper: (any Swiper)?

    /// Without a `swiper` every drag switches at once.
    @MainActor
    init(settings: ButtonSettings, runner: any ActionRunner, swiper: (any Swiper)?) {
        self.runner = runner
        self.swiper = swiper
        apply(settings)
    }

    @MainActor
    func apply(_ settings: ButtonSettings) {
        let doubleClickTime = NSEvent.doubleClickInterval
        let canFollow = swiper != nil
        state.withLock {
            $0.engine.canFollow = canFollow
            $0.engine.settings = settings
            $0.engine.doubleClickTime = doubleClickTime
        }
    }

    /// While paused, new presses go to other apps as they are.
    func setPaused(_ isPaused: Bool) {
        state.withLock { $0.engine.isPaused = isPaused }
    }

    /// Gives the next button that is pressed to `handler` instead of using it. The left button is never captured.
    func capture(_ handler: (@MainActor (Int) -> Void)?) {
        state.withLock { $0.capture = handler }
    }

    /// Runs on the tap thread. Returns false to hide the event from other apps.
    func handle(_ type: CGEventType, _ event: CGEvent) -> Bool {
        let button = Int(event.getIntegerValueField(.mouseEventButtonNumber))
        switch type {
        case .leftMouseDown, .rightMouseDown, .otherMouseDown:
            return press(button, event)
        case .leftMouseUp, .rightMouseUp, .otherMouseUp:
            let isHidden = update { $0.release(button, at: CACurrentMediaTime()) }
            return !isHidden
        case .leftMouseDragged, .rightMouseDragged, .otherMouseDragged:
            let distance = SIMD2(
                event.getDoubleValueField(.mouseEventDeltaX), event.getDoubleValueField(.mouseEventDeltaY))
            let isHidden = update { engine in
                let isHidden = engine.isHiding(button)
                return (isHidden, isHidden ? engine.move(button, by: distance, at: CACurrentMediaTime()) : [])
            }
            if isHidden {
                // Apps never saw the press, so for them this is a plain move.
                event.type = .mouseMoved
            }
            return !holdPointer(event)
        case .mouseMoved:
            let distance = SIMD2(
                event.getDoubleValueField(.mouseEventDeltaX), event.getDoubleValueField(.mouseEventDeltaY))
            updateDragKey(event.flags)
            _ = update { (false, $0.move(Trigger.dragKey, by: distance, at: CACurrentMediaTime())) }
            return !holdPointer(event)
        case .flagsChanged:
            updateDragKey(event.flags)
            return true
        case .scrollWheel:
            // The key may be held to zoom, and the hand is never perfectly still.
            _ = update { (false, $0.cancel(Trigger.dragKey)) }
            return true
        case .keyDown:
            // The key belongs to a keyboard shortcut. Which one doesn't matter, so it is not even read.
            _ = update { (false, $0.cancel(Trigger.dragKey)) }
            return true
        default:
            return true
        }
    }

    /// Forgets every press, because releases may have been missed.
    func reset() {
        let effects = state.withLock {
            $0.presses = [:]
            $0.anchor = nil
            return $0.engine.reset()
        }
        perform(effects)
    }

    /// Treats the key like a button, as long as no other modifier key is down.
    private func updateDragKey(_ flags: CGEventFlags) {
        let time = CACurrentMediaTime()
        _ = update { engine in
            guard let key = engine.settings.dragKey else { return (false, []) }
            let isHeld = engine.isHiding(Trigger.dragKey)
            let modifiers = flags.modifierKeys
            if modifiers == [key] {
                return (false, isHeld ? [] : engine.press(Trigger.dragKey, at: time))
            }
            if modifiers.contains(key) {
                return (false, engine.cancel(Trigger.dragKey))
            }
            return (false, isHeld ? engine.release(Trigger.dragKey, at: time).effects : [])
        }
    }

    /// Keeps the pointer in place while the screen follows the mouse. Returns true if the event must be hidden for that.
    private func holdPointer(_ event: CGEvent) -> Bool {
        let location = event.location
        let anchor = state.withLock { state -> CGPoint? in
            guard state.engine.isFollowing else { return nil }
            state.anchor = state.anchor ?? location
            return state.anchor
        }
        guard let anchor else { return false }
        CGWarpMouseCursorPosition(anchor)
        // Without this macOS ignores the mouse for a moment after each warp.
        CGAssociateMouseAndMouseCursorPosition(1)
        return true
    }

    private func press(_ button: Int, _ event: CGEvent) -> Bool {
        // A click with the key held is meant for the app below.
        _ = update { (false, $0.cancel(Trigger.dragKey)) }
        let capture = state.withLock { state -> (@MainActor (Int) -> Void)? in
            guard button != 0, let capture = state.capture else { return nil }
            state.capture = nil
            state.engine.ignore(button)
            return capture
        }
        if let capture {
            DispatchQueue.main.async { capture(button) }
            return false
        }

        // Taken before the engine runs, because a click that has just ended still needs the event of its own press.
        let copy = event.copy()
        let isHidden = update { engine in
            let effects = engine.press(button, at: CACurrentMediaTime())
            return (engine.isHiding(button), effects)
        }
        if isHidden {
            state.withLockUnchecked { $0.presses[button] = copy }
        }
        return !isHidden
    }

    private func update(_ change: (inout ButtonEngine) -> (isHidden: Bool, effects: [ButtonEngine.Effect])) -> Bool {
        let (result, clicks, deadline) = state.withLockUnchecked { state in
            let result = change(&state.engine)
            if !state.engine.isFollowing {
                state.anchor = nil
            }
            let clicks = result.effects.compactMap { effect in
                if case .click(let button) = effect { state.presses[button] } else { nil }
            }
            return (result, clicks, state.engine.deadline)
        }
        for click in clicks {
            click.postAsClick()
        }
        perform(result.effects)
        if let deadline {
            DispatchQueue.main.asyncAfter(deadline: .now() + max(deadline - CACurrentMediaTime(), 0)) {
                _ = self.update { (false, $0.advance(to: CACurrentMediaTime())) }
            }
        }
        return result.isHidden
    }

    private func perform(_ effects: [ButtonEngine.Effect]) {
        for effect in effects {
            switch effect {
            case .run(let action): DispatchQueue.main.async { self.runner.run(action) }
            case .swipe(let swipe): swiper?.send(swipe)
            case .click: break  // Needs the event of the press, so `update` sends it.
            }
        }
    }
}

extension CGEventFlags {
    var modifierKeys: Set<ButtonSettings.ModifierKey> {
        Set(ButtonSettings.ModifierKey.allCases.filter { contains($0.flag) })
    }
}

extension ButtonSettings.ModifierKey {
    var flag: CGEventFlags {
        switch self {
        case .option: .maskAlternate
        case .control: .maskControl
        case .shift: .maskShift
        case .command: .maskCommand
        }
    }
}

extension CGEvent {
    /// Sends this press and its release to other apps, past our own tap.
    fileprivate func postAsClick() {
        guard let release = copy() else { return }
        release.type = type == .rightMouseDown ? .rightMouseUp : .otherMouseUp
        for event in [self, release] {
            event.setIntegerValueField(.eventSourceUserData, value: EventTap.ownEventMark)
            event.post(tap: .cgSessionEventTap)
        }
    }
}
