import Foundation
import Testing

@testable import MouseCore

private func makeEngine(_ actions: [Trigger.Press: Action], button: Int = 3) -> ButtonEngine {
    var engine = ButtonEngine()
    engine.settings.assignments = actions.map { .init(trigger: Trigger(button: button, press: $0), action: $1) }
    return engine
}

@Test func buttonWithoutActionsIsNeverHidden() {
    var engine = makeEngine([.click: .back])
    #expect(engine.press(4, at: 0) == [])
    #expect(!engine.isHiding(4))
    let release = engine.release(4, at: 0.1)
    #expect(!release.isHidden)
    #expect(release.effects == [])
}

@Test func leftButtonIsNeverHidden() {
    var engine = makeEngine([.click: .nothing, .hold: .nothing], button: 0)
    #expect(engine.press(0, at: 0) == [])
    #expect(!engine.isHiding(0))
    #expect(!engine.release(0, at: 1).isHidden)
    #expect(engine.settings.freePresses(for: 0).isEmpty)
}

@Test func loneClickRunsOnPressAndHidesBothHalves() {
    var engine = makeEngine([.click: .back])
    #expect(engine.press(3, at: 0) == [.run(.back)])
    #expect(engine.isHiding(3))
    #expect(engine.deadline == nil)
    let release = engine.release(3, at: 5)
    #expect(release.isHidden)
    #expect(release.effects == [])
    #expect(!engine.isHiding(3))
}

@Test func holdRunsOnceWhenTheTimeIsUp() {
    var engine = makeEngine([.click: .back, .hold: .missionControl])
    #expect(engine.press(3, at: 0) == [])
    #expect(engine.deadline == 0.4)
    #expect(engine.advance(to: 0.39) == [])
    #expect(engine.advance(to: 0.4) == [.run(.missionControl)])
    #expect(engine.advance(to: 2) == [])
    let release = engine.release(3, at: 3)
    #expect(release.isHidden)
    #expect(release.effects == [])
}

@Test func shortPressWithHoldIsAClick() {
    var engine = makeEngine([.click: .back, .hold: .missionControl])
    _ = engine.press(3, at: 0)
    let release = engine.release(3, at: 0.1)
    #expect(release.isHidden)
    #expect(release.effects == [.run(.back)])
    #expect(engine.advance(to: 1) == [])
}

@Test func plainClickIsSentAgainWhenOnlyHoldHasAnAction() {
    var engine = makeEngine([.hold: .missionControl])
    _ = engine.press(3, at: 0)
    #expect(engine.release(3, at: 0.1).effects == [.click(button: 3)])
}

@Test func doubleClickReplacesTheClick() {
    var engine = makeEngine([.click: .back, .doubleClick: .forward])
    #expect(engine.press(3, at: 0) == [])
    #expect(engine.release(3, at: 0.1).effects == [])
    #expect(engine.press(3, at: 0.3) == [.run(.forward)])
    #expect(engine.isHiding(3))
    let release = engine.release(3, at: 0.4)
    #expect(release.isHidden)
    #expect(release.effects == [])
    #expect(engine.advance(to: 2) == [])
}

@Test func clickWaitsOnlyUntilTheDoubleClickTime() {
    var engine = makeEngine([.click: .back, .doubleClick: .forward])
    _ = engine.press(3, at: 0)
    _ = engine.release(3, at: 0.1)
    #expect(engine.deadline == 0.5)
    #expect(engine.advance(to: 0.5) == [.run(.back)])
    // A later press starts over.
    #expect(engine.press(3, at: 0.6) == [])
}

@Test func latePressSettlesTheFirstClickEvenIfTheTimerIsLate() {
    var engine = makeEngine([.click: .back, .doubleClick: .forward])
    _ = engine.press(3, at: 0)
    _ = engine.release(3, at: 0.1)
    #expect(engine.press(3, at: 0.7) == [.run(.back)])
    #expect(engine.release(3, at: 0.8).effects == [])
}

@Test func slowPressIsAClickWhenOnlyDoubleClickHasAnAction() {
    var engine = makeEngine([.doubleClick: .forward])
    _ = engine.press(3, at: 0)
    #expect(engine.release(3, at: 2).effects == [.click(button: 3)])
}

@Test func missedReleaseDoesNotBlockTheNextPress() {
    var hold = makeEngine([.click: .back, .hold: .missionControl])
    _ = hold.press(3, at: 0)
    #expect(hold.press(3, at: 10) == [.run(.missionControl)])
    #expect(hold.release(3, at: 10.1).effects == [.run(.back)])

    var click = makeEngine([.click: .back])
    _ = click.press(3, at: 0)
    click.settings = ButtonSettings()
    _ = click.press(3, at: 1)
    #expect(!click.release(3, at: 1.1).isHidden)
}

@Test func releaseStaysHiddenWhenTheActionIsRemovedInBetween() {
    var engine = makeEngine([.click: .back])
    _ = engine.press(3, at: 0)
    engine.settings = ButtonSettings()
    #expect(engine.release(3, at: 0.1).isHidden)
}

@Test func buttonsDoNotDisturbEachOther() {
    var engine = ButtonEngine()
    engine.settings.assignments = [
        .init(trigger: Trigger(button: 2, press: .hold), action: .showDesktop),
        .init(trigger: Trigger(button: 3, press: .click), action: .back),
    ]
    #expect(engine.press(2, at: 0) == [])
    #expect(engine.press(3, at: 0.1) == [.run(.back)])
    #expect(engine.release(3, at: 0.2).isHidden)
    #expect(engine.advance(to: 0.4) == [.run(.showDesktop)])
    #expect(engine.release(2, at: 0.5).isHidden)
}

@Test func ignoredPressIsHiddenWithoutAnAction() {
    var engine = ButtonEngine()
    engine.ignore(4)
    #expect(engine.isHiding(4))
    let release = engine.release(4, at: 1)
    #expect(release.isHidden)
    #expect(release.effects == [])
}

@Test func settingsKeepTheirFormat() throws {
    // What version 1 writes. If this fails, saved settings of existing users would be lost.
    let json = """
        {"assignments":[
        {"trigger":{"button":3,"press":"click"},"action":{"back":{}}},
        {"trigger":{"button":2,"press":"hold"},"action":{"shortcut":{"_0":{"keyCode":8,"flags":1048576,"label":"⌘C"}}}},
        {"trigger":{"button":2,"press":"doubleClick"},"action":{"openApp":{"path":"/Applications/Safari.app"}}}
        ]}
        """
    var expected = ButtonSettings()
    expected.assignments = [
        .init(trigger: Trigger(button: 3, press: .click), action: .back),
        .init(trigger: Trigger(button: 2, press: .hold), action: .shortcut(KeyCombo(keyCode: 8, flags: 1 << 20, label: "⌘C"))),
        .init(trigger: Trigger(button: 2, press: .doubleClick), action: .openApp(path: "/Applications/Safari.app")),
    ]
    #expect(try JSONDecoder().decode(ButtonSettings.self, from: Data(json.utf8)) == expected)
    #expect(try JSONDecoder().decode(ButtonSettings.self, from: JSONEncoder().encode(expected)) == expected)
}

private let drags: [Trigger.Press: Action] = [
    .dragUp: .missionControl, .dragDown: .appExpose, .dragLeft: .spaceRight, .dragRight: .spaceLeft,
]

@Test(arguments: [
    (SIMD2(0.0, -10.0), Action.missionControl), (SIMD2(0, 10), .appExpose),
    (SIMD2(-10, 0), .spaceRight), (SIMD2(10, 0), .spaceLeft),
    // Diagonal drags follow the longer axis.
    (SIMD2(6, -10), .missionControl), (SIMD2(-10, 7), .spaceRight),
])
func dragRunsOncePerPress(step: SIMD2<Double>, action: Action) {
    var engine = makeEngine(drags, button: 2)
    _ = engine.press(2, at: 0)
    let effects = (1...20).flatMap { engine.move(2, by: step, at: Double($0) * 0.01) }
    #expect(effects == [.run(action)])
    // Going back does not run a second action.
    #expect((1...20).flatMap { _ in engine.move(2, by: -2 * step, at: 1) } == [])
    let release = engine.release(2, at: 2)
    #expect(release.isHidden)
    #expect(release.effects == [])
}

@Test func shakyClickIsStillAClick() {
    var engine = makeEngine(drags, button: 2)
    _ = engine.press(2, at: 0)
    for step in 0..<50 {
        #expect(engine.move(2, by: SIMD2(step % 2 == 0 ? 15 : -15, 0.5), at: 0.01) == [])
    }
    #expect(engine.release(2, at: 0.2).effects == [.click(button: 2)])
}

@Test func dragInAFreeDirectionDoesNothing() {
    var engine = makeEngine([.dragUp: .missionControl], button: 2)
    _ = engine.press(2, at: 0)
    #expect(engine.move(2, by: SIMD2(100, 0), at: 0.1) == [])
    #expect(engine.release(2, at: 0.2).effects == [])
}

@Test func movingDoesNotDisturbAButtonWithoutDrags() {
    var engine = makeEngine([.click: .back, .hold: .missionControl])
    _ = engine.press(3, at: 0)
    #expect(engine.move(3, by: SIMD2(100, 0), at: 0.1) == [])
    #expect(engine.release(3, at: 0.2).effects == [.run(.back)])
}

@Test func dragStartsOverAfterAMissedRelease() {
    var engine = makeEngine(drags, button: 2)
    _ = engine.press(2, at: 0)
    _ = engine.move(2, by: SIMD2(30, 0), at: 0.1)
    _ = engine.press(2, at: 5)
    #expect(engine.move(2, by: SIMD2(30, 0), at: 5.1) == [])
}

private func followingEngine() -> ButtonEngine {
    var engine = makeEngine(drags, button: 2)
    engine.canFollow = true
    _ = engine.press(2, at: 0)
    return engine
}

private func swipe(_ action: Action, _ phase: ButtonEngine.Swipe.Phase, _ progress: Double) -> ButtonEngine.Effect {
    .swipe(.init(action: action, phase: phase, progress: progress))
}

@Test func screenFollowsTheMouseAndFinishesOnRelease() {
    var engine = followingEngine()
    #expect(engine.move(2, by: SIMD2(0, -10), at: 0.01) == [])
    #expect(engine.move(2, by: SIMD2(0, -10), at: 0.02) == [swipe(.missionControl, .began, 0.001)])
    #expect(engine.move(2, by: SIMD2(3, -175), at: 0.03) == [swipe(.missionControl, .changed, 0.5)])
    // Holding still changes nothing, however long it takes.
    #expect(engine.advance(to: 60) == [])
    let release = engine.release(2, at: 60)
    #expect(release.isHidden)
    #expect(release.effects == [swipe(.missionControl, .ended, 0.5)])
}

@Test func pullingBackCancels() {
    var engine = followingEngine()
    _ = engine.move(2, by: SIMD2(-20, 0), at: 0.01)
    #expect(engine.move(2, by: SIMD2(-300, 0), at: 0.02) == [swipe(.spaceRight, .changed, 0.6)])
    #expect(engine.move(2, by: SIMD2(50, 0), at: 0.5) == [swipe(.spaceRight, .changed, 0.5)])
    #expect(engine.release(2, at: 0.52).effects == [swipe(.spaceRight, .cancelled, 0.5)])
}

@Test func progressStaysInRange() {
    var engine = followingEngine()
    _ = engine.move(2, by: SIMD2(0, 20), at: 0.01)
    #expect(engine.move(2, by: SIMD2(0, 9000), at: 0.02) == [swipe(.appExpose, .changed, 1)])
    #expect(engine.move(2, by: SIMD2(0, -20000), at: 0.03) == [swipe(.appExpose, .changed, 0)])
}

@Test func resetPutsTheScreenBack() {
    var engine = followingEngine()
    _ = engine.move(2, by: SIMD2(20, 0), at: 0.01)
    _ = engine.move(2, by: SIMD2(250, 0), at: 0.02)
    #expect(engine.reset() == [swipe(.spaceLeft, .cancelled, 0.5)])
    #expect(engine.reset() == [])
}

@Test func switchesAtOnceWhenFollowingIsOff() {
    var engine = followingEngine()
    engine.settings.followsMouse = false
    #expect(engine.move(2, by: SIMD2(0, -39), at: 0.01) == [])
    #expect(engine.move(2, by: SIMD2(0, -2), at: 0.02) == [.run(.missionControl)])
}

@Test func otherActionsStillRunOnce() {
    var engine = makeEngine([.dragUp: .showDesktop], button: 2)
    engine.canFollow = true
    _ = engine.press(2, at: 0)
    #expect(engine.move(2, by: SIMD2(0, -50), at: 0.01) == [.run(.showDesktop)])
}

@Test func barelyMovingPutsTheScreenBack() {
    var engine = followingEngine()
    _ = engine.move(2, by: SIMD2(-20, 0), at: 0.01)
    _ = engine.move(2, by: SIMD2(-10, 0), at: 0.02)
    #expect(engine.release(2, at: 0.5).effects == [swipe(.spaceRight, .cancelled, 0.02)])
}

@Test func settingsSavedBeforeFollowingExistedStillLoad() throws {
    var settings = ButtonSettings.initial
    settings.followsMouse = false
    settings.dragKey = .option
    settings.ignoredApps = ["com.example.app"]
    let data = try JSONEncoder().encode(settings)
    #expect(try JSONDecoder().decode(ButtonSettings.self, from: data) == settings)

    var old = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
    old["followsMouse"] = nil
    old["dragKey"] = nil
    old["ignoredApps"] = nil
    let loaded = try JSONDecoder().decode(ButtonSettings.self, from: JSONSerialization.data(withJSONObject: old))
    #expect(loaded == .initial)
}

@Test func dragKeyDoesTheSameAsDraggingWithTheMiddleButton() {
    var settings = ButtonSettings.initial
    settings.assignments.append(.init(trigger: Trigger(button: 2, press: .click), action: .back))
    #expect(settings.actions(for: Trigger.dragKey) == [:])
    settings.dragKey = .option
    #expect(settings.actions(for: Trigger.dragKey) == drags)

    var engine = ButtonEngine()
    engine.settings = settings
    _ = engine.press(Trigger.dragKey, at: 0)
    #expect(engine.move(Trigger.dragKey, by: SIMD2(0, -50), at: 5) == [.run(.missionControl)])
}

@Test func cancelledPressDoesNothingUntilTheNextOne() {
    var engine = followingEngine()
    _ = engine.move(2, by: SIMD2(-20, 0), at: 0.01)
    _ = engine.move(2, by: SIMD2(-250, 0), at: 0.02)
    #expect(engine.isFollowing)
    #expect(engine.cancel(2) == [swipe(.spaceRight, .cancelled, 0.5)])
    #expect(!engine.isFollowing)
    #expect(engine.cancel(2) == [])
    #expect(engine.move(2, by: SIMD2(-250, 0), at: 0.03) == [])
    let release = engine.release(2, at: 0.04)
    #expect(release.isHidden)
    #expect(release.effects == [])
    // Without a press there is nothing to cancel, and nothing gets hidden.
    #expect(engine.cancel(2) == [])
    #expect(!engine.isHiding(2))
}

@Test func pausedLeavesNewPressesAlone() {
    var engine = followingEngine()
    engine.isPaused = true
    // The press from before still ends properly.
    #expect(engine.isHiding(2))
    #expect(engine.release(2, at: 0.1).isHidden)
    #expect(engine.press(2, at: 1) == [])
    #expect(!engine.isHiding(2))
    #expect(engine.move(2, by: SIMD2(0, -200), at: 1.1) == [])
    #expect(!engine.release(2, at: 1.2).isHidden)
}
