import MouseCore

public struct Settings: Codable, Equatable, Sendable {
    public var scroll = ScrollSettings()
    public var buttons = ButtonSettings.initial
    /// When this is off, the service leaves every mouse alone.
    public var isEnabled = true

    public init() {}
}

/// Turns what real mice do into what the devices in software do.
public struct Translator: Sendable {
    /// 120 is one notch of a wheel, for every program on Linux.
    private static let notch = 120
    /// libinput holds back the first 60 units after half a second of rest or a change of direction.
    private static let heldBack = 60
    private static let rest = 0.45
    private static let frame = 0.005
    /// Between a press and a release that are sent for a click.
    private static let clickTime = 0.03

    /// How many steps of the mouse make one workspace, and the overview.
    static let sideways = 1500.0
    static let upOrDown = 1125.0

    public var settings: Settings {
        didSet { apply() }
    }
    public var desktop: Desktop {
        didSet { apply() }
    }

    /// Reports the next button that is pressed instead of using it. The left button is never captured.
    public var isCapturing = false

    /// In units, and units per millimeter.
    public static let padSize = (
        width: Int32(Touchpad.width * Touchpad.resolution), height: Int32(Touchpad.height * Touchpad.resolution),
        resolution: Int32(Touchpad.resolution)
    )

    private var buttons = ButtonEngine()
    private var wheel = ScrollEngine(notchDistance: Double(notch))
    private var pad = Touchpad()
    private var pointer = Pointer()
    /// The real mice by number, with their buttons that are down.
    private var held: [Int: Set<Int>] = [:]
    /// Buttons that were clicked in software and have to come up again.
    private var releases: [(time: Double, button: Int)] = []
    private var lastStep = 0.0
    private var lastScroll = -Double.infinity
    private var direction = SIMD2<Int>.zero
    /// Scrolled since the last whole notch, for programs that only know notches.
    private var partOfNotch = 0

    public init(settings: Settings, desktop: Desktop) {
        self.settings = settings
        self.desktop = desktop
        // A mouse counts finer steps than macOS does.
        buttons.distances.drag = 120
        buttons.distances.sideways = Self.sideways
        buttons.distances.upOrDown = Self.upOrDown
        buttons.distances.isLimited = false
        apply()
    }

    private mutating func apply() {
        buttons.settings = settings.buttons
        buttons.canFollow = desktop.canFollow
        pointer.speed = desktop.pointer ?? PointerSpeed()
    }

    var isFollowing: Bool { buttons.isFollowing }

    /// When `advance(to:)` has to run next, or nil when nothing is going on.
    public var deadline: Double? {
        [
            buttons.deadline, releases.first?.time, wheel.isMoving ? lastStep + Self.frame : nil,
            pad.isActive || pointer.isMoving ? lastStep + Touchpad.interval : nil,
        ].compactMap { $0 }.min()
    }

    /// Handles the events that a mouse reported together.
    public mutating func handle(_ events: [Event], from mouse: Int, at time: Double) -> [Output] {
        var output = advance(to: time)
        var moved = SIMD2<Int32>.zero
        for event in events {
            switch (event.kind, event.code) {
            case (.key, Code.btnLeft...Code.btnTask):
                let button = Int(event.code - Code.btnLeft)
                switch event.value {
                case 0: output += release(button, of: mouse, at: time)
                case 1: output += press(button, of: mouse, at: time)
                default: break
                }
            case (.relative, Code.relX): moved.x += event.value
            case (.relative, Code.relY): moved.y += event.value
            case (.relative, Code.relWheel): output += scroll(SIMD2(Int(event.value), 0), at: time)
            case (.relative, Code.relHWheel): output += scroll(SIMD2(0, Int(event.value)), at: time)
            case (.relative, Code.relWheelHiRes), (.relative, Code.relHWheelHiRes): output += pass(event)
            default: break
            }
        }
        if moved != .zero {
            output += move(moved, of: mouse, at: time)
        }
        return output
    }

    /// Corrects the buttons after events were lost. Nothing is known about what happened in between.
    public mutating func resync(_ down: Set<Int>, of mouse: Int, at time: Double) -> [Output] {
        let old = held[mouse, default: []]
        return old.subtracting(down).sorted().flatMap { release($0, of: mouse, at: time) }
            + down.subtracting(old).sorted().flatMap { press($0, of: mouse, at: time) }
    }

    /// A mouse that is gone must not leave a button down.
    public mutating func remove(_ mouse: Int, at time: Double) -> [Output] {
        defer { held[mouse] = nil }
        // Half a gesture is not something the user decided on.
        let cancelled = held[mouse, default: []].sorted().flatMap { buttons.cancel($0) }
        return perform(cancelled, at: time) + resync([], of: mouse, at: time)
    }

    public mutating func advance(to time: Double) -> [Output] {
        var output: [Output] = []
        while let first = releases.first, first.time <= time {
            releases.removeFirst()
            output.append(button(first.button, isDown: false))
        }
        output += perform(buttons.advance(to: time), at: time)
        output += pad.advance(to: time)
        output += mouse(pointer.advance(to: time))
        if wheel.isMoving {
            output += send(wheel.step(by: max(time - lastStep, 0), smoothness: settings.scroll.smoothness), at: time)
        }
        lastStep = time
        return output
    }

    // MARK: Buttons

    private mutating func press(_ number: Int, of mouse: Int, at time: Double) -> [Output] {
        guard held[mouse, default: []].insert(number).inserted else { return [] }
        wheel.stop()
        if isCapturing, number != 0 {
            isCapturing = false
            buttons.ignore(number)
            return [.captured(button: number)]
        }
        let effects = perform(buttons.press(number, at: time), at: time)
        return effects + (buttons.isHiding(number) ? [] : [button(number, isDown: true)])
    }

    private mutating func release(_ number: Int, of mouse: Int, at time: Double) -> [Output] {
        guard held[mouse, default: []].remove(number) != nil else { return [] }
        let result = buttons.release(number, at: time)
        return perform(result.effects, at: time) + (result.isHidden ? [] : [button(number, isDown: false)])
    }

    private mutating func move(_ distance: SIMD2<Int32>, of mouse: Int, at time: Double) -> [Output] {
        let wasFollowing = buttons.isFollowing
        var output: [Output] = []
        for number in held[mouse, default: []].sorted() where buttons.isHiding(number) {
            output += perform(
                buttons.move(number, by: SIMD2(Double(distance.x), Double(distance.y)), at: time), at: time)
        }
        if wasFollowing {
            pointer.add(distance)
            return output
        }
        var events: [Event] = []
        if distance.x != 0 { events.append(Event(.relative, Code.relX, distance.x)) }
        if distance.y != 0 { events.append(Event(.relative, Code.relY, distance.y)) }
        return output + [.mouse(events)]
    }

    private mutating func perform(_ effects: [ButtonEngine.Effect], at time: Double) -> [Output] {
        effects.flatMap { effect in
            switch effect {
            case .run(let action): run(action, at: time)
            case .click(let number): click(number, at: time)
            case .swipe(let swipe): follow(swipe, at: time)
            }
        }
    }

    private mutating func follow(_ swipe: ButtonEngine.Swipe, at time: Double) -> [Output] {
        if swipe.phase == .began {
            pointer.begin(isSideways: [.spaceLeft, .spaceRight].contains(swipe.action), at: time)
        }
        return pad.handle(swipe, at: time)
    }

    private func mouse(_ events: [Event]) -> [Output] { events.isEmpty ? [] : [.mouse(events)] }

    private mutating func run(_ action: Action, at time: Double) -> [Output] {
        switch action {
        case .back: return click(3, at: time)
        case .forward: return click(4, at: time)
        case .openApp(let app): return [.openApp(app)]
        default:
            // One frame per key, so the modifiers are down before the key that needs them.
            guard let keys = desktop.keys(for: action) else { return [] }
            return keys.map { .keyboard([Event(.key, $0, 1)]) } + keys.reversed().map { .keyboard([Event(.key, $0, 0)]) }
        }
    }

    private mutating func click(_ number: Int, at time: Double) -> [Output] {
        // The last click of the same button may still be down.
        let early = releases.contains { $0.button == number }
        releases.removeAll { $0.button == number }
        releases.append((time + Self.clickTime, number))
        return (early ? [button(number, isDown: false)] : []) + [button(number, isDown: true)]
    }

    private func button(_ number: Int, isDown: Bool) -> Output {
        .mouse([Event(.key, Code.btnLeft + UInt16(number), isDown ? 1 : 0)])
    }

    // MARK: Scrolling

    private var reversed: SIMD2<Int> {
        SIMD2(settings.scroll.reverseVertical ? -1 : 1, settings.scroll.reverseHorizontal ? -1 : 1)
    }

    /// Fine steps of the wheel only matter when nothing else makes them.
    private func pass(_ event: Event) -> [Output] {
        guard settings.scroll.smoothness == .off, !buttons.isFollowing else { return [] }
        let sign = event.code == Code.relWheelHiRes || event.code == Code.relWheel ? reversed.x : reversed.y
        return [.mouse([Event(event.kind, event.code, event.value * Int32(sign))])]
    }

    private mutating func scroll(_ notches: SIMD2<Int>, at time: Double) -> [Output] {
        guard !buttons.isFollowing else { return [] }
        guard settings.scroll.smoothness != .off else {
            return pass(
                notches.x != 0
                    ? Event(.relative, Code.relWheel, Int32(notches.x)) : Event(.relative, Code.relHWheel, Int32(notches.y)))
        }
        let count = abs(notches.x + notches.y)
        guard count > 0 else { return [] }
        let new = SIMD2(notches.x.signum(), notches.y.signum()) &* reversed
        let isTurned = new != direction
        if isTurned {
            direction = new
            partOfNotch = 0
        }
        // Any program of the user can send settings. A distance that doesn't fit into a number would end the service.
        let speed = min(max(settings.scroll.speed, 0.1), 10)
        for _ in 0..<count {
            wheel.addNotch(direction: new, at: time, speed: speed)
        }
        guard isTurned || time - lastScroll > Self.rest else { return [] }
        return send(wheel.skip(Self.heldBack, smoothness: settings.scroll.smoothness), at: time)
    }

    private mutating func send(_ units: SIMD2<Int>, at time: Double) -> [Output] {
        guard units != .zero else { return [] }
        lastScroll = time
        let isVertical = units.x != 0
        let distance = units.x + units.y
        partOfNotch += distance
        var events = [Event(.relative, isVertical ? Code.relWheelHiRes : Code.relHWheelHiRes, Int32(distance))]
        let notches = partOfNotch / Self.notch
        if notches != 0 {
            partOfNotch %= Self.notch
            events.append(Event(.relative, isVertical ? Code.relWheel : Code.relHWheel, Int32(notches)))
        }
        return [.mouse(events)]
    }
}
