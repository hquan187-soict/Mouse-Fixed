/// Buttons that a mouse sends but forgets to declare, so macOS ignores them.
///
/// The report descriptor is a mouse's own description of its data. Some mice reserve five button bits over Bluetooth
/// and name only the first three.
public struct UndeclaredButtons: Equatable, Sendable {
    /// Numbered from 0, like everywhere in macOS.
    public let buttons: Range<Int>
    /// 0 when the mouse does not number its reports.
    public let reportID: Int
    /// Where the bit of button 0 is, counted from the start of the report with its number.
    private let firstBit: Int

    /// Returns nil when every button is declared.
    public init?(descriptor: [UInt8]) {
        var page = 0, size = 0, count = 0, reportID = 0
        var first = 0, last = 0
        var usedBits: [Int: Int] = [:]
        var index = 0
        while index < descriptor.count {
            let prefix = Int(descriptor[index])
            let length = [0, 1, 2, 4][prefix & 3]
            guard index + length < descriptor.count else { return nil }
            let value = (0..<length).reduce(0) { $0 | Int(descriptor[index + 1 + $1]) << (8 * $1) }
            index += 1 + length

            switch prefix & 0xFC {
            case 0x04: page = value
            case 0x74: size = value
            case 0x94: count = value
            case 0x84: reportID = value
            case 0x18: first = value
            case 0x28: last = value
            case 0x80:  // Input
                let start = usedBits[reportID, default: reportID == 0 ? 0 : 8]
                let isVariableData = value & 3 == 2
                if page == 9, isVariableData, size == 1, first == 1, last >= 1, last < count {
                    buttons = last..<count
                    self.reportID = reportID
                    firstBit = start
                    return
                }
                usedBits[reportID] = start + size * count
                (first, last) = (0, 0)
            case 0x90, 0xB0, 0xA0, 0xC0:  // Output, feature, start and end of a collection
                (first, last) = (0, 0)
            default: break
            }
        }
        return nil
    }

    /// The undeclared buttons that are down, or nil when the report is not about buttons.
    public func pressed(in report: [UInt8]) -> Set<Int>? {
        guard (firstBit + buttons.upperBound - 1) / 8 < report.count, reportID == 0 || Int(report[0]) == reportID
        else { return nil }
        return Set(buttons.filter { report[(firstBit + $0) / 8] >> ((firstBit + $0) % 8) & 1 == 1 })
    }
}
