import Testing

@testable import MouseCore

private func bytes(_ hex: String) -> [UInt8] {
    stride(from: 0, to: hex.count, by: 2).map {
        let start = hex.index(hex.startIndex, offsetBy: $0)
        return UInt8(hex[start...hex.index(after: start)], radix: 16)!
    }
}

/// AULA SC580 SE over Bluetooth, as read from the real mouse.
private let bluetooth = bytes(
    """
    05010906a1018501050719e029e71500250175019508810295017508810195057501050819012905910295017503910195067508150025f1\
    0507190029f18100c0050c0901a1018502751095011501268c0219012a8c028100c005010902a10185030901a10005091901290315002501\
    75019505810275039501810105010930093116018026ff7f75109502810609381581257f750895018106c0c00601ff0901a1018505090515\
    0026ff0075089504b102c0
    """)
/// The same mouse with its USB receiver.
private let receiver = bytes(
    """
    05010902a1010901a100050919012905150025017501950581029503810105010930093116008026ff7f75109502810609381580257f7508\
    95018106050c0a3802950175088106c0c0
    """)

@Test func findsTheSideButtonsThatBluetoothHides() throws {
    let found = try #require(UndeclaredButtons(descriptor: bluetooth))
    #expect(found.buttons == 3..<5)
    #expect(found.reportID == 3)
    #expect(found.pressed(in: bytes("03080000000000")) == [3])
    #expect(found.pressed(in: bytes("03100000000000")) == [4])
    #expect(found.pressed(in: bytes("03180000000000")) == [3, 4])
    // Left, right and middle reach apps already.
    #expect(found.pressed(in: bytes("0307fffff8ff00")) == [])
    // Keyboard and empty reports.
    #expect(found.pressed(in: bytes("0108000000000000")) == nil)
    #expect(found.pressed(in: []) == nil)
}

@Test func leavesFullyDeclaredMiceAlone() {
    #expect(UndeclaredButtons(descriptor: receiver) == nil)
}

@Test func survivesBrokenDescriptors() {
    for length in 0..<bluetooth.count {
        _ = UndeclaredButtons(descriptor: Array(bluetooth.prefix(length)))
    }
}
