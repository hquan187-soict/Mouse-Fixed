import Testing

@testable import MouseCore

@Test(arguments: [
    (14, 0, "Accessibility"),
    (26, 9, "Accessibility"),
    (27, 0, "Device Control and Data Access"),
    (27, 2, "Device Control and Data Access"),
    (27, 3, "System & App Protection Override"),
    (28, 0, "System & App Protection Override"),
])
func paneTitleFollowsMacOSVersion(major: Int, minor: Int, title: String) {
    #expect(PermissionPane(macOSMajor: major, minor: minor).title == title)
}
