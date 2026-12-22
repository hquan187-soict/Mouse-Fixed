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
    }

    /// Locked because the tap thread has to decide on each event right away, while timers and settings use the main thread.
    private let state = OSAllocatedUnfairLock(uncheckedState: State())
    private let runner: any ActionRunner

    @MainActor
    init(settings: ButtonSettings, runner: any ActionRunner) {
        self.runner = runner
        apply(settings)
    }

    @MainActor
    func apply(_ settings: ButtonSettings) {
        let doubleClickTime = NSEvent.doubleClickInterval
        state.withLock {
            $0.engine.settings = settings
            $0.engine.doubleClickTime = doubleClickTime
        }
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
            return true
        default:
            return true
        }
    }

    /// Forgets every press, because releases may have been missed.
    func reset() {
        state.withLock {
            $0.engine.reset()
            $0.presses = [:]
        }
    }

    private func press(_ button: Int, _ event: CGEvent) -> Bool {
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
            let clicks = result.effects.compactMap { effect in
                if case .click(let button) = effect { state.presses[button] } else { nil }
            }
            return (result, clicks, state.engine.deadline)
        }
        for click in clicks {
            click.postAsClick()
        }
        for case .run(let action) in result.effects {
            DispatchQueue.main.async { self.runner.run(action) }
        }
        if let deadline {
            DispatchQueue.main.asyncAfter(deadline: .now() + max(deadline - CACurrentMediaTime(), 0)) {
                _ = self.update { (false, $0.advance(to: CACurrentMediaTime())) }
            }
        }
        return result.isHidden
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
