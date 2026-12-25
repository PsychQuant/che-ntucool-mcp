import XCTest
import ArgumentParser
@testable import che_ntucool
@testable import CheNtucoolCore

final class VersionOptionTests: XCTestCase {
    func testVersionOptionPrintsTheSharedVersionAndSucceeds() {
        XCTAssertThrowsError(try CheNtucool.parseAsRoot(["--version"])) { error in
            XCTAssertEqual(CheNtucool.message(for: error), CheNtucoolVersion.current)
            XCTAssertEqual(CheNtucool.exitCode(for: error), .success)
        }
    }
}

final class ConsoleGateTests: XCTestCase {
    private func request(visible: Bool) -> WriteRequest {
        WriteRequest(method: "PUT", path: "courses/1/quizzes/2", body: ["quiz": ["published": visible]],
                     visible: visible, preview: "發布「第三週」\n{…}")
    }

    func testInvisibleWriteOnlyAnnouncesOneLine() throws {
        var lines: [String] = []
        let gate = ConsoleGate(environment: [:], assumeYes: false, isInteractive: false, readAnswer: { XCTFail(); return nil },
                               err: { lines.append($0) })
        try gate.check(request(visible: false))
        XCTAssertEqual(lines, ["→ 發布「第三週」"])
    }

    func testVisibleWithoutEnvironmentIsRefusedEvenWithYes() {
        var lines: [String] = []
        let gate = ConsoleGate(environment: [:], assumeYes: true, isInteractive: true, readAnswer: { "y" }, err: { lines.append($0) })
        XCTAssertThrowsError(try gate.check(request(visible: true))) { XCTAssertEqual($0 as? PublishGateError, .environmentMissing) }
        XCTAssertTrue(lines.joined().contains("學生看得到"), "the preview is shown before refusing")
    }

    func testVisibleNonInteractiveWithoutYesIsRefused() {
        let gate = ConsoleGate(environment: ["COOL_ALLOW_PUBLISH": "1"], assumeYes: false, isInteractive: false,
                               readAnswer: { XCTFail("no TTY"); return nil }, err: { _ in })
        XCTAssertThrowsError(try gate.check(request(visible: true))) { XCTAssertEqual($0 as? PublishGateError, .noConfirmation) }
    }

    func testInteractiveAnswerDecides() throws {
        let env = ["COOL_ALLOW_PUBLISH": "1"]
        try ConsoleGate(environment: env, assumeYes: false, isInteractive: true, readAnswer: { " Y " }, err: { _ in }).check(request(visible: true))
        XCTAssertThrowsError(try ConsoleGate(environment: env, assumeYes: false, isInteractive: true, readAnswer: { "" }, err: { _ in })
            .check(request(visible: true))) { XCTAssertEqual($0 as? PublishGateError, .declined) }
    }
}

final class ArgumentParsingTests: XCTestCase {
    func testQuizBuildParsesAllOptions() throws {
        let cmd = try CheNtucool.parseAsRoot([
            "quiz", "build", "--file", "W03/測驗.md", "--week", "W03", "--title", "第三週隨堂測驗",
            "--options", "nine", "--unlock", "2026-09-30T11:40", "--due", "2026-09-30T11:55",
            "--time-limit", "15", "--group", "隨堂測驗", "--dry-run", "--config", "/tmp/x.json",
        ])
        let build = try XCTUnwrap(cmd as? QuizCommand.Build)
        XCTAssertEqual(build.timeLimit, 15)
        XCTAssertEqual(build.pointsEach, 0.2)
        XCTAssertEqual(build.type, "assignment")
        XCTAssertTrue(build.dryRun)
        XCTAssertEqual(build.global.config, "/tmp/x.json")
    }

    func testUpdateQuestionHasNoDefaultPoints() throws {
        let args = ["quiz", "update-question", "12345", "2", "--file", "a.md", "--options", "nine"]
        XCTAssertNil(try XCTUnwrap(CheNtucool.parseAsRoot(args) as? QuizCommand.UpdateQuestion).pointsEach)
        let given = try CheNtucool.parseAsRoot(args + ["--points-each", "0.5"])
        XCTAssertEqual(try XCTUnwrap(given as? QuizCommand.UpdateQuestion).pointsEach, 0.5)
    }

    func testQuizSetPublishedTakesABoolean() throws {
        let cmd = try CheNtucool.parseAsRoot(["quiz", "set", "12345", "--published", "false", "--type", "practice_quiz"])
        let set = try XCTUnwrap(cmd as? QuizCommand.Set)
        XCTAssertEqual(set.published, false)
        XCTAssertEqual(set.type, "practice_quiz")
        XCTAssertThrowsError(try CheNtucool.parseAsRoot(["quiz", "set", "1", "--published", "maybe"]))
    }

    func testYesShortFlag() throws {
        let cmd = try CheNtucool.parseAsRoot(["announce", "post", "a.md", "-y"])
        XCTAssertTrue(try XCTUnwrap(cmd as? AnnounceCommand.Post).global.yes)
    }

    func testBadTimeIsAValidationError() {
        XCTAssertThrowsError(try normalizedTime("tomorrow noon", offset: "+08:00")) { XCTAssertTrue($0 is ValidationError) }
        XCTAssertEqual(try normalizedTime("2026-09-30T11:55", offset: "+08:00"), "2026-09-30T11:55:00+08:00")
    }
}

final class DryRunTests: XCTestCase {
    func testDryRunNeedsNoNetworkAndChecksAnswers() throws {
        let config = CourseConfig(courseId: 1, modules: ["W03": 9], quizOptionSets: ["nine": QuizFixture.nine])
        let spec = QuizBuildSpec(markdown: QuizFixture.markdown, week: "W03", title: "t", quizType: "assignment",
                                 unlock: nil, due: nil, lock: nil, timeLimit: nil, pointsEach: 0.2,
                                 assignmentGroup: nil, optionSet: "nine")
        XCTAssertNoThrow(try QuizCommand.Build.dryRun(spec, config: config, json: true))
        var bad = spec
        bad.optionSet = "thirteen"
        XCTAssertThrowsError(try QuizCommand.Build.dryRun(bad, config: config, json: true))
    }
}

/// What the plugin's skill lets Claude use without asking (#24).
final class SkillAllowedToolsTests: XCTestCase {
    private func allowedTools() throws -> [String] {
        let repo = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let skill = try String(contentsOf: repo.appendingPathComponent("plugin/skills/ntucool-canvas/SKILL.md"), encoding: .utf8)
        let frontmatter = try XCTUnwrap(skill.components(separatedBy: "\n---\n").first)
        let list = try XCTUnwrap(frontmatter.components(separatedBy: "\nallowed-tools:\n").last)
        return list.components(separatedBy: "\n").map { $0.trimmingCharacters(in: .whitespaces) }
    }

    /// Every command here only reads, whatever options follow it. `enroll` is
    /// left out because `enroll --append-csv` writes a file. The one rule with a
    /// `*` has --dry-run before it: at the end, "… # --dry-run" would match and
    /// write. The MCP tools are the ones that read or preview.
    func testOnlyReadingIsAllowed() throws {
        let reads = ["state", "quiz list", "assignment groups", "assignment list", "announce list"]
        let tools = ["list_courses", "list_assignments", "list_announcements", "list_submissions", "list_files",
                     "list_enrollments", "preview_grade_change", "preview_announcement"]
        let expected = reads.flatMap { ["- Bash(che-ntucool \($0))", "- Bash(che-ntucool \($0) --json)"] }
            + ["- Bash(che-ntucool quiz build --dry-run *)"] + tools.map { "- mcp__plugin_che-ntucool_ntucool__\($0)" }
        XCTAssertEqual(try allowedTools().sorted(), expected.sorted())
        for command in reads {
            XCTAssertNoThrow(try CheNtucool.parseAsRoot((command + " --json").components(separatedBy: " ")), command)
        }
    }

    func testNothingAfterDryRunTurnsItOff() throws {
        let first = ["quiz", "build", "--dry-run", "--file", "a.md", "--week", "W03", "--title", "t", "--options", "nine"]
        for more in [[], ["--yes"], ["--dry-run"], ["--json"]] {
            XCTAssertTrue(try XCTUnwrap(CheNtucool.parseAsRoot(first + more) as? QuizCommand.Build).dryRun, "\(more)")
        }
        for more in [["--no-dry-run"], ["--dry-run=false"], ["--dry-run", "false"], ["quiz", "set", "7"]] {
            XCTAssertThrowsError(try CheNtucool.parseAsRoot(first + more), "\(more)")
        }
    }
}

enum QuizFixture {
    static let nine = ["①a", "②b", "③c", "④d", "⑤e", "⑥f", "⑦g", "⑧h", "⑨i"]
    static let markdown = """
    ## 題目

    **1.** 題幹一。

    ---

    ## 答案與講解

    | 1 | **⑤** | x |
    """
}
