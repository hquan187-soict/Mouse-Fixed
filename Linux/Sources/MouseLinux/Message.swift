/// What programs in the user's session can ask the service, one JSON object per line.
public struct Request: Codable, Sendable {
    /// Answered with everything in `Reply` that a settings window needs.
    public var get: Bool?
    public var settings: Settings?
    /// Comes from the helper in the session. Until it goes away, it also gets the apps to open.
    public var desktop: Desktop?
    /// Asks for the next button that is pressed, instead of using it.
    public var capture: Bool?
}

public struct Reply: Codable, Sendable {
    public var settings: Settings?
    public var defaults: Settings?
    /// The names of the mice in use.
    public var mice: [String]?
    /// The button that was pressed after `capture`.
    public var button: Int?
    /// The desktop file of the app to open.
    public var open: String?
    public var error: String?

    public init() {}
}
