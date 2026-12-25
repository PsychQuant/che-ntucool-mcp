import XCTest
@testable import CheNtucoolCore

/// The writes behind `module publish`, `quiz update-question` and
/// `assignment set` (#19). All three can change what students see, so each is
/// checked for what it sends, for when it has to be confirmed (`visible`), and
/// for sending nothing when it is refused.
final class CourseSessionEditTests: XCTestCase {
    private struct Refused: Error {}

    private let config = CourseConfig(
        courseId: 12345, modules: ["W03": 900], timezone: "+08:00",
        quizOptionSets: ["nine": QuizMarkdownTests.nine]
    )

    /// A course in which every object that can be read is published or not.
    private func transport(published: Bool, questions: String = "[]") -> RecordingTransport {
        RecordingTransport { method, path in
            guard method == "GET" else { return (200, "{}") }
            if path.hasSuffix("/questions") { return (200, questions) }
            return (200, #"{"id":1,"title":"第三週","published":\#(published)}"#)
        }
    }

    private func session(_ t: RecordingTransport, gate: @escaping CourseSession.Gate) -> CourseSession {
        CourseSession(client: CanvasAPIClient(transport: t), config: config, gate: gate)
    }

    /// Runs `write` with a gate that refuses everything, and expects the
    /// refusal to come through with nothing sent.
    private func assertRefusalSendsNothing(
        _ t: RecordingTransport, file: StaticString = #filePath, line: UInt = #line,
        _ write: (CourseSession) async throws -> Void
    ) async {
        var asked = 0
        do {
            try await write(session(t, gate: { _ in asked += 1; throw Refused() }))
            XCTFail("expected the refusal to come through", file: file, line: line)
        } catch is Refused {
        } catch { XCTFail("\(error)", file: file, line: line) }
        XCTAssertEqual(asked, 1, file: file, line: line)
        XCTAssertTrue(t.writes.isEmpty, "a refused write must not be sent", file: file, line: line)
    }

    private func object(_ call: RecordingTransport.Call, _ wrapper: String) throws -> [String: Any] {
        let body = try XCTUnwrap(call.body as? [String: Any])
        XCTAssertEqual(Array(body.keys), [wrapper])
        return try XCTUnwrap(body[wrapper] as? [String: Any])
    }

    // MARK: module publish

    private let targets: [(kind: PublishableKind, id: Int, module: Int?, path: String, wrapper: String)] = [
        (.module, 900, nil, "courses/12345/modules/900", "module"),
        (.item, 41, 900, "courses/12345/modules/900/items/41", "module_item"),
        (.quiz, 7, nil, "courses/12345/quizzes/7", "quiz"),
        (.assignment, 8, nil, "courses/12345/assignments/8", "assignment"),
    ]

    func testPublishingSendsOnePutAndNeedsConfirmation() async throws {
        for target in targets {
            let t = transport(published: false)
            var asked: [WriteRequest] = []
            try await session(t, gate: { asked.append($0) })
                .setPublished(kind: target.kind, id: target.id, moduleID: target.module, published: true)
            XCTAssertEqual(t.writes.map(\.method), ["PUT"], target.path)
            XCTAssertEqual(t.writes.map(\.path), [target.path])
            let sent = try object(XCTUnwrap(t.writes.first), target.wrapper)
            XCTAssertEqual(sent as NSDictionary, ["published": true])
            XCTAssertEqual(asked.map(\.visible), [true], "publishing \(target.path) is student-visible")
            XCTAssertTrue(try XCTUnwrap(asked.first).preview.hasPrefix("發布「第三週」"), "the preview names the target")
        }
    }

    func testUnpublishingSomethingPublishedNeedsConfirmation() async throws {
        for target in targets {
            let t = transport(published: true)
            var asked: [WriteRequest] = []
            try await session(t, gate: { asked.append($0) })
                .setPublished(kind: target.kind, id: target.id, moduleID: target.module, published: false)
            XCTAssertEqual(t.writes.map(\.path), [target.path])
            let sent = try object(XCTUnwrap(t.writes.first), target.wrapper)
            XCTAssertEqual(sent as NSDictionary, ["published": false])
            XCTAssertEqual(asked.map(\.visible), [true], "students see \(target.path) disappear")
            XCTAssertTrue(try XCTUnwrap(asked.first).preview.hasPrefix("取消發布「第三週」"))
        }
    }

    func testUnpublishingSomethingUnpublishedNeedsNoConfirmation() async throws {
        let t = transport(published: false)
        var asked: [WriteRequest] = []
        try await session(t, gate: { asked.append($0) }).setPublished(kind: .module, id: 900, published: false)
        XCTAssertEqual(asked.map(\.visible), [false])
    }

    func testRefusedPublishAndUnpublishSendNothing() async {
        for target in targets {
            for published in [true, false] {
                await assertRefusalSendsNothing(transport(published: !published)) {
                    try await $0.setPublished(kind: target.kind, id: target.id, moduleID: target.module, published: published)
                }
            }
        }
    }

    func testPublishingAnItemWithoutItsModuleSendsNothing() async {
        let t = transport(published: false)
        do {
            try await session(t, gate: { _ in }).setPublished(kind: .item, id: 41, published: true)
            XCTFail("expected notFound")
        } catch let e as CourseSessionError {
            guard case .notFound = e else { return XCTFail("\(e)") }
        } catch { XCTFail("\(error)") }
        XCTAssertTrue(t.calls.isEmpty)
    }

    // MARK: quiz update-question

    private func updateQuestion(_ number: Int, _ s: CourseSession) async throws {
        try await s.updateQuestion(quizID: 7, number: number, markdown: QuizMarkdownTests.sample, optionSet: "nine", pointsEach: 0.2)
    }

    func testUpdateQuestionReplacesTheQuestionAtThatPosition() async throws {
        let t = transport(published: false, questions: #"[{"id":51,"position":1},{"id":52,"position":2}]"#)
        var asked: [WriteRequest] = []
        try await updateQuestion(2, session(t, gate: { asked.append($0) }))
        XCTAssertEqual(t.writes.map(\.method), ["PUT"])
        XCTAssertEqual(t.writes.map(\.path), ["courses/12345/quizzes/7/questions/52"])
        let q = try object(XCTUnwrap(t.writes.first), "question")
        XCTAssertEqual(q["question_name"] as? String, "第 2 題")
        XCTAssertEqual(q["question_text"] as? String, "<p>第二題題幹 <em>p</em> = .01。</p>")
        XCTAssertEqual(q["question_type"] as? String, "multiple_choice_question")
        XCTAssertEqual(q["points_possible"] as? Double, 0.2)
        XCTAssertEqual(q["position"] as? Int, 2)
        let answers = try XCTUnwrap(q["answers"] as? [[String: Any]])
        XCTAssertEqual(answers.map { $0["answer_text"] as? String }, QuizMarkdownTests.nine)
        XCTAssertEqual(answers.map { $0["answer_weight"] as? Int }, [0, 0, 0, 100, 0, 0, 100, 0, 0])
        XCTAssertEqual(asked.map(\.visible), [false], "nobody sees an unpublished quiz")
    }

    func testUpdateQuestionFindsTheQuestionByNameWhenItHasNoPosition() async throws {
        let t = transport(published: false, questions: #"[{"id":51,"question_name":"第 1 題"},{"id":52,"question_name":"第 2 題"}]"#)
        try await updateQuestion(2, session(t, gate: { _ in }))
        XCTAssertEqual(t.writes.map(\.path), ["courses/12345/quizzes/7/questions/52"])
    }

    func testUpdateQuestionInAPublishedQuizNeedsConfirmation() async throws {
        let questions = #"[{"id":51,"position":1}]"#
        var asked: [WriteRequest] = []
        try await updateQuestion(1, session(transport(published: true, questions: questions), gate: { asked.append($0) }))
        XCTAssertEqual(asked.map(\.visible), [true])
        let preview = try XCTUnwrap(asked.first).preview
        XCTAssertTrue(preview.contains("第 1 題（答案 ⑤）"))
        XCTAssertTrue(preview.contains("嗅覺退化"), "the preview shows the new text")
        XCTAssertFalse(preview.contains("answer_weight"), "the question as text, not the request body")

        await assertRefusalSendsNothing(transport(published: true, questions: questions)) { try await self.updateQuestion(1, $0) }
    }

    func testUpdateQuestionNotFoundSendsNothing() async {
        // 3 is not in the markdown file; 2 is, but the quiz on COOL has only question 1.
        for number in [3, 2] {
            let t = transport(published: false, questions: #"[{"id":51,"position":1,"question_name":"第 1 題"}]"#)
            do {
                try await updateQuestion(number, session(t, gate: { _ in XCTFail("nothing to confirm") }))
                XCTFail("expected notFound for question \(number)")
            } catch let e as CourseSessionError {
                guard case .notFound = e else { return XCTFail("\(e)") }
            } catch { XCTFail("\(error)") }
            XCTAssertTrue(t.writes.isEmpty)
        }
    }

    // MARK: assignment set

    func testSetAssignmentSendsOnlyTheGivenFields() async throws {
        let t = transport(published: false)
        var asked: [WriteRequest] = []
        try await session(t, gate: { asked.append($0) })
            .setAssignment(id: 8, fields: ["due_at": "2026-09-30T23:59:00+08:00", "points_possible": 5])
        XCTAssertEqual(t.writes.map(\.method), ["PUT"])
        XCTAssertEqual(t.writes.map(\.path), ["courses/12345/assignments/8"])
        let sent = try object(XCTUnwrap(t.writes.first), "assignment")
        XCTAssertEqual(sent as NSDictionary, ["due_at": "2026-09-30T23:59:00+08:00", "points_possible": 5])
        XCTAssertEqual(asked.map(\.visible), [false])
    }

    func testChangingAPublishedAssignmentNeedsConfirmation() async throws {
        var asked: [WriteRequest] = []
        try await session(transport(published: true), gate: { asked.append($0) }).setAssignment(id: 8, fields: ["points_possible": 5])
        XCTAssertEqual(asked.map(\.visible), [true])
        XCTAssertTrue(try XCTUnwrap(asked.first).preview.contains("points_possible"))

        await assertRefusalSendsNothing(transport(published: true)) { try await $0.setAssignment(id: 8, fields: ["points_possible": 5]) }
    }

    func testPublishingAnAssignmentThroughSetNeedsConfirmation() async throws {
        var asked: [WriteRequest] = []
        try await session(transport(published: false), gate: { asked.append($0) }).setAssignment(id: 8, fields: ["published": true])
        XCTAssertEqual(asked.map(\.visible), [true])

        await assertRefusalSendsNothing(transport(published: false)) { try await $0.setAssignment(id: 8, fields: ["published": true]) }
    }
}
