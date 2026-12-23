/// Tells clicks, double clicks, holds and drags apart, and decides which button events other apps may see.
///
/// A press is either hidden completely or not at all, so no app ever sees half of one.
public struct ButtonEngine: Sendable {
    public enum Effect: Equatable, Sendable {
        case run(Action)
        /// The user made a plain click that has no action, but it was hidden while waiting. Send it again.
        case click(button: Int)
        case swipe(Swipe)
    }

    /// One step of a drag that the screen follows.
    public struct Swipe: Equatable, Sendable {
        public enum Phase: Sendable {
            case began, changed
            /// Let go: the screen goes the rest of the way.
            case ended
            /// Pulled back, barely moved or interrupted: the screen returns to where it was.
            case cancelled
        }

        public var action: Action
        public var phase: Phase
        /// 0 is the start and 1 is all the way. Sideways it can go below 0, towards the opposite Space.
        /// It stays between -1 and 1 unless `Distances.isLimited` is off.
        public var progress: Double
    }

    private struct Follow {
        /// Where the previous move events went, to tell at release if the hand was pulling back.
        static let memory = 0.05

        let action: Action
        let isSideways: Bool
        /// 1 when the drag goes right or down, -1 when it goes left or up.
        let sign: Double
        /// How far the mouse goes for all the way.
        let length: Double
        var distance = 0.0
        var recent: [(time: Double, distance: Double)] = []

        let isLimited: Bool

        var progress: Double {
            isLimited ? min(max(distance / length, isSideways ? -1 : 0), 1) : distance / length
        }
    }

    /// How far the mouse has to move, in the unit of the system's move events.
    public struct Distances: Sendable {
        /// Before a press counts as a drag. Less is a shaky click.
        public var drag = 40.0
        /// The same for a drag that the screen follows. It starts early because nothing is final until the button is up.
        public var follow = 15.0
        /// For the screen to go all the way. It takes less hand movement than the width of a screen.
        public var sideways = 500.0
        public var upOrDown = 350.0
        /// One drag ends at the next Space. Turn off where the screen can go on to the ones after it.
        public var isLimited = true

        public init() {}
    }

    private enum State {
        /// The button is down and could still become anything. `moved` is how far the mouse went since, down and right positive.
        case pressed(at: Double, moved: SIMD2<Double> = .zero)
        /// The screen follows the mouse.
        case following(Follow)
        /// The first click is over and a second one may follow.
        case released(deadline: Double)
        /// The action already ran. Only the release is left to hide.
        case done
    }

    /// How long a button stays down before it counts as a hold.
    private static let holdTime = 0.4

    public var settings = ButtonSettings()
    public var distances = Distances()
    /// The longest time between the starts of two clicks of a double click.
    public var doubleClickTime = 0.5
    /// Turn off when the Mac can't move the screen step by step.
    public var canFollow = false
    /// New presses go to other apps as they are.
    public var isPaused = false
    /// Only buttons whose events are being hidden.
    private var states: [Int: State] = [:]

    public init() {}

    /// When `advance(to:)` has to run next, or nil when nothing is waiting for time to pass.
    public var deadline: Double? {
        states.compactMap { deadline(of: $0.key, $0.value) }.min()
    }

    public var isFollowing: Bool {
        states.values.contains { if case .following = $0 { true } else { false } }
    }

    public func isHiding(_ button: Int) -> Bool {
        switch states[button] {
        case .pressed, .following, .done: true
        case .released, nil: false
        }
    }

    /// Call `isHiding` afterwards to learn if other apps may see the event.
    public mutating func press(_ button: Int, at time: Double) -> [Effect] {
        var effects = advance(to: time)
        let actions = isPaused ? [:] : settings.actions(for: button)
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
        switch states.removeValue(forKey: button) {
        case .following(let follow):
            let speed = follow.recent.filter { time - $0.time <= Follow.memory }.reduce(0) { $0 + $1.distance }
            let isPulledBack = speed * follow.distance < 0
            let isShaky = abs(follow.distance) < distances.drag - distances.follow
            effects.append(
                .swipe(
                    Swipe(
                        action: follow.action, phase: isPulledBack || isShaky ? .cancelled : .ended,
                        progress: follow.progress)))
        case .pressed(let start, _):
            let deadline = start + doubleClickTime
            if settings.actions(for: button)[.doubleClick] != nil, time < deadline {
                states[button] = .released(deadline: deadline)
            } else {
                effects.append(click(button))
            }
        default:
            break
        }
        return (true, effects)
    }

    /// Follows the mouse while a button is down. The first direction that goes far enough counts, and only once per press.
    public mutating func move(_ button: Int, by distance: SIMD2<Double>, at time: Double) -> [Effect] {
        var effects = advance(to: time)
        let actions = settings.actions(for: button)
        if case .following(var follow) = states[button] {
            let step = (follow.isSideways ? distance.x : distance.y) * follow.sign
            follow.distance += step
            follow.recent = follow.recent.filter { time - $0.time <= Follow.memory } + [(time, step)]
            states[button] = .following(follow)
            effects.append(.swipe(Swipe(action: follow.action, phase: .changed, progress: follow.progress)))
            return effects
        }
        guard case .pressed(let start, var moved) = states[button],
            !Set(actions.keys).isDisjoint(with: [.dragUp, .dragDown, .dragLeft, .dragRight])
        else { return effects }
        moved += distance
        let isSideways = abs(moved.x) > abs(moved.y)
        let along = isSideways ? moved.x : moved.y
        let direction: Trigger.Press = isSideways ? (along > 0 ? .dragRight : .dragLeft) : (along > 0 ? .dragDown : .dragUp)
        let action = actions[direction]
        if let action, canFollow, settings.followsMouse, action.canFollow {
            guard abs(along) >= distances.follow else {
                states[button] = .pressed(at: start, moved: moved)
                return effects
            }
            states[button] = .following(
                Follow(
                    action: action, isSideways: isSideways, sign: along > 0 ? 1 : -1,
                    length: isSideways ? distances.sideways : distances.upOrDown, isLimited: distances.isLimited))
            // macOS ignores a swipe that begins without a direction, so it can't begin at exactly 0.
            effects.append(.swipe(Swipe(action: action, phase: .began, progress: 0.001)))
            return effects
        }
        guard abs(along) >= distances.drag else {
            states[button] = .pressed(at: start, moved: moved)
            return effects
        }
        states[button] = .done
        effects += action.map { [.run($0)] } ?? []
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

    /// Forgets every press, for when events may have been missed. The effects put back a screen that is halfway.
    public mutating func reset() -> [Effect] {
        defer { states = [:] }
        return states.keys.sorted().flatMap { cancel($0) }
    }

    /// Makes the rest of a press do nothing, up to and including the release.
    public mutating func cancel(_ button: Int) -> [Effect] {
        guard isHiding(button), let state = states.updateValue(.done, forKey: button), case .following(let follow) = state
        else { return [] }
        return [.swipe(Swipe(action: follow.action, phase: .cancelled, progress: follow.progress))]
    }

    private func click(_ button: Int) -> Effect {
        settings.actions(for: button)[.click].map(Effect.run) ?? .click(button: button)
    }

    private func deadline(of button: Int, _ state: State) -> Double? {
        switch state {
        case .pressed(let start, _): settings.actions(for: button)[.hold] == nil ? nil : start + Self.holdTime
        case .released(let deadline): deadline
        case .following, .done: nil
        }
    }
}

extension Action {
    /// Actions that macOS can show step by step.
    fileprivate var canFollow: Bool {
        switch self {
        case .missionControl, .appExpose, .spaceLeft, .spaceRight: true
        default: false
        }
    }
}
