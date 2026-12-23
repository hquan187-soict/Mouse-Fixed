import Foundation
import MouseCore
import Testing

@testable import MouseLinux

private let gnome = Desktop(name: "GNOME", session: "wayland")
private let mint = Desktop(name: "X-Cinnamon", session: "x11")

/// A translator with a clock, and everything it has sent.
private struct Bench {
    var translator: Translator
    var time = 100.0
    var output: [Output] = []

    init(_ desktop: Desktop = gnome, _ change: (inout Settings) -> Void = { _ in }) {
        var settings = Settings()
        change(&settings)
        translator = Translator(settings: settings, desktop: desktop)
    }

    mutating func send(_ events: Event..., from mouse: Int = 1) {
        output += translator.handle(events, from: mouse, at: time)
    }

    /// Runs like the service does: sleeps until the deadline, again and again.
    mutating func wait(_ seconds: Double) {
        let end = time + seconds
        while let deadline = translator.deadline, deadline <= end {
            time = max(deadline, time)
            output += translator.advance(to: time)
        }
        time = end
    }

    mutating func button(_ code: UInt16, _ isDown: Bool) { send(Event(.key, code, isDown ? 1 : 0)) }

    mutating func drag(_ x: Int32, _ y: Int32, steps: Int) {
        for _ in 0..<steps {
            send(Event(.relative, Code.relX, x), Event(.relative, Code.relY, y))
            wait(0.002)
        }
    }

    var mouse: [Event] { output.flatMap { (output) -> [Event] in if case .mouse(let events) = output { events } else { [] } } }
    var pad: [Event] { output.flatMap { (output) -> [Event] in if case .pad(let events) = output { events } else { [] } } }
    var keyboard: [Event] { output.flatMap { (output) -> [Event] in if case .keyboard(let events) = output { events } else { [] } } }

    func sum(_ code: UInt16) -> Int32 { mouse.filter { $0.kind == .relative && $0.code == code }.reduce(0) { $0 + $1.value } }

    /// Where the fingers went, in millimeters.
    var swipe: SIMD2<Double> {
        let x = pad.filter { $0.code == Code.absX && $0.kind == .absolute }.map(\.value)
        let y = pad.filter { $0.code == Code.absY && $0.kind == .absolute }.map(\.value)
        guard let x0 = x.first, let y0 = y.first else { return .zero }
        return SIMD2(Double(x.last! - x0), Double(y.last! - y0)) / Touchpad.resolution
    }

    var liftedFingers: Int { pad.filter { $0 == Event(.absolute, Code.absTouchID, -1) }.count }
}

private let left = Code.btnLeft
private let middle: UInt16 = 0x112
private let side: UInt16 = 0x113

// MARK: Plain use

@Test func plainUseIsNotChanged() {
    var bench = Bench()
    bench.send(Event(.relative, Code.relX, 5), Event(.relative, Code.relY, -3))
    bench.button(left, true)
    bench.button(left, false)
    bench.button(side, true)
    bench.button(side, false)
    #expect(
        bench.mouse == [
            Event(.relative, Code.relX, 5), Event(.relative, Code.relY, -3), Event(.key, left, 1), Event(.key, left, 0),
            Event(.key, side, 1), Event(.key, side, 0),
        ])
    #expect(bench.translator.deadline == nil, "An idle mouse must not keep the computer awake.")
}

@Test func aMouseThatDisappearsLeavesNothingDown() {
    var bench = Bench()
    bench.button(left, true)
    bench.output += bench.translator.remove(1, at: bench.time)
    #expect(bench.mouse == [Event(.key, left, 1), Event(.key, left, 0)])

    bench.button(middle, true)
    bench.drag(5, 0, steps: 50)
    bench.output += bench.translator.remove(1, at: bench.time)
    bench.wait(1)
    #expect(bench.liftedFingers == 3)
    #expect(!bench.mouse.contains { $0.code == middle && $0.kind == .key })
    #expect(bench.translator.deadline == nil)
}

@Test func lostEventsAreCorrected() {
    var bench = Bench()
    bench.button(left, true)
    bench.output += bench.translator.resync([1], of: 1, at: bench.time)
    #expect(bench.mouse == [Event(.key, left, 1), Event(.key, left, 0), Event(.key, 0x111, 1)])
}

@Test func twoMiceDoNotShareButtons() {
    var bench = Bench()
    bench.button(left, true)
    bench.output += bench.translator.remove(2, at: bench.time)
    #expect(bench.mouse == [Event(.key, left, 1)])
}

// MARK: Scrolling

@Test(arguments: [Int32(-1), 1])
func oneNotchKeepsItsDistance(notch: Int32) {
    var bench = Bench()
    for _ in 0..<3 {
        bench.output = []
        bench.send(Event(.relative, Code.relWheel, notch), Event(.relative, Code.relWheelHiRes, 120 * notch))
        // libinput shows nothing before 60 units, so they come at once.
        #expect(bench.mouse == [Event(.relative, Code.relWheelHiRes, 60 * notch)])
        bench.wait(1)
        #expect(bench.sum(Code.relWheelHiRes) == 120 * notch)
        #expect(bench.sum(Code.relWheel) == notch)
        #expect(bench.mouse.count > 20)
    }
}

@Test func quickNotchesGlideWithoutAnotherJump() {
    var bench = Bench()
    for _ in 0..<5 {
        bench.send(Event(.relative, Code.relWheel, -1))
        bench.wait(0.1)
    }
    bench.wait(1)
    let steps = bench.mouse.filter { $0.code == Code.relWheelHiRes }.map(\.value)
    #expect(steps.first == -60)
    #expect(steps.dropFirst().allSatisfy { $0 > -30 })
    #expect(bench.sum(Code.relWheelHiRes) <= -600)
    #expect(bench.sum(Code.relWheel) == bench.sum(Code.relWheelHiRes) / 120)
}

@Test func scrollSettingsCount() {
    var bench = Bench {
        $0.scroll.reverseVertical = true
        $0.scroll.speed = 2
    }
    bench.send(Event(.relative, Code.relWheel, -1))
    bench.wait(1)
    #expect(bench.sum(Code.relWheelHiRes) == 240)
    bench.send(Event(.relative, Code.relHWheel, 1))
    bench.wait(1)
    #expect(bench.sum(Code.relHWheelHiRes) == 240)
}

@Test func slowSpeedNeverScrollsBackwards() {
    var bench = Bench { $0.scroll.speed = 0.25 }
    bench.send(Event(.relative, Code.relWheel, 1))
    bench.wait(1)
    #expect(bench.sum(Code.relWheelHiRes) == 30)
    #expect(bench.mouse.allSatisfy { $0.value > 0 })
}

@Test func withoutSmoothnessTheWheelIsLeftAlone() {
    var bench = Bench {
        $0.scroll.smoothness = .off
        $0.scroll.reverseVertical = true
    }
    bench.send(Event(.relative, Code.relWheel, -1), Event(.relative, Code.relWheelHiRes, -120))
    #expect(bench.mouse == [Event(.relative, Code.relWheel, 1), Event(.relative, Code.relWheelHiRes, 120)])
    #expect(bench.translator.deadline == nil)
}

@Test func aClickStopsTheGlide() {
    var bench = Bench()
    bench.send(Event(.relative, Code.relWheel, -1))
    bench.wait(0.02)
    bench.button(left, true)
    bench.output = []
    bench.wait(1)
    #expect(bench.output.isEmpty)
}

// MARK: Buttons and gestures

@Test func aShortPressIsStillAMiddleClick() {
    var bench = Bench()
    bench.button(middle, true)
    bench.wait(0.1)
    #expect(bench.output.isEmpty)
    bench.button(middle, false)
    #expect(bench.mouse == [Event(.key, middle, 1)])
    bench.wait(0.1)
    #expect(bench.mouse == [Event(.key, middle, 1), Event(.key, middle, 0)])
    #expect(bench.pad.isEmpty)
}

@Test(arguments: [
    (SIMD2<Int32>(5, 0), SIMD2(1.0, 0.0)), (SIMD2(-5, 0), SIMD2(-1, 0)), (SIMD2(0, -5), SIMD2(0, -1)),
    (SIMD2(0, 5), SIMD2(0, 1)),
])
func theScreenFollowsADrag(step: SIMD2<Int32>, direction: SIMD2<Double>) {
    var bench = Bench()
    bench.button(middle, true)
    bench.drag(step.x, step.y, steps: 100)
    bench.wait(0.05)
    // 500 steps are a third of a workspace, after 3.4 mm to be recognized. The first 15 only start it.
    let following = (bench.swipe * direction).sum()
    #expect(abs(following - (3.4 + 485.0 / 1500 * 34.2)) < 0.2)
    #expect((bench.swipe * SIMD2(direction.y, direction.x)).sum() == 0)

    bench.button(middle, false)
    bench.wait(1)
    // It was let go on the way, so the fingers carry on fast enough for GNOME to finish.
    #expect((bench.swipe * direction).sum() > following + 8)
    #expect(bench.liftedFingers == 3)
    #expect(!bench.mouse.contains { $0.kind == .key })
    #expect(bench.translator.deadline == nil)
}

@Test func fingersNeverJump() {
    var bench = Bench()
    bench.button(middle, true)
    bench.drag(40, 0, steps: 60)
    bench.button(middle, false)
    bench.wait(1)
    let x = bench.pad.filter { $0.code == Code.absX && $0.kind == .absolute }.map { Double($0.value) / Touchpad.resolution }
    let steps = zip(x.dropFirst(), x).map { $0 - $1 }
    #expect(steps.prefix(2) == [2.1, 1.3] || abs(steps[0] - 2.1) < 0.01)
    #expect(steps.dropFirst(2).allSatisfy { $0 <= 1.01 })
}

/// libinput takes the time between two reports into account, so two at once would look like a jump.
@Test func fingersAreNotReportedTwiceAtOnce() {
    var bench = Bench()
    bench.button(middle, true)
    bench.drag(5, 0, steps: 60)
    _ = bench.translator.advance(to: bench.time + 0.002)
    #expect(bench.translator.advance(to: bench.time + 0.0021).isEmpty)
    #expect(!bench.translator.advance(to: bench.time + 0.004).isEmpty)
}

@Test func pulledBackOrBarelyMovedIsLetGoAtOnce() {
    var bench = Bench()
    bench.button(middle, true)
    bench.drag(5, 0, steps: 60)
    bench.drag(-5, 0, steps: 40)
    bench.button(middle, false)
    #expect(bench.liftedFingers == 3)

    bench = Bench()
    bench.button(middle, true)
    bench.drag(5, 0, steps: 10)
    bench.button(middle, false)
    #expect(bench.liftedFingers == 3)
}

@Test func otherDesktopsSwitchWithTheirKeys() {
    var bench = Bench(mint)
    bench.button(middle, true)
    bench.drag(-5, 0, steps: 40)
    bench.button(middle, false)
    bench.wait(1)
    #expect(bench.pad.isEmpty)
    #expect(bench.keyboard.map(\.code) == [29, 56, 106, 106, 56, 29])
    #expect(bench.keyboard.map(\.value) == [1, 1, 1, 0, 0, 0])
}

@Test func buttonsRunTheirActions() {
    let copy = KeyCombo(keyCode: 46, flags: 2, label: "Ctrl+C")
    var bench = Bench {
        $0.buttons.assignments = [
            .init(trigger: Trigger(button: 3, press: .click), action: .shortcut(copy)),
            .init(trigger: Trigger(button: 4, press: .click), action: .back),
            .init(trigger: Trigger(button: 4, press: .hold), action: .openApp(path: "firefox.desktop")),
        ]
    }
    bench.button(side, true)
    bench.button(side, false)
    #expect(bench.keyboard.map(\.code) == [29, 46, 46, 29])
    #expect(bench.mouse.isEmpty)
    bench.button(0x114, true)
    bench.button(0x114, false)
    bench.wait(0.1)
    #expect(bench.mouse == [Event(.key, side, 1), Event(.key, side, 0)])
    bench.button(0x114, true)
    bench.wait(0.5)
    bench.button(0x114, false)
    #expect(bench.output.last == .openApp("firefox.desktop"))
}

@Test func aCapturedButtonIsOnlyReported() {
    var bench = Bench()
    bench.translator.isCapturing = true
    bench.button(left, true)
    bench.button(left, false)
    bench.button(side, true)
    bench.button(side, false)
    #expect(bench.output.suffix(1) == [.captured(button: 3)])
    bench.button(side, true)
    #expect(bench.mouse.last == Event(.key, side, 1))
}

// MARK: Settings

@Test func onlyASessionInUseCounts() {
    func type(_ type: String, active: Int = 1, class: String = "user") -> String? {
        let session = Desktop.session(
            in: "# This is private data. Do not parse.\nUID=1000\nACTIVE=\(active)\nTYPE=\(type)\nCLASS=\(`class`)\n")
        #expect(session == nil || session?.user == "1000")
        return session?.type
    }
    #expect(type("wayland") == "wayland")
    #expect(type("x11") == "x11")
    #expect(type("wayland", active: 0) == nil)
    #expect(type("wayland", class: "greeter") == nil)
    #expect(type("unspecified", class: "manager") == nil)
}

/// Like the prototype, which felt right on a real desktop.
@Test func oneDragCanPassSeveralWorkspaces() {
    var bench = Bench()
    bench.button(middle, true)
    bench.drag(-5, 0, steps: 700)
    bench.wait(0.05)
    #expect(abs(bench.swipe.x + 3.4 + 3485.0 / 1500 * 34.2) < 0.3)
    // The screen turns around with the hand, wherever it is.
    let far = bench.swipe.x
    bench.drag(5, 0, steps: 100)
    bench.wait(0.05)
    #expect(abs(bench.swipe.x - far - 500.0 / 1500 * 34.2) < 0.3)
    // The pad ends somewhere.
    bench.drag(-40, 0, steps: 500)
    #expect(bench.pad.filter { $0.code == Code.absTouchX }.allSatisfy { $0.value > 0 && $0.value < Translator.padSize.width })
}

/// What libinput 1.28 and GNOME make of the mouse, in pixels. Kept apart from the code that undoes it.
private func travel(_ frames: [(time: Double, x: Double, y: Double)], speed: Double, isFlat: Bool) -> SIMD2<Double> {
    func profile(_ v: Double) -> Double {
        let threshold = max(0.2, 0.4 - 0.25 * speed)
        let factor = v < 0.07 ? 10 * v + 0.3 : v < threshold ? 1 : (1.1 + 0.75 * speed) * (v - threshold) + 1
        return min(2 + 1.5 * speed, factor)
    }
    var result = SIMD2<Double>.zero
    var last = (time: frames[0].time - 0.002, velocity: 0.0)
    for frame in frames {
        let velocity = (frame.x * frame.x + frame.y * frame.y).squareRoot() / ((frame.time - last.time) * 1000)
        let mean = (profile(last.velocity) + 4 * profile((last.velocity + velocity) / 2) + profile(velocity)) / 6
        result += SIMD2(frame.x, frame.y) * (isFlat ? max(0.005, 1 + speed) : mean)
        last = (frame.time, velocity)
    }
    return result
}

@Test(arguments: [Int32(1), 3, 8, 25], [(0.0, false), (0.8, false), (-0.7, false), (0, true), (0.5, true)])
func thePointerKeepsStepWithTheScreen(step: Int32, setting: (speed: Double, isFlat: Bool)) {
    for direction in [SIMD2<Int32>(1, 0), SIMD2(0, -1)] {
        var bench = Bench(
            Desktop(
                name: "GNOME", session: "wayland",
                pointer: PointerSpeed(width: 2560, height: 1440, speed: setting.speed, isFlat: setting.isFlat)))
        var frames: [(time: Double, x: Double, y: Double)] = []
        bench.button(middle, true)
        while !bench.translator.isFollowing { bench.drag(step * direction.x, step * direction.y, steps: 1) }
        bench.wait(0.1)
        // From here on every report is noted with its time.
        let began = bench.swipe
        bench.output = []
        func note(_ output: [Output], at time: Double) {
            for case .mouse(let events) in output {
                let sum = { (code: UInt16) in Double(events.filter { $0.code == code }.reduce(0) { $0 + $1.value }) }
                frames.append((time, sum(Code.relX), sum(Code.relY)))
            }
            bench.output += output
        }
        for tick in 0..<800 {
            bench.time += 0.001
            note(bench.translator.advance(to: bench.time), at: bench.time)
            if tick % 2 == 0, tick < 600 {
                let event = direction.x != 0
                    ? Event(.relative, Code.relX, step * direction.x) : Event(.relative, Code.relY, step * direction.y)
                note(bench.translator.handle([event], from: 1, at: bench.time), at: bench.time)
            }
        }
        let steps = Double(300 * step)
        let expected = SIMD2(Double(direction.x), Double(direction.y)) * steps
            * (direction.x != 0 ? 2660 / 1500.0 : 1440 / 1125.0)
        let distance = travel(frames, speed: setting.speed, isFlat: setting.isFlat) - expected
        #expect(abs(distance.x) + abs(distance.y) < 3 + steps * 0.02, "\(distance) of \(expected)")
        #expect(began != .zero)
    }
}

/// The settings window is written in another language and has to agree on this.
@Test func settingsKeepTheirFormat() throws {
    var settings = Settings()
    settings.buttons.assignments = [
        .init(trigger: Trigger(button: 2, press: .dragUp), action: .missionControl),
        .init(
            trigger: Trigger(button: 3, press: .click),
            action: .shortcut(KeyCombo(keyCode: 46, flags: 2, label: "Ctrl+C"))),
        .init(trigger: Trigger(button: 4, press: .click), action: .openApp(path: "firefox.desktop")),
    ]
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
    let json = String(decoding: try encoder.encode(settings), as: UTF8.self)
    #expect(
        json == """
            {"buttons":{"assignments":[{"action":{"missionControl":{}},"trigger":{"button":2,"press":"dragUp"}},\
            {"action":{"shortcut":{"_0":{"flags":2,"keyCode":46,"label":"Ctrl+C"}}},"trigger":{"button":3,"press":"click"}},\
            {"action":{"openApp":{"path":"firefox.desktop"}},"trigger":{"button":4,"press":"click"}}],\
            "followsMouse":true,"ignoredApps":[]},"isEnabled":true,\
            "scroll":{"reverseHorizontal":false,"reverseVertical":false,"sidewaysKey":"shift","smoothness":"medium",\
            "speed":1,"zoomKey":"command"}}
            """)
    #expect(try JSONDecoder().decode(Settings.self, from: Data(json.utf8)) == settings)
}
