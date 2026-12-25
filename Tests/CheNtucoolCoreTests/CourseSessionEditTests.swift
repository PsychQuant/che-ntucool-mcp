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

    /// A course on COOL in which only `path` exists (and `path`/questions, for a
    /// quiz). Reading anything else is a 404, so a write that looks up the state
    /// of the wrong object fails its test. As in Canvas, modules and assignments
    /// have a `name`, quizzes and module items a `title`.
    private func transport(_ path: String, published: Bool, questions: String? = nil) -> RecordingTransport {
        let kind = path.split(separator: "/").dropLast().last
        let nameKey = kind == "modules" || kind == "assignments" ? "name" : "title"
        return RecordingTransport { method, asked in
            if asked == path { return (200, method == "GET" ? #"{"id":1,"\#(nameKey)":"第三週","published":\#(published)}"# : "{}") }
            if asked == path + "/questions", let questions { return (200, questions) }
            if method != "GET", asked.hasPrefix(path + "/questions/") { return (200, "{}") }
            return (404, "{}")
        }
    }

    private func session(_ t: RecordingTransport, gate: @escaping CourseSession.Gate) -> CourseSession {
        CourseSession(client: CanvasAPIClient(transport: t), config: config, gate: gate)
    }

    /// Runs `write` with a gate that refuses everything, and expects the
    /// refusal to come through with nothing sent.
    private func assertRefusalSendsNothing(
        _ t: RecordingTransport, _ what: String, file: StaticString = #filePath, line: UInt = #line,
        _ write: (CourseSession) async throws -> Void
    ) async {
        var asked = 0
        do {
            try await write(session(t, gate: { _ in asked += 1; throw Refused() }))
            XCTFail("\(what): expected the refusal to come through", file: file, line: line)
        } catch is Refused {
        } catch { XCTFail("\(what): \(error)", file: file, line: line) }
        XCTAssertEqual(asked, 1, what, file: file, line: line)
        XCTAssertTrue(t.writes.isEmpty, "\(what): a refused write must not be sent", file: file, line: line)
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
            let t = transport(target.path, published: false)
            var asked: [WriteRequest] = []
            try await session(t, gate: { asked.append($0) })
                .setPublished(kind: target.kind, id: target.id, moduleID: target.module, published: true)
            XCTAssertEqual(t.writes.map(\.method), ["PUT"], target.path)
            XCTAssertEqual(t.writes.map(\.path), [target.path])
            let sent = try object(XCTUnwrap(t.writes.first), target.wrapper)
            XCTAssertEqual(sent as NSDictionary, ["published": true], target.path)
            XCTAssertEqual(asked.map(\.visible), [true], "publishing \(target.path) is student-visible")
            XCTAssertTrue(try XCTUnwrap(asked.first).preview.hasPrefix("發布「第三週」"), "the preview names \(target.path)")
        }
    }

    func testUnpublishingSomethingPublishedNeedsConfirmation() async throws {
        for target in targets {
            let t = transport(target.path, published: true)
            var asked: [WriteRequest] = []
            try await session(t, gate: { asked.append($0) })
                .setPublished(kind: target.kind, id: target.id, moduleID: target.module, published: false)
            XCTAssertEqual(t.writes.map(\.path), [target.path])
            let sent = try object(XCTUnwrap(t.writes.first), target.wrapper)
            XCTAssertEqual(sent as NSDictionary, ["published": false], target.path)
            XCTAssertEqual(asked.map(\.visible), [true], "students see \(target.path) disappear")
            XCTAssertTrue(try XCTUnwrap(asked.first).preview.hasPrefix("取消發布「第三週」"), "the preview names \(target.path)")
        }
    }

    func testUnpublishingSomethingUnpublishedNeedsNoConfirmation() async throws {
        let t = transport("courses/12345/modules/900", published: false)
        var asked: [WriteRequest] = []
        try await session(t, gate: { asked.append($0) }).setPublished(kind: .module, id: 900, published: false)
        XCTAssertEqual(asked.map(\.visible), [false])
    }

    func testRefusedPublishAndUnpublishSendNothing() async {
        for target in targets {
            for published in [true, false] {
                await assertRefusalSendsNothing(transport(target.path, published: !published), "\(target.path) published: \(published)") {
                    try await $0.setPublished(kind: target.kind, id: target.id, moduleID: target.module, published: published)
                }
            }
        }
    }

    func testPublishingAnItemWithoutItsModuleSendsNothing() async {
        let t = transport("courses/12345/modules/900/items/41", published: false)
        do {
            try await session(t, gate: { _ in }).setPublished(kind: .item, id: 41, published: true)
            XCTFail("expected notFound")
        } catch let e as CourseSessionError {
            guard case .notFound = e else { return XCTFail("\(e)") }
        } catch { XCTFail("\(error)") }
        XCTAssertTrue(t.calls.isEmpty)
    }

    // MARK: quiz update-question

    private let quiz = "courses/12345/quizzes/7"

    private func updateQuestion(_ number: Int, points: Double? = nil, _ s: CourseSession) async throws {
        try await s.updateQuestion(quizID: 7, number: number, markdown: QuizMarkdownTests.sample, optionSet: "nine", pointsEach: points)
    }

    /// A question as COOL lists it. `points` is raw JSON; nil leaves the field out.
    private func question(_ id: Int, _ name: String?, position: Int?, points: String? = "1",
                          type: String = "multiple_choice_question", group: Int? = nil) -> String {
        var fields = [#""id":\#(id)"#, #""question_type":"\#(type)""#, #""question_text":"<p>原本的題幹 \#(id)</p>""#]
        if let name { fields.append(#""question_name":"\#(name)""#) }
        if let position { fields.append(#""position":\#(position)"#) }
        if let points { fields.append(#""points_possible":\#(points)"#) }
        fields.append(#""quiz_group_id":\#(group.map(String.init) ?? "null")"#)
        return "{\(fields.joined(separator: ","))}"
    }

    private func list(_ questions: String...) -> String { "[\(questions.joined(separator: ","))]" }

    /// Expects the update to stop before anything is confirmed or sent.
    private func assertStops(
        _ number: Int, points: Double? = nil, questions: String, _ what: String,
        file: StaticString = #filePath, line: UInt = #line, _ check: (CourseSessionError) -> Bool
    ) async {
        let t = transport(quiz, published: false, questions: questions)
        do {
            try await updateQuestion(number, points: points, session(t, gate: { _ in XCTFail("\(what): nothing to confirm", file: file, line: line) }))
            XCTFail("\(what): expected it to stop", file: file, line: line)
        } catch let e as CourseSessionError {
            XCTAssertTrue(check(e), "\(what): \(e)", file: file, line: line)
        } catch { XCTFail("\(what): \(error)", file: file, line: line) }
        XCTAssertTrue(t.writes.isEmpty, what, file: file, line: line)
    }

    func testUpdateQuestionReplacesTheQuestionWithThatNameAndPosition() async throws {
        let t = transport(quiz, published: false, questions: list(question(51, "第 1 題", position: 1), question(52, "第 2 題", position: 2)))
        var asked: [WriteRequest] = []
        try await updateQuestion(2, points: 0.5, session(t, gate: { asked.append($0) }))
        XCTAssertEqual(t.writes.map(\.method), ["PUT"])
        XCTAssertEqual(t.writes.map(\.path), ["courses/12345/quizzes/7/questions/52"])
        let q = try object(XCTUnwrap(t.writes.first), "question")
        XCTAssertEqual(q["question_name"] as? String, "第 2 題")
        XCTAssertEqual(q["question_text"] as? String, "<p>第二題題幹 <em>p</em> = .01。</p>")
        XCTAssertEqual(q["question_type"] as? String, "multiple_choice_question")
        XCTAssertEqual(q["points_possible"] as? Double, 0.5)
        XCTAssertNil(q["position"], "Canvas ignores a position here, so none is claimed")
        let answers = try XCTUnwrap(q["answers"] as? [[String: Any]])
        XCTAssertEqual(answers.map { $0["answer_text"] as? String }, QuizMarkdownTests.nine)
        XCTAssertEqual(answers.map { $0["answer_weight"] as? Int }, [0, 0, 0, 100, 0, 0, 100, 0, 0])
        XCTAssertEqual(asked.map(\.visible), [false], "nobody sees an unpublished quiz")
    }

    /// The name decides; the position only has to not contradict it. Text blocks
    /// are not questions, and a question in a group is counted within its group.
    func testUpdateQuestionGoesByTheName() async throws {
        let other = question(51, "第 1 題", position: 1)
        for (what, questions) in [
            ("no position", list(other, question(52, "第 2 題", position: nil))),
            ("no question at that position", list(other, question(52, "第 2 題", position: 5))),
            ("another one renamed as the message says", list(question(52, "第 2 題", position: 2), question(53, "（舊）第 2 題", position: 3))),
            ("typed by hand", list(other, question(52, "第2題（修正）", position: 5))),
            ("a group member at that position", list(question(60, "Question", position: 2, group: 9), question(52, "第 2 題", position: 3))),
            ("a text block with that name", list(question(50, "第 2 題說明", position: 1, type: "text_only_question"),
                                                question(52, "第 2 題", position: 3))),
            ("a text block at that position", list(question(50, "說明", position: 2, type: "text_only_question"),
                                                  question(52, "第 2 題", position: 3))),
        ] {
            let t = transport(quiz, published: false, questions: questions)
            try await updateQuestion(2, session(t, gate: { _ in }))
            XCTAssertEqual(t.writes.map(\.path), ["courses/12345/quizzes/7/questions/52"], what)
        }
    }

    func testUpdateQuestionStopsUnlessOneQuestionIsMeant() async {
        for (what, questions) in [
            ("two questions swapped", list(question(52, "第 2 題", position: 1), question(51, "第 1 題", position: 2))),
            ("swapped, listed the other way", list(question(51, "第 1 題", position: 2), question(52, "第 2 題", position: 1))),
            ("a text block in front", list(question(50, "說明", position: 1, type: "text_only_question"),
                                      question(51, "第 1 題", position: 2), question(52, "第 2 題", position: 3))),
            ("two with that name", list(question(52, "第 2 題", position: 2), question(53, "第 2 題", position: 3))),
            ("one of the two renamed, but it still starts that way", list(question(52, "第 2 題", position: 2),
                                                                          question(53, "第 2 題（舊）", position: 3))),
            ("the one not to replace is renamed, but still at that position", list(question(52, "第 2 題", position: 5),
                                                                                  question(53, "（舊）第 2 題", position: 2))),
            ("two at that position", list(question(52, "第 2 題", position: 2), question(53, "Question", position: 2))),
            ("position only: another number", list(question(53, "第 3 題", position: 2))),
            ("position only: another number, full width", list(question(53, "第３題", position: 2))),
            ("position only: another number in Chinese", list(question(53, "第三題", position: 2))),
            ("a question set's name", list(question(53, "第 2 題組", position: 2))),
            ("position only: no number", list(question(53, "Question", position: 2))),
            ("position only: no name", list(question(53, nil, position: 2))),
        ] {
            await assertStops(2, questions: questions, what) {
                guard case .questionMismatch(quiz: 7, number: 2, _) = $0 else { return false }
                return true
            }
        }
    }

    func testTheMismatchMessageNamesTheQuestions() async {
        let questions = list(question(52, "第 2 題", position: 1), question(51, "第 1 題", position: 2))
        await assertStops(2, questions: questions, "swapped") {
            let text = $0.localizedDescription
            return text.contains("沒有更新")
                && text.contains("要換掉的那一題，題名要以「第 2 題」開頭（「第 2 題組」不算）")
                && text.contains("其他題目的題名不能這樣開頭，也不能在位置 2")
                && text.contains("把不換的那一題改名，「（舊）第 2 題」可以，「第 2 題（舊）」不行")
                && text.contains("id 52「第 2 題」（位置 1）") && text.contains("id 51「第 1 題」（位置 2）")
        }
    }

    func testUpdateQuestionKeepsThePointsUnlessGiven() async throws {
        for (points, given, sent, shown) in [
            ("1", nil, 1, "配分 1 不變"), ("2.5", nil, 2.5, "配分 2.5 不變"), ("0", nil, 0, "配分 0 不變"),
            ("1", 0.5, 0.5, "配分 1 → 0.5"), ("1", 1, 1, "配分 1 不變"), (nil, 0.5, 0.5, "配分 讀不到 → 0.5"),
        ] as [(String?, Double?, Double, String)] {
            let t = transport(quiz, published: false, questions: list(question(52, "第 2 題", position: 2, points: points)))
            var asked: [WriteRequest] = []
            try await updateQuestion(2, points: given, session(t, gate: { asked.append($0) }))
            XCTAssertEqual(try object(XCTUnwrap(t.writes.first), "question")["points_possible"] as? Double, sent, shown)
            let firstLine = try XCTUnwrap(asked.first?.preview.split(separator: "\n").first)
            XCTAssertTrue(firstLine.contains(shown), "\(firstLine) should say \(shown)")
            // The first line is all that is shown for an unpublished quiz.
            XCTAssertTrue(firstLine.hasSuffix("換掉 id 52「第 2 題」（位置 2），原本的題幹：原本的題幹 52"), String(firstLine))
        }
    }

    func testTheFirstLineShowsTheStartOfALongOldText() async throws {
        let long = #"<p>第一行<br>\n第二行 &lt; 3</p>"# + String(repeating: "長", count: 100)
        let questions = #"[{"id":52,"question_name":"第 2 題","points_possible":1,"question_text":"\#(long)"}]"#
        var asked: [WriteRequest] = []
        try await updateQuestion(2, session(transport(quiz, published: false, questions: questions), gate: { asked.append($0) }))
        let line = try XCTUnwrap(asked.first).preview.components(separatedBy: "\n")[0]
        XCTAssertTrue(line.contains("（位置 讀不到），原本的題幹：第一行 第二行 < 3 長長"), line)
        XCTAssertTrue(line.hasSuffix("長…"), line)
        XCTAssertLessThan(line.count, 130)
    }

    func testUpdateQuestionStopsWhenThePointsCannotBeRead() async {
        for points in [nil, "null", #""1""#] as [String?] {
            await assertStops(2, questions: list(question(52, "第 2 題", position: 2, points: points)), "points \(points ?? "left out")") {
                $0 == .unknownPoints(quiz: 7, number: 2) && $0.localizedDescription.contains("--points-each")
            }
        }
    }

    func testUpdateQuestionInAPublishedQuizNeedsConfirmation() async throws {
        let questions = list(question(51, "第 1 題", position: 1))
        var asked: [WriteRequest] = []
        try await updateQuestion(1, session(transport(quiz, published: true, questions: questions), gate: { asked.append($0) }))
        XCTAssertEqual(asked.map(\.visible), [true])
        let preview = try XCTUnwrap(asked.first).preview
        XCTAssertTrue(preview.contains("第 1 題（答案 ⑤"))
        XCTAssertTrue(preview.contains("換掉 id 51「第 1 題」（位置 1）"), "the preview says which question goes")
        XCTAssertTrue(preview.contains("原本：<p>原本的題幹 51</p>"), "the preview shows the old text")
        XCTAssertTrue(preview.contains("嗅覺退化"), "the preview shows the new text")
        XCTAssertFalse(preview.contains("answer_weight"), "the question as text, not the request body")

        await assertRefusalSendsNothing(transport(quiz, published: true, questions: questions), "question 1") {
            try await self.updateQuestion(1, $0)
        }
    }

    func testUpdateQuestionNotFoundSendsNothing() async {
        // 3 is not in the markdown file; 2 is, but the quiz on COOL has only
        // question 1 and a text block.
        let questions = list(question(51, "第 1 題", position: 1), question(50, "第 2 題", position: 2, type: "text_only_question"))
        for number in [3, 2] {
            await assertStops(number, questions: questions, "question \(number)") {
                guard case .notFound = $0 else { return false }
                return true
            }
        }
    }

    // MARK: assignment set

    private let assignment = "courses/12345/assignments/8"

    func testSetAssignmentSendsOnlyTheGivenFields() async throws {
        let t = transport(assignment, published: false)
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
        try await session(transport(assignment, published: true), gate: { asked.append($0) }).setAssignment(id: 8, fields: ["points_possible": 5])
        XCTAssertEqual(asked.map(\.visible), [true])
        let preview = try XCTUnwrap(asked.first).preview
        XCTAssertTrue(preview.hasPrefix("修改作業「第三週」"), "the preview names the assignment")
        XCTAssertTrue(preview.contains("points_possible"), "the preview shows what changes")

        await assertRefusalSendsNothing(transport(assignment, published: true), "published assignment") {
            try await $0.setAssignment(id: 8, fields: ["points_possible": 5])
        }
    }

    func testPublishingAnAssignmentThroughSetNeedsConfirmation() async throws {
        var asked: [WriteRequest] = []
        try await session(transport(assignment, published: false), gate: { asked.append($0) }).setAssignment(id: 8, fields: ["published": true])
        XCTAssertEqual(asked.map(\.visible), [true])

        await assertRefusalSendsNothing(transport(assignment, published: false), "publishing through set") {
            try await $0.setAssignment(id: 8, fields: ["published": true])
        }
    }
}
