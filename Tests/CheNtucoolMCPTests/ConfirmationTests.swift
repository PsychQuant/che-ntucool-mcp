import CheMCPKit
import CheNtucoolCore
import XCTest
@testable import CheNtucoolMCP

/// Canvas as the tests need it: it answers every request, and keeps the ones that write.
private actor StubCanvas: CanvasTransport {
    private(set) var writes: [String] = []

    func send(method: String, path: String, query: [String: String], jsonBody: Data?) async throws -> CanvasResponse {
        if method != "GET" { writes.append("\(method) \(path)") }
        let body = path.contains("discussion_topics")
            ? #"{"id":7,"title":"T"}"# : #"{"id":1,"name":"Course","course_code":"C1"}"#
        return CanvasResponse(status: 200, body: Data(body.utf8), link: nil)
    }
}

/// A write to the course goes through only after the user agreed, with a client of the newest
/// protocol version and with an older one.
final class ConfirmationTests: XCTestCase {
    private static let announcement: [String: Value] = ["course_id": 1, "title": "T", "message": "M"]

    /// Previews an announcement, posts it with a client that answers as given, and returns the
    /// answer of the tool and the writes that reached Canvas.
    private func post(
        _ mode: Client.ProtocolMode, answer: CreateElicitation.Result.Action?, changed: [String: Value] = [:]
    ) async throws -> (text: String, asked: Int, writes: [String]) {
        let canvas = StubCanvas(), asked = Counter()
        let mcp = await NtucoolMCPServer(transport: canvas)
        let (clientSide, serverSide) = await InMemoryTransport.makePair()
        try await mcp.server.start(transport: serverSide)
        let client = Client(
            name: "test", version: "1",
            capabilities: .init(elicitation: answer == nil ? nil : .init(form: .init())),
            configuration: .init(protocolMode: mode)
        )
        if let answer {
            await client.setElicitationHandler { _, _ in
                await asked.add()
                return .init(action: answer)
            }
        }
        try await client.connect(transport: clientSide)
        let preview = try await client.callTool(name: "preview_announcement", arguments: Self.announcement)
        let token = try XCTUnwrap(Self.text(preview).firstMatch(of: /confirmation_token: (\S+)/)?.1)
        let arguments = Self.announcement
            .merging(["confirmation_token": .string(String(token))]) { $1 }
            .merging(changed) { $1 }
        let posted = try await client.callTool(name: "post_announcement", arguments: arguments)
        await client.disconnect()
        await mcp.server.stop()
        return (Self.text(posted), await asked.count, await canvas.writes)
    }

    private static func text(_ result: CallTool.Result) -> String {
        guard case .text(let text, _, _)? = result.content.first else { return "" }
        return text
    }

    private static let modes: [Client.ProtocolMode] = [.handshake, .stateless(version: Version.v2026_07_28)]

    func testTheUserAgrees() async throws {
        for mode in Self.modes {
            let (text, asked, writes) = try await post(mode, answer: .accept)
            XCTAssertEqual(asked, 1, "\(mode)")
            XCTAssertEqual(writes.count, 1, "\(mode): \(text)")
        }
    }

    func testTheUserDeclinesOrCancels() async throws {
        for mode in Self.modes {
            for answer in [CreateElicitation.Result.Action.decline, .cancel] {
                let (text, asked, writes) = try await post(mode, answer: answer)
                XCTAssertEqual(asked, 1, "\(mode)")
                XCTAssertEqual(writes, [], "\(mode)")
                XCTAssertTrue(text.contains("Nothing was written"), text)
            }
        }
    }

    func testTheClientCannotAsk() async throws {
        for mode in Self.modes {
            let (text, _, writes) = try await post(mode, answer: nil)
            XCTAssertEqual(writes, [], "\(mode)")
            XCTAssertTrue(text.contains("cannot show a confirmation dialog"), text)
        }
    }

    /// The SDK lets a client send a sealed state again until it expires.
    func testOneAnswerIsOneWrite() async throws {
        let canvas = StubCanvas(), mcp = await NtucoolMCPServer(transport: canvas)
        let (clientSide, serverSide) = await InMemoryTransport.makePair()
        try await mcp.server.start(transport: serverSide)
        try await clientSide.connect()
        var answers = await clientSide.receive().makeAsyncIterator()

        func call(_ name: String, _ arguments: [String: Value], _ more: [String: Value] = [:]) async throws -> Value {
            let parameters: [String: Value] = [
                "name": .string(name), "arguments": .object(arguments),
                "_meta": ["io.modelcontextprotocol/protocolVersion": "2026-07-28",
                          "io.modelcontextprotocol/clientCapabilities": ["elicitation": ["form": [:]]]],
            ]
            let request: Value = ["jsonrpc": "2.0", "id": .string(UUID().uuidString), "method": "tools/call",
                                  "params": .object(parameters.merging(more) { $1 })]
            try await clientSide.send(JSONEncoder().encode(request))
            let answer = try await answers.next()
            let message = try JSONDecoder().decode(Value.self, from: XCTUnwrap(answer))
            return try XCTUnwrap(message.objectValue?["result"], "\(message)")
        }
        func text(_ result: Value) -> String {
            result.objectValue?["content"]?.arrayValue?.first?.objectValue?["text"]?.stringValue ?? ""
        }

        let preview = text(try await call("preview_announcement", Self.announcement))
        let token = try XCTUnwrap(preview.firstMatch(of: /confirmation_token: (\S+)/)?.1)
        let arguments = Self.announcement.merging(["confirmation_token": .string(String(token))]) { $1 }
        let question = try await call("post_announcement", arguments).objectValue
        let agreed: [String: Value] = [
            "requestState": try XCTUnwrap(question?["requestState"]),
            "inputResponses": ["confirm": ["action": "accept", "content": [:]]],
        ]
        _ = try await call("post_announcement", arguments, agreed)
        let again = text(try await call("post_announcement", arguments, agreed))
        XCTAssertTrue(again.contains("No valid confirmation token"), again)
        let writes = await canvas.writes
        XCTAssertEqual(writes.count, 1)
        await mcp.server.stop()
    }

    func testAnotherTextThanThePreviewIsNotAsked() async throws {
        for mode in Self.modes {
            let (text, asked, writes) = try await post(mode, answer: .accept, changed: ["message": "other"])
            XCTAssertEqual(asked, 0, "\(mode)")
            XCTAssertEqual(writes, [], "\(mode)")
            XCTAssertTrue(text.contains("does not match"), text)
        }
    }
}

private actor Counter {
    private(set) var count = 0
    func add() { count += 1 }
}
