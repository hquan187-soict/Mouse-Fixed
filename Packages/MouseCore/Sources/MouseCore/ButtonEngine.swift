/// Tells clicks, double clicks, holds and drags apart, and decides which button events other apps may see.
///
/// A press is either hidden completely or not at all, so no app ever sees half of one.
public struct ButtonEngine: Sendable {
    public enum Effect: Equatable, Sendable {
        case run(Action)
        /// The user made a plain click that has no action, but it was hidden while waiting. Send it again.
        case click(button: Int)
    }

    private enum State {
        /// The button is down and could still become anything. `moved` is how far the mouse went since, down and right positive.
        case pressed(at: Double, moved: SIMD2<Double> = .zero)
        /// The first click is over and a second one may follow.
        case released(deadline: Double)
        /// The action already ran. Only the release is left to hide.
        case done
    }

    /// How long a button stays down before it counts as a hold.
    private static let holdTime = 0.4
    /// How far the mouse moves before a press counts as a drag. Less is a shaky click.
    private static let dragDistance = 40.0

    public var settings = ButtonSettings()
    /// The longest time between the starts of two clicks of a double click.
    public var doubleClickTime = 0.5
    /// Only buttons whose events are being hidden.
    private var states: [Int: State] = [:]

    public init() {}

    /// When `advance(to:)` has to run next, or nil when nothing is waiting for time to pass.
    public var deadline: Double? {
        states.compactMap { deadline(of: $0.key, $0.value) }.min()
    }

    public func isHiding(_ button: Int) -> Bool {
        switch states[button] {
        case .pressed, .done: true
        case .released, nil: false
        }
    }

    /// Call `isHiding` afterwards to learn if other apps may see the event.
    public mutating func press(_ button: Int, at time: Double) -> [Effect] {
        var effects = advance(to: time)
        let actions = settings.actions(for: button)
        if case .released = states[button] {
            // `advance` has already removed a click that waited too long.
            states[button] = .done
            effects.append(actions[.doubleClick].map(Effect.run) ?? .click(button: button))
        } else if actions.isEmpty {
            // Also clears a press whose release never arrived.
            states[button] = nil
        } else if let click = actions[.click], actions.count == 1 {
            // Nothing else is possible, so there is no reason to wait.
            states[button] = .done
            effects.append(.run(click))
        } else {
            states[button] = .pressed(at: time)
        }
        return effects
    }

    /// Returns whether other apps may see the release, and what to do.
    public mutating func release(_ button: Int, at time: Double) -> (isHidden: Bool, effects: [Effect]) {
        var effects = advance(to: time)
        guard isHiding(button) else { return (false, effects) }
        if case .pressed(let start, _) = states.removeValue(forKey: button) {
            let deadline = start + doubleClickTime
            if settings.actions(for: button)[.doubleClick] != nil, time < deadline {
                states[button] = .released(deadline: deadline)
            } else {
                effects.append(click(button))
            }
        }
        return (true, effects)
    }

    /// Follows the mouse while a button is down. The first direction that goes far enough counts, and only once per press.
    public mutating func move(_ button: Int, by distance: SIMD2<Double>, at time: Double) -> [Effect] {
        var effects = advance(to: time)
        let actions = settings.actions(for: button)
        guard case .pressed(let start, var moved) = states[button],
            !Set(actions.keys).isDisjoint(with: [.dragUp, .dragDown, .dragLeft, .dragRight])
        else { return effects }
        moved += distance
        let isSideways = abs(moved.x) > abs(moved.y)
        guard abs(isSideways ? moved.x : moved.y) >= Self.dragDistance else {
            states[button] = .pressed(at: start, moved: moved)
            return effects
        }
        states[button] = .done
        let direction: Trigger.Press =
            isSideways ? (moved.x > 0 ? .dragRight : .dragLeft) : (moved.y > 0 ? .dragDown : .dragUp)
        effects += actions[direction].map { [.run($0)] } ?? []
        return effects
    }

    /// Hides the current press of a button without running an action.
    public mutating func ignore(_ button: Int) {
        states[button] = .done
    }

    /// Settles every press whose waiting time is over.
    public mutating func advance(to time: Double) -> [Effect] {
        var effects: [Effect] = []
        for (button, state) in states.sorted(by: { $0.key < $1.key }) {
            guard let deadline = deadline(of: button, state), time >= deadline else { continue }
            if case .pressed = state {
                states[button] = .done
                effects.append(contentsOf: settings.actions(for: button)[.hold].map { [.run($0)] } ?? [])
            } else {
                states[button] = nil
                effects.append(click(button))
            }
        }
        return effects
    }

    /// Forgets every press, for when events may have been missed.
    public mutating func reset() {
        states = [:]
    }

    private func click(_ button: Int) -> Effect {
        settings.actions(for: button)[.click].map(Effect.run) ?? .click(button: button)
    }

    private func deadline(of button: Int, _ state: State) -> Double? {
        switch state {
        case .pressed(let start, _): settings.actions(for: button)[.hold] == nil ? nil : start + Self.holdTime
        case .released(let deadline): deadline
        case .done: nil
        }
    }
}
