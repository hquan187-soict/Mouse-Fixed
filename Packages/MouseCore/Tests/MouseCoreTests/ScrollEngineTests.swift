import Testing

@testable import MouseCore

private let down = SIMD2(-1, 0)
private let up = SIMD2(1, 0)

/// Runs the engine until it stops and returns every frame.
private func glide(
    _ engine: inout ScrollEngine, fps: Double, smoothness: ScrollSettings.Smoothness = .medium
) -> [SIMD2<Int>] {
    var frames: [SIMD2<Int>] = []
    while engine.isMoving, frames.count < 10_000 {
        frames.append(engine.step(by: 1 / fps, smoothness: smoothness))
    }
    return frames
}

private func total(_ frames: [SIMD2<Int>]) -> SIMD2<Int> {
    frames.reduce(.zero, &+)
}

@Test(arguments: [24.0, 60, 120, 144], [ScrollSettings.Smoothness.medium, .high])
func distanceDoesNotDependOnFrameRate(fps: Double, smoothness: ScrollSettings.Smoothness) {
    var engine = ScrollEngine()
    for notch in 0..<5 {
        engine.addNotch(direction: down, at: Double(notch) * 0.2, speed: 1)
    }
    #expect(total(glide(&engine, fps: fps, smoothness: smoothness)) == SIMD2(-250, 0))
}

@Test func positionMatchesAtTheSameMomentAtAnyFrameRate() {
    var slow = ScrollEngine()
    var fast = ScrollEngine()
    slow.addNotch(direction: up, at: 0, speed: 3)
    fast.addNotch(direction: up, at: 0, speed: 3)
    var slowTotal = 0
    var fastTotal = 0
    for _ in 0..<6 {
        slowTotal += slow.step(by: 1 / 60, smoothness: .medium).x
        fastTotal += fast.step(by: 1 / 120, smoothness: .medium).x
        fastTotal += fast.step(by: 1 / 120, smoothness: .medium).x
        #expect(abs(slowTotal - fastTotal) <= 1)
    }
}

@Test func oneSlowNotchMoves() {
    var engine = ScrollEngine()
    engine.addNotch(direction: up, at: 0, speed: 1)
    let frames = glide(&engine, fps: 60)
    #expect(total(frames) == SIMD2(50, 0))
    #expect(frames.allSatisfy { $0.x >= 0 })
}

@Test func fractionsOfAPixelAddUp() {
    var engine = ScrollEngine()
    var moved = 0
    for notch in 0..<10 {
        engine.addNotch(direction: up, at: Double(notch), speed: 0.41)  // 20.5 pixels
        moved += total(glide(&engine, fps: 120)).x
    }
    #expect(moved == 205)
}

@Test func reversingDropsTheOldGlide() {
    var engine = ScrollEngine()
    for notch in 0..<10 {
        engine.addNotch(direction: down, at: Double(notch) * 0.02, speed: 1)
    }
    _ = engine.step(by: 1 / 60, smoothness: .high)
    engine.addNotch(direction: up, at: 0.25, speed: 1)
    let frames = glide(&engine, fps: 60, smoothness: .high)
    #expect(frames.allSatisfy { $0.x >= 0 })
    #expect(total(frames) == SIMD2(50, 0))
}

@Test func changingAxisDropsTheOldGlide() {
    var engine = ScrollEngine()
    engine.addNotch(direction: down, at: 0, speed: 1)
    engine.addNotch(direction: SIMD2(0, 1), at: 0.1, speed: 1)
    #expect(total(glide(&engine, fps: 60)) == SIMD2(0, 50))
}

@Test func fastScrollingGoesFurtherPerNotch() {
    func distance(gap: Double) -> Int {
        var engine = ScrollEngine()
        for notch in 0..<10 {
            engine.addNotch(direction: up, at: Double(notch) * gap, speed: 1)
        }
        return total(glide(&engine, fps: 60)).x
    }
    #expect(distance(gap: 0.2) == 500)
    #expect(distance(gap: 0.06) > 750)
    #expect(distance(gap: 0.02) > distance(gap: 0.06))
    #expect(distance(gap: 0) <= 2000)
}

@Test func stopEndsTheGlide() {
    var engine = ScrollEngine()
    engine.addNotch(direction: up, at: 0, speed: 1)
    engine.stop()
    #expect(!engine.isMoving)
    #expect(engine.step(by: 1, smoothness: .medium) == .zero)
}
