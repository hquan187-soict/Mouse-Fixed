// Pretends to be a mouse and checks what other apps get while Mouse Fixed runs with its default settings.
import CoreGraphics
import Foundation

struct Seen {
    var type: CGEventType
    var isContinuous: Bool
    var pixels: Int64
    var button: Int64
    var key: Int64
}

nonisolated(unsafe) var seen: [Seen] = []
let types: [CGEventType] = [.scrollWheel, .otherMouseDown, .otherMouseUp, .keyDown]
let port = CGEvent.tapCreate(
    // At the end, so it sees what Mouse Fixed lets through.
    tap: .cgSessionEventTap, place: .tailAppendEventTap, options: .listenOnly,
    eventsOfInterest: types.reduce(0) { $0 | 1 << $1.rawValue },
    callback: { _, type, event, _ in
        seen.append(
            Seen(
                type: type,
                isContinuous: event.getIntegerValueField(.scrollWheelEventIsContinuous) != 0,
                pixels: event.getIntegerValueField(.scrollWheelEventPointDeltaAxis1),
                button: event.getIntegerValueField(.mouseEventButtonNumber),
                key: event.getIntegerValueField(.keyboardEventKeycode)))
        return Unmanaged.passUnretained(event)
    }, userInfo: nil)
guard let port else { fatalError("This program may not listen to events.") }
CFRunLoopAddSource(CFRunLoopGetMain(), CFMachPortCreateRunLoopSource(nil, port, 0), .commonModes)

func wait(_ seconds: Double) {
    RunLoop.main.run(until: Date(timeIntervalSinceNow: seconds))
}

func post(_ type: CGEventType, y: Double = 500, dy: Double = 0) {
    let event = CGEvent(
        mouseEventSource: nil, mouseType: type, mouseCursorPosition: CGPoint(x: 300, y: y), mouseButton: .center)!
    event.setDoubleValueField(.mouseEventDeltaY, value: dy)
    event.post(tap: .cghidEventTap)
    wait(0.02)
}

/// Moves up by 10 points at a time and returns where the pointer was after each step and at the end.
func dragUp() -> [Double] {
    post(.otherMouseDown)
    var path = stride(from: 490.0, through: 400, by: -10).map { y in
        post(.otherMouseDragged, y: y, dy: -10)
        return Double(CGEvent(source: nil)!.location.y)
    }
    wait(0.5)
    path.append(Double(CGEvent(source: nil)!.location.y))
    post(.otherMouseUp, y: 400)
    wait(1)
    return path
}

var failures = 0
func check(_ name: String, _ isRight: Bool) {
    print(isRight ? "ok  " : "FAIL", name)
    if !isRight {
        failures += 1
        print("     saw:", seen)
    }
    seen = []
}

CGEvent(scrollWheelEvent2Source: nil, units: .line, wheelCount: 1, wheel1: -1, wheel2: 0, wheel3: 0)!
    .post(tap: .cghidEventTap)
wait(2)
let scrolls = seen.filter { $0.type == .scrollWheel }
check(
    "one notch becomes a glide of 50 pixels (\(scrolls.count) steps)",
    scrolls.count > 5 && scrolls.allSatisfy(\.isContinuous) && scrolls.reduce(0) { $0 + $1.pixels } == -50)

post(.otherMouseDown)
post(.otherMouseUp)
wait(1)
check("a short press of the middle button is still a click", seen.map(\.type) == [.otherMouseDown, .otherMouseUp])

let path = dragUp()
check("a drag hides the middle button", !seen.contains { $0.type != .keyDown })
check("the pointer moves with the mouse during a drag \(path)", Set(path).count > 5 && path.last == 400)

if #unavailable(macOS 27) {
    // Newer versions follow the mouse instead of pressing keys.
    _ = dragUp()
    check("dragging up presses the keys of Mission Control", seen.map(\.key) == [126])
}

exit(failures == 0 ? 0 : 1)
