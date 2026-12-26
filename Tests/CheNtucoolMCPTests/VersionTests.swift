import XCTest
@testable import CheNtucoolMCP
@testable import CheNtucoolCore

final class LaunchOptionsTests: XCTestCase {
    /// v0.2.2 told its client it was 0.2.0. Only creates the server: nothing
    /// is started, and no credential is read before a tool is called.
    func testTheServerTellsItsClientTheSameVersion() async {
        let mcp = await NtucoolMCPServer()
        XCTAssertEqual(mcp.server.info.version, CheNtucoolVersion.current)
    }

    func testVersionIsAnsweredWithoutStartingTheServer() {
        XCTAssertEqual(LaunchOptions.reply(to: ["CheNtucoolMCP", "--version"]), CheNtucoolVersion.current)
    }

    func testWithoutVersionTheServerStarts() {
        XCTAssertNil(LaunchOptions.reply(to: ["CheNtucoolMCP"]))
        XCTAssertNil(LaunchOptions.reply(to: ["CheNtucoolMCP", "--verbose"]))
        XCTAssertNil(LaunchOptions.reply(to: ["--version"]), "the program name is not an option")
    }
}
