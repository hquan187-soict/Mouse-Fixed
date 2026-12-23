public struct ScrollSettings: Codable, Equatable, Sendable {
    public enum Smoothness: String, Codable, CaseIterable, Sendable {
        case off, medium, high
    }

    public typealias ModifierKey = ButtonSettings.ModifierKey

    /// What turning the wheel does while certain keys are down.
    public enum Effect: Sendable {
        case scroll, scrollSideways, zoom
        /// The event goes to the app as it is.
        case nothing
    }

    public var smoothness = Smoothness.medium
    /// Multiplies the distance of every notch. Has no effect when smoothness is off.
    public var speed = 1.0
    public var reverseVertical = false
    public var reverseHorizontal = false
    /// Turning the wheel with this key held zooms, like a pinch on a trackpad.
    public var zoomKey: ModifierKey? = .command
    public var sidewaysKey: ModifierKey? = .shift

    private enum CodingKeys: CodingKey {
        case smoothness, speed, reverseVertical, reverseHorizontal, zoomKey, sidewaysKey
    }

    public init() {}

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        smoothness = try container.decode(Smoothness.self, forKey: .smoothness)
        speed = try container.decode(Double.self, forKey: .speed)
        reverseVertical = try container.decode(Bool.self, forKey: .reverseVertical)
        reverseHorizontal = try container.decode(Bool.self, forKey: .reverseHorizontal)
        // Settings saved before the keys existed don't have them. No key is saved as null.
        if container.contains(.zoomKey) {
            zoomKey = try container.decode(ModifierKey?.self, forKey: .zoomKey)
        }
        if container.contains(.sidewaysKey) {
            sidewaysKey = try container.decode(ModifierKey?.self, forKey: .sidewaysKey)
        }
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(smoothness, forKey: .smoothness)
        try container.encode(speed, forKey: .speed)
        try container.encode(reverseVertical, forKey: .reverseVertical)
        try container.encode(reverseHorizontal, forKey: .reverseHorizontal)
        try container.encode(zoomKey, forKey: .zoomKey)
        try container.encode(sidewaysKey, forKey: .sidewaysKey)
    }

    public func effect(of keys: Set<ModifierKey>) -> Effect {
        if let zoomKey, keys == [zoomKey] { return .zoom }
        var others = keys
        let isSideways = sidewaysKey.map { others.remove($0) != nil } ?? false
        // With these, apps and macOS have their own uses for the wheel, which work in notches.
        guard others.isDisjoint(with: [.control, .command]) else { return .nothing }
        return isSideways ? .scrollSideways : .scroll
    }
}
