import XCTest
@testable import CheNtucoolMCP
@testable import CheNtucoolCore

final class LaunchOptionsTests: XCTestCase {
    func testVersionIsAnsweredWithoutStartingTheServer() {
        XCTAssertEqual(LaunchOptions.reply(to: ["CheNtucoolMCP", "--version"]), CheNtucoolVersion.current)
    }

    func testWithoutVersionTheServerStarts() {
        XCTAssertNil(LaunchOptions.reply(to: ["CheNtucoolMCP"]))
        XCTAssertNil(LaunchOptions.reply(to: ["CheNtucoolMCP", "--verbose"]))
        XCTAssertNil(LaunchOptions.reply(to: ["--version"]), "the program name is not an option")
    }
}
