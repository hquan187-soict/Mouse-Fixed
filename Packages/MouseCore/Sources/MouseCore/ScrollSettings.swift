public struct ScrollSettings: Codable, Equatable, Sendable {
    public enum Smoothness: String, Codable, CaseIterable, Sendable {
        case off, medium, high
    }

    public var smoothness = Smoothness.medium
    /// Multiplies the distance of every notch. Has no effect when smoothness is off.
    public var speed = 1.0
    public var reverseVertical = false
    public var reverseHorizontal = false

    public init() {}
}
