import Foundation
import Testing

@testable import MouseCore

@Test(arguments: [
    ([], .scroll), ([.command], .zoom), ([.shift], .scrollSideways), ([.option], .scroll),
    ([.option, .shift], .scrollSideways), ([.control], .nothing), ([.command, .shift], .nothing),
    ([.command, .option], .nothing),
] as [(Set<ScrollSettings.ModifierKey>, ScrollSettings.Effect)])
func keysDecideWhatTheWheelDoes(keys: Set<ScrollSettings.ModifierKey>, effect: ScrollSettings.Effect) {
    #expect(ScrollSettings().effect(of: keys) == effect)
}

@Test func keysCanBeChangedAndTurnedOff() {
    var settings = ScrollSettings()
    settings.zoomKey = .option
    settings.sidewaysKey = .command
    #expect(settings.effect(of: [.option]) == .zoom)
    #expect(settings.effect(of: [.command]) == .scrollSideways)
    #expect(settings.effect(of: [.shift]) == .scroll)
    settings.zoomKey = nil
    settings.sidewaysKey = nil
    #expect(settings.effect(of: [.option]) == .scroll)
    #expect(settings.effect(of: [.command]) == .nothing)
}

@Test func settingsWithoutKeysGetTheDefaults() throws {
    let old = #"{"speed":2,"reverseVertical":true,"reverseHorizontal":false,"smoothness":"high"}"#
    var expected = ScrollSettings()
    expected.speed = 2
    expected.reverseVertical = true
    expected.smoothness = .high
    #expect(try JSONDecoder().decode(ScrollSettings.self, from: Data(old.utf8)) == expected)
}

@Test func turnedOffKeysStayOff() throws {
    var settings = ScrollSettings()
    settings.zoomKey = nil
    settings.sidewaysKey = nil
    let data = try JSONEncoder().encode(settings)
    #expect(try JSONDecoder().decode(ScrollSettings.self, from: data) == settings)
}
